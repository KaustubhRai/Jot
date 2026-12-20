import AppKit

/// A button that records a keyboard shortcut: click it, press keys. ⌫ turns the shortcut off, esc cancels.
final class ShortcutField: NSButton {
    var key: HotKey { didSet { refresh() } }
    var onChange: ((HotKey) -> Void)?
    private var recording = false { didSet { refresh() } }

    init(_ key: HotKey) {
        self.key = key
        super.init(frame: NSRect(x: 0, y: 0, width: 150, height: 28))
        bezelStyle = .rounded
        setButtonType(.momentaryPushIn)
        target = self
        action = #selector(startRecording)
        refresh()
        widthAnchor.constraint(equalToConstant: 150).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        title = recording ? "Type shortcut…" : (key.isOff ? "Off — click to set" : key.display)
    }

    @objc private func startRecording() {
        recording = true
        HotKeys.pause()                       // so pressing the current shortcut doesn't trigger it
        window?.makeFirstResponder(self)
    }

    private func finish() {
        recording = false
        HotKeys.apply()
    }

    override var acceptsFirstResponder: Bool { true }
    override func resignFirstResponder() -> Bool { if recording { finish() }; return super.resignFirstResponder() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard recording else { return super.performKeyEquivalent(with: event) }
        keyDown(with: event)
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard recording else { return super.keyDown(with: event) }
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        switch event.keyCode {
        case 53: finish()                                               // esc: cancel
        case 51 where mods.isEmpty, 117 where mods.isEmpty: key = .off; onChange?(key); finish()   // delete: turn off
        default:
            guard !mods.intersection([.command, .control, .option]).isEmpty else { NSSound.beep(); return }
            key = HotKeys.hotKey(from: event)
            onChange?(key)
            finish()
        }
    }
}

/// Jot ▸ Settings (⌘,): General, Shortcuts, Backups, About.
final class SettingsWindow: NSObject, NSWindowDelegate {
    static let shared = SettingsWindow()
    private var window: NSWindow?
    private var backupPopup = NSPopUpButton()
    private var shortcutWarning = NSTextField(labelWithString: "")

    private var st: Store { Store.shared }

    func show(tab: Int = 0) {
        if window == nil { build() }
        (window?.contentViewController as? NSTabViewController)?.selectedTabViewItemIndex = tab
        reloadBackups()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        func add(_ title: String, _ symbol: String, _ view: NSView) {
            let vc = NSViewController()
            vc.title = "Jot Settings"                      // keeps the window title when switching tabs
            view.layoutSubtreeIfNeeded()
            view.setFrameSize(view.fittingSize)            // each tab is just as tall as its content
            vc.view = view
            vc.preferredContentSize = view.fittingSize
            let item = NSTabViewItem(viewController: vc)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            tabs.addTabViewItem(item)
        }
        add("General", "gearshape", general())
        add("Shortcuts", "command", shortcuts())
        add("Backups", "clock.arrow.circlepath", backups())
        add("About", "info.circle", about())

        let w = NSWindow(contentViewController: tabs)
        w.title = "Jot Settings"
        w.styleMask = [.titled, .closable]
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.center()
        window = w
    }

    // MARK: Building blocks

