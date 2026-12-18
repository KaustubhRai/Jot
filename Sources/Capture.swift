import AppKit

/// A panel that can take typing without activating Jot, so the app you're in keeps focus.
final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// ⌃⌥N: a small Spotlight-style box at the cursor. Type, press ⏎, and it becomes a note.
final class QuickCapture: NSObject, NSTextViewDelegate, NSWindowDelegate {
    static let shared = QuickCapture()

    private(set) var panel: CapturePanel!
    let text = NSTextView(usingTextLayoutManager: false)
    private let scroll = NSScrollView()
    private let placeholder = NSTextField(labelWithString: "Jot something down…")
    private let hint = NSTextField(labelWithString: "⏎ save    ⌘⏎ save & open    ⇧⏎ new line    esc")
    private static let width: CGFloat = 400
    private static let minHeight: CGFloat = 96
    private static let maxHeight: CGFloat = 280

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() { isVisible ? close() : show() }

    func show() {
        if panel == nil { build() }
        let m = NSEvent.mouseLocation
        let h = panel.frame.height
        panel.setFrame(Store.shared.clamp(NSRect(x: m.x - Self.width / 2, y: m.y - h - 14, width: Self.width, height: h)), display: true)
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(text)
        NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
    }

    /// Hide; whatever you typed is kept as a draft for next time.
    func close() { panel?.orderOut(nil) }

    private func build() {
        panel = CapturePanel(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.minHeight),
                             styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                             backing: .buffered, defer: false)
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { panel.standardWindowButton($0)?.isHidden = true }
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.delegate = self

        let v = NSVisualEffectView()
        v.material = .popover
        v.state = .active
        panel.contentView = v
        let W = Self.width, H = Self.minHeight

        let icon = NSImageView(image: NSImage(systemSymbolName: "note.text.badge.plus", accessibilityDescription: nil)
                               ?? NSImage(systemSymbolName: "note.text", accessibilityDescription: nil)!)
        icon.symbolConfiguration = .init(pointSize: 17, weight: .medium)
        icon.contentTintColor = NSColor(hex: "#E0A800")
        icon.frame = NSRect(x: 16, y: H - 40, width: 24, height: 24)
        icon.autoresizingMask = [.minYMargin]
        v.addSubview(icon)

        scroll.frame = NSRect(x: 46, y: 30, width: W - 62, height: H - 44)
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false   // the title bar is hidden; don't push text down for it
        scroll.contentInsets = NSEdgeInsetsZero
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        let cs = scroll.contentSize
        text.frame = NSRect(origin: .zero, size: cs)
        text.minSize = NSSize(width: 0, height: cs.height)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainer?.widthTracksTextView = true
        text.isRichText = false
        text.allowsUndo = true
        text.drawsBackground = false
        text.font = .systemFont(ofSize: 16)
        text.textContainerInset = NSSize(width: 0, height: 4)
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.delegate = self
        scroll.documentView = text
        v.addSubview(scroll)

        placeholder.font = .systemFont(ofSize: 16)
        placeholder.textColor = .placeholderTextColor
        placeholder.frame = NSRect(x: 51, y: H - 38, width: 260, height: 22)
        placeholder.autoresizingMask = [.minYMargin]
        v.addSubview(placeholder)

        hint.font = .systemFont(ofSize: 10.5)
        hint.textColor = .tertiaryLabelColor
        hint.alignment = .right
        hint.frame = NSRect(x: 16, y: 9, width: W - 32, height: 14)
        hint.autoresizingMask = [.width, .maxYMargin]
        v.addSubview(hint)
    }

    // MARK: Typing

    func textDidChange(_ notification: Notification) {
        placeholder.isHidden = !text.string.isEmpty
        fitHeight()
    }

    /// Grow with the text (top edge fixed), up to a limit.
    private func fitHeight() {
        guard let lm = text.layoutManager, let tc = text.textContainer else { return }
        lm.ensureLayout(for: tc)
        let want = min(max(lm.usedRect(for: tc).height + 8 + 44, Self.minHeight), Self.maxHeight).rounded()
        var f = panel.frame
        guard abs(f.height - want) > 1 else { return }
        f.origin.y += f.height - want
        f.size.height = want
        panel.setFrame(f, display: true)
    }

    func textView(_ tv: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.insertNewline(_:)) {
            let flags = NSApp.currentEvent?.modifierFlags ?? []
            if flags.contains(.shift) { tv.insertNewlineIgnoringFieldEditor(nil); return true }
            save(open: flags.contains(.command))
            return true
        }
        if sel == #selector(NSResponder.cancelOperation(_:)) { close(); return true }
        return false
    }

    func windowDidResignKey(_ notification: Notification) { close() }

    /// Turn the text into a note where the box was. `open` puts you in the note to keep writing.
    func save(open: Bool) {
        let s = text.string.trimmingCharacters(in: .whitespacesAndNewlines)
        let topLeft = NSPoint(x: panel.frame.minX, y: panel.frame.maxY)
        close()
        guard !s.isEmpty else { return }
        text.string = ""
        placeholder.isHidden = false
        fitHeight()
        Store.shared.newNote(text: s, topLeft: topLeft, focus: open)
    }
}
