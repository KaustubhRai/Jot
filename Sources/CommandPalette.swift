import AppKit

/// ⌘K (in Jot) or ⌃⌥K (anywhere): type to find any note or action, ↑↓ to choose, ⏎ to go.
final class CommandPalette: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, NSWindowDelegate {
    static let shared = CommandPalette()

    struct Item {
        let title: String
        let subtitle: String
        let symbol: String?
        let swatch: String?        // note colour
        let hint: String           // shortcut shown on the right
        let run: () -> Void
    }

    private(set) var panel: CapturePanel!
    let field = NSTextField()
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private(set) var results: [Item] = []
    private static let width: CGFloat = 560, rowH: CGFloat = 44, maxRows = 8, top: CGFloat = 58

    var isVisible: Bool { panel?.isVisible == true }
    func toggle() { isVisible ? close() : show() }

    func show() {
        if panel == nil { build() }
        field.stringValue = ""
        search("")
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let vf = screen?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(x: vf.midX - Self.width / 2, y: vf.maxY - vf.height * 0.2))
        }
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(field)
    }

    func close() { panel?.orderOut(nil) }

    private func build() {
        panel = CapturePanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.top),
                             styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView], backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { panel.standardWindowButton($0)?.isHidden = true }
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self

        let v = NSVisualEffectView()
        v.material = .popover
        v.state = .active
        panel.contentView = v

        let glass = NSImageView(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)!)
        glass.symbolConfiguration = .init(pointSize: 17, weight: .medium)
        glass.contentTintColor = .secondaryLabelColor
        glass.frame = NSRect(x: 18, y: Self.top - 40, width: 22, height: 22)
        glass.autoresizingMask = [.minYMargin]
        v.addSubview(glass)

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 20)
        field.placeholderString = "Search notes and actions…"
        field.delegate = self
        field.frame = NSRect(x: 50, y: Self.top - 44, width: Self.width - 68, height: 28)
        field.autoresizingMask = [.width, .minYMargin]
        v.addSubview(field)

        let col = NSTableColumn(identifier: .init("item"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.headerView = nil
        table.rowHeight = Self.rowH
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .regular
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 6, right: 0)
        scroll.frame = NSRect(x: 6, y: 0, width: Self.width - 12, height: 0)
        scroll.autoresizingMask = [.width, .height]
        v.addSubview(scroll)
    }

    // MARK: Search

    /// Everything you can jump to or do.
    func allItems() -> [Item] {
        let st = Store.shared
        var items: [Item] = []
        let notes = st.controllers.sorted { ($0.note.modified ?? $0.note.created) > ($1.note.modified ?? $1.note.created) }
        for c in notes {
            let n = c.note
            let preview = n.plain.split(whereSeparator: \.isNewline).dropFirst()
                .map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(Check.boxes).union(CharacterSet(charactersIn: "•"))) }
                .first { !$0.isEmpty } ?? ""
            let sub = ([n.group, n.isOpen ? nil : "tucked away"].compactMap { $0 } + [preview]).filter { !$0.isEmpty }.joined(separator: "  ·  ")
            items.append(Item(title: n.title, subtitle: sub, symbol: nil, swatch: n.bg, hint: "") { [weak c] in c?.show(focus: true) })
        }
        func action(_ t: String, _ s: String, _ sym: String, _ hint: String = "", _ run: @escaping () -> Void) {
            items.append(Item(title: t, subtitle: s, symbol: sym, swatch: nil, hint: hint, run: run))
        }
        action("New Note", "Action", "plus", "⌘N") { st.newNote() }
        action("Quick Capture", "Action", "square.and.pencil", st.settings.captureKey.display) { QuickCapture.shared.show() }
        action("All Notes", "Action", "rectangle.stack", "⌘O") { Library.shared.show() }
        action("Trash", "Action", "trash", "") { Library.shared.show(trash: true) }
        action("Tidy Up", "Arrange notes in a grid", "square.grid.2x2", "⌥⌘T") { st.tidyUp() }
        action("Show All Notes", "Action", "eye", "") { st.showAll(); NSApp.activate(ignoringOtherApps: true) }
        action("Hide All Notes", "Action", "eye.slash", "") { st.controllers.forEach { $0.hide() } }
        for g in st.settings.groups {
            let hidden = st.isHidden(g)
            action("\(hidden ? "Show" : "Hide") \(g) Notes", "Group", hidden ? "folder" : "folder.fill", "") { st.setGroup(g, visible: hidden) }
        }
        action("Settings", "Action", "gearshape", "⌘,") { SettingsWindow.shared.show() }
        action("Back Up Now", "Settings ▸ Backups", "clock.arrow.circlepath", "") { st.saveNow(); st.makeBackup() }
        action("Welcome Tour", "Help", "sparkles", "") { Onboarding.shared.show() }
        return items
    }

    /// Fuzzy match: letters in order; bonus for word starts and runs. Body text matches too (lower).
    static func score(_ query: String, _ text: String) -> Int? {
        let q = Array(query.lowercased()), t = Array(text.lowercased())
        guard !q.isEmpty else { return 0 }
        var qi = 0, score = 0, run = 0, prev: Character = " "
        for ch in t {
            guard qi < q.count else { break }
            if ch == q[qi] {
                run += 1
                score += 1 + run * 2 + (prev == " " || prev == "-" || prev == "·" ? 6 : 0)
                qi += 1
            } else { run = 0 }
            prev = ch
        }
        guard qi == q.count else { return nil }
        if text.lowercased().hasPrefix(query.lowercased()) { score += 40 }
        return score
    }

    func search(_ q: String) {
        let query = q.trimmingCharacters(in: .whitespaces)
        let all = allItems()
        if query.isEmpty {
            // recent notes, then common actions
            results = Array(all.filter { $0.symbol == nil }.prefix(5)) + all.filter { $0.symbol != nil }.prefix(5)
        } else {
            let st = Store.shared
            var scored: [(Item, Int)] = []
            for it in all {
                if let s = Self.score(query, it.title) { scored.append((it, s * 3 + (it.symbol == nil ? 5 : 0))) }
                else if let s = Self.score(query, it.subtitle) { scored.append((it, s)) }
                else if it.symbol == nil,
                        let n = st.controllers.first(where: { $0.note.title == it.title }), n.note.plain.localizedCaseInsensitiveContains(query) {
                    scored.append((it, 1))     // matched somewhere in the note's body
                }
            }
            results = scored.sorted { $0.1 > $1.1 }.prefix(50).map(\.0)
        }
        table.reloadData()
        if !results.isEmpty { table.selectRowIndexes([0], byExtendingSelection: false) }
        resize()
    }

    private func resize() {
        guard let panel else { return }
        let rows = min(results.count, Self.maxRows)
        let h = Self.top + CGFloat(rows) * Self.rowH + (rows > 0 ? 8 : 0)
        var f = panel.frame
        f.origin.y += f.height - h
        f.size.height = h
        panel.setFrame(f, display: true)
        scroll.frame = NSRect(x: 6, y: 0, width: Self.width - 12, height: h - Self.top)
    }

    func controlTextDidChange(_ obj: Notification) { search(field.stringValue) }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        switch sel {
        case #selector(NSResponder.moveDown(_:)): move(1); return true
        case #selector(NSResponder.moveUp(_:)): move(-1); return true
        case #selector(NSResponder.insertNewline(_:)): runSelected(); return true
        case #selector(NSResponder.cancelOperation(_:)): close(); return true
        default: return false
        }
    }

    private func move(_ d: Int) {
        guard !results.isEmpty else { return }
        let i = min(max(table.selectedRow + d, 0), results.count - 1)
        table.selectRowIndexes([i], byExtendingSelection: false)
        table.scrollRowToVisible(i)
    }

    func runSelected() {
        let i = table.selectedRow
        guard i >= 0, i < results.count else { return }
        let item = results[i]
        close()
        item.run()
    }

    @objc private func clicked() { if table.clickedRow >= 0 { table.selectRowIndexes([table.clickedRow], byExtendingSelection: false); runSelected() } }

    func windowDidResignKey(_ notification: Notification) { close() }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { SoftRow() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let it = results[row]
        let cell = NSView()
        let W = tableView.bounds.width
        let iconView: NSView
        if let sym = it.symbol {
            let iv = NSImageView(image: NSImage(systemSymbolName: sym, accessibilityDescription: nil) ?? NSImage())
            iv.symbolConfiguration = .init(pointSize: 15, weight: .regular)
            iv.contentTintColor = .secondaryLabelColor
            iconView = iv
        } else {
            let sw = NSView()
            sw.wantsLayer = true
            sw.layer?.cornerRadius = 5
            sw.layer?.backgroundColor = NSColor(hex: it.swatch ?? "#FFF4A3").cgColor
            sw.layer?.borderWidth = 0.5
            sw.layer?.borderColor = NSColor.black.withAlphaComponent(0.2).cgColor
            iconView = sw
        }
        iconView.frame = NSRect(x: 14, y: 11, width: 22, height: 22)
        cell.addSubview(iconView)

        let t = NSTextField(labelWithString: it.title)
        t.font = .systemFont(ofSize: 14, weight: .medium)
        t.lineBreakMode = .byTruncatingTail
        t.frame = NSRect(x: 48, y: it.subtitle.isEmpty ? 13 : 22, width: W - 140, height: 18)
        t.autoresizingMask = [.width]
        cell.addSubview(t)
        if !it.subtitle.isEmpty {
            let s = NSTextField(labelWithString: it.subtitle)
            s.font = .systemFont(ofSize: 11.5)
            s.textColor = .secondaryLabelColor
            s.lineBreakMode = .byTruncatingTail
            s.frame = NSRect(x: 48, y: 5, width: W - 140, height: 16)
            s.autoresizingMask = [.width]
            cell.addSubview(s)
        }
        if !it.hint.isEmpty {
            let h = NSTextField(labelWithString: it.hint)
            h.font = .systemFont(ofSize: 12)
            h.textColor = .tertiaryLabelColor
            h.alignment = .right
            h.frame = NSRect(x: W - 90, y: 13, width: 76, height: 18)
            h.autoresizingMask = [.minXMargin]
            cell.addSubview(h)
        }
        return cell
    }
}

/// A soft, rounded selection that keeps the text readable.
final class SoftRow: NSTableRowView {
    override var isEmphasized: Bool { get { false } set {} }
    override func drawSelection(in dirtyRect: NSRect) {
        NSColor.controlAccentColor.withAlphaComponent(0.22).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 2), xRadius: 8, yRadius: 8).fill()
    }
}