    private func pane(_ rows: [[NSView]], footer: NSView? = nil) -> NSView {
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 12
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        let stack = NSStackView(views: [grid] + (footer.map { [$0] } ?? []))
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 32, bottom: 24, right: 32)
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setHuggingPriority(.required, for: .vertical)
        let v = NSView()
        v.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: v.topAnchor), stack.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: v.leadingAnchor), stack.trailingAnchor.constraint(equalTo: v.trailingAnchor),
            v.widthAnchor.constraint(equalToConstant: 500),
        ])
        return v
    }

    private func label(_ s: String) -> NSTextField { NSTextField(labelWithString: s) }

    private func note(_ s: String) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = .systemFont(ofSize: 11)
        l.textColor = .secondaryLabelColor
        l.preferredMaxLayoutWidth = 420
        return l
    }

    private func checkbox(_ title: String, _ on: Bool, _ action: Selector) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: self, action: action)
        b.state = on ? .on : .off
        return b
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        NSButton(title: title, target: self, action: action)
    }

    private func row(_ views: NSView...) -> NSStackView {
        let s = NSStackView(views: views)
        s.spacing = 8
        return s
    }

    // MARK: General

    private func general() -> NSView {
        let colors = NSPopUpButton()
        for (name, hex) in Palette.backgrounds {
            colors.addItem(withTitle: name)
            colors.lastItem?.image = NSColor(hex: hex).swatch(12)
            colors.lastItem?.representedObject = hex
        }
        if let i = Palette.backgrounds.firstIndex(where: { $0.1.caseInsensitiveCompare(st.settings.newNoteColor) == .orderedSame }) {
            colors.selectItem(at: i)
        }
        colors.target = self
        colors.action = #selector(pickNewColor(_:))
        return pane([
            [label("Startup:"), checkbox("Open Jot at login", LoginItem.isOn, #selector(toggleLogin(_:)))],
            [label("Notes:"), checkbox("Snap to screen edges and other notes", st.settings.snap, #selector(toggleSnap(_:)))],
            [NSGridCell.emptyContentView, checkbox("Note colours follow Dark Mode", st.settings.adaptiveColors, #selector(toggleAdaptive(_:)))],
            [label("New notes:"), colors],
            [label("Search:"), checkbox("Show notes in Spotlight", st.settings.spotlight, #selector(toggleSpotlight(_:)))],
            [NSGridCell.emptyContentView, row(button("Show Welcome Tour", #selector(showTour)), button("Show Data Folder", #selector(showData)))],
        ], footer: note("Hold ⌥ while dragging a note to move it without snapping. Spotlight uses macOS’s on-device index."))
    }

    @objc private func toggleLogin(_ b: NSButton) { LoginItem.set(b.state == .on); b.state = LoginItem.isOn ? .on : .off }
    @objc private func toggleSnap(_ b: NSButton) { st.settings.snap = b.state == .on; st.saveSettings() }
    @objc private func toggleAdaptive(_ b: NSButton) { st.settings.adaptiveColors = b.state == .on; st.saveSettings(); st.appearanceChanged() }
    @objc private func toggleSpotlight(_ b: NSButton) { st.settings.spotlight = b.state == .on; st.saveSettings(); st.saveNow() }
    @objc private func pickNewColor(_ p: NSPopUpButton) {
        if let hex = p.selectedItem?.representedObject as? String { st.settings.newNoteColor = hex; st.saveSettings() }
    }
    @objc private func showTour() { Onboarding.shared.show() }
    @objc private func showData() { NSWorkspace.shared.activateFileViewerSelecting([st.imagesDir.deletingLastPathComponent()]) }

    // MARK: Shortcuts

    private func shortcuts() -> NSView {
        let capture = ShortcutField(st.settings.captureKey)
        capture.onChange = { [weak self] k in self?.setKey(\.captureKey, k) }
        let palette = ShortcutField(st.settings.paletteKey)
        palette.onChange = { [weak self] k in self?.setKey(\.paletteKey, k) }
        shortcutWarning.textColor = .systemRed
        shortcutWarning.font = .systemFont(ofSize: 11)
        let reset = button("Restore Defaults", #selector(resetKeys))
        objc_setAssociatedObject(reset, "fields", [capture, palette], .OBJC_ASSOCIATION_RETAIN)
        return pane([
            [label("Quick Capture:"), capture],
            [label("Command Palette:"), palette],
            [NSGridCell.emptyContentView, reset],
            [NSGridCell.emptyContentView, shortcutWarning],
        ], footer: note("These work from any app. Click one, then press the new keys (⌫ turns it off).\n\nIn Jot: ⌘N new note · ⌘K command palette · ⌘O All Notes · ⌘M collapse · ⌘T keep on top · ⌥⌘T tidy up · ⌘, settings"))
    }

    private func setKey(_ path: WritableKeyPath<Settings, HotKey>, _ k: HotKey) {
        st.settings[keyPath: path] = k
        st.saveSettings()
        let failed = HotKeys.apply()
        shortcutWarning.stringValue = failed.isEmpty ? "" : "\(k.display) is already used by another app — pick a different one."
    }

    @objc private func resetKeys(_ b: NSButton) {
        st.settings.captureKey = .defaultCapture
        st.settings.paletteKey = .defaultPalette
        st.saveSettings()
        HotKeys.apply()
        if let f = objc_getAssociatedObject(b, "fields") as? [ShortcutField] {
            f[0].key = .defaultCapture; f[1].key = .defaultPalette
        }
        shortcutWarning.stringValue = ""
    }

    // MARK: Backups

    private func backups() -> View {
        backupPopup.target = nil
        return pane([
            [label("Backups:"), backupPopup],
            [NSGridCell.emptyContentView, row(button("Restore…", #selector(restoreBackup)), button("Back Up Now", #selector(backUpNow)),
                                              button("Show in Finder", #selector(showBackups)))],
        ], footer: note("Jot keeps a copy of your notes once a day (only if something changed) and keeps the last \(Store.backupsKept). Pictures are shared between copies, so backups take almost no space."))
    }
    typealias View = NSView

    private func reloadBackups() {
        backupPopup.removeAllItems()
        let list = st.backups()
        if list.isEmpty { backupPopup.addItem(withTitle: "No backups yet"); backupPopup.isEnabled = false; return }
        backupPopup.isEnabled = true
        for b in list {
            let count = (try? Data(contentsOf: b.appendingPathComponent("notes.json")))
                .flatMap { try? JSONDecoder().decode([Note].self, from: $0) }?.filter { $0.deletedAt == nil }.count ?? 0
            backupPopup.addItem(withTitle: "\(b.lastPathComponent)  ·  \(count) note\(count == 1 ? "" : "s")")
            backupPopup.lastItem?.representedObject = b
        }
    }

    @objc private func backUpNow() { st.saveNow(); st.makeBackup(); reloadBackups() }
    @objc private func showBackups() {
        try? FileManager.default.createDirectory(at: st.backupsDir, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([st.backups().first ?? st.backupsDir])
    }
    @objc private func restoreBackup() {
        guard let b = backupPopup.selectedItem?.representedObject as? URL, let w = window else { return }
        let a = NSAlert()
        a.messageText = "Restore notes from \(b.lastPathComponent)?"
        a.informativeText = "Your notes will be replaced by this backup. What you have now is backed up first, so you can switch back."
        a.addButton(withTitle: "Restore")
        a.addButton(withTitle: "Cancel")
        a.beginSheetModal(for: w) { [weak self] r in
            guard r == .alertFirstButtonReturn else { return }
            if !Store.shared.restoreBackup(b) { NSSound.beep() }
            self?.reloadBackups()
        }
    }

    // MARK: About

    private func about() -> NSView {
        let icon = NSImageView(image: NSApp.applicationIconImage ?? NSImage())
        icon.widthAnchor.constraint(equalToConstant: 72).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 72).isActive = true
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        let name = label("Jot \(v)")
        name.font = .systemFont(ofSize: 20, weight: .semibold)
        let stack = NSStackView(views: [icon, name, note("Fast, minimal sticky notes. Your notes never leave this Mac."),
                                        row(button("Website", #selector(openSite)), button("GitHub", #selector(openGitHub)))])
        stack.orientation = .vertical
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 28, left: 32, bottom: 28, right: 32)
        stack.widthAnchor.constraint(equalToConstant: 500).isActive = true
        return stack
    }

    @objc private func openSite() { NSWorkspace.shared.open(URL(string: "https://kaustubhrai.github.io/Jot/")!) }
    @objc private func openGitHub() { NSWorkspace.shared.open(URL(string: "https://github.com/KaustubhRai/Jot")!) }
}
