import AppKit
import UniformTypeIdentifiers

/// Content view that reports hover so the toolbar can fade in/out.
final class HoverView: NSView {
    var onHover: ((Bool) -> Void)?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

/// A label that lets clicks through to what's under it.
final class PassLabel: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Top strip: drag to move (snapping to edges and other notes; hold ⌥ to skip snapping),
/// double-click to collapse/expand.
final class DragBar: NSView {
    var onDoubleClick: (() -> Void)?
    var snap: ((NSPoint) -> NSPoint)?
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDoubleClick?(); return }
        guard let w = window else { return }
        let start = NSEvent.mouseLocation, origin = w.frame.origin
        while let ev = w.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]), ev.type != .leftMouseUp {
            let p = NSEvent.mouseLocation
            var o = NSPoint(x: origin.x + p.x - start.x, y: origin.y + p.y - start.y)
            if !ev.modifierFlags.contains(.option), let snap { o = snap(o) }
            w.setFrameOrigin(o)
        }
    }
}

/// Background image/GIF that always fills the note (aspect-fill, centred, cropped),
/// re-laid out at every size so it is drawn from the original pixels — never a stretched copy.
final class BackdropView: NSView {
    private let imageView = NSImageView()
    private let dim = NSView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        imageView.imageScaling = .scaleAxesIndependently   // we size the view to the right aspect ourselves
        imageView.animates = true                          // GIFs play
        imageView.imageFrameStyle = .none
        imageView.isEditable = false
        addSubview(imageView)
        dim.wantsLayer = true
        addSubview(dim)
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }   // clicks go to the text

    var image: NSImage? {
        didSet { imageView.image = image; isHidden = image == nil; relayout() }
    }

    func setDim(_ color: NSColor, _ amount: CGFloat) {
        dim.layer?.backgroundColor = color.withAlphaComponent(amount).cgColor
    }

    override func setFrameSize(_ newSize: NSSize) { super.setFrameSize(newSize); relayout() }

    private func relayout() {
        dim.frame = bounds
        guard let img = image else { return }
        // Pixel size for the aspect ratio (point size can be off for images with odd DPI).
        let rep = img.representations.first
        let iw = (rep?.pixelsWide ?? 0) > 0 ? CGFloat(rep!.pixelsWide) : img.size.width
        let ih = (rep?.pixelsHigh ?? 0) > 0 ? CGFloat(rep!.pixelsHigh) : img.size.height
        guard iw > 0, ih > 0 else { return }
        let s = max(bounds.width / iw, bounds.height / ih)
        let w = (iw * s).rounded(.up), h = (ih * s).rounded(.up)
        imageView.frame = NSRect(x: ((bounds.width - w) / 2).rounded(), y: ((bounds.height - h) / 2).rounded(), width: w, height: h)
    }
}

/// Text view that toggles checkboxes on click and takes pasted/dropped images.
final class JotTextView: NSTextView {
    var onToggleBox: ((Int) -> Void)?
    var onImages: (([String]) -> Void)?

    // Images (files, screenshots, copied images) or plain text. Rich text from other apps comes in plain.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        [.fileURL, Store.gifType, .png, .tiff, .string]
    }

    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if let names = Store.shared.importImages(from: pboard), !names.isEmpty {
            onImages?(names)
            return true
        }
        guard pboard.availableType(from: [.string]) != nil else { return false }
        return super.readSelection(from: pboard, type: .string)
    }

    override func mouseDown(with event: NSEvent) {
        if let i = boxIndex(at: convert(event.locationInWindow, from: nil)) { onToggleBox?(i); return }
        super.mouseDown(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        if boxIndex(at: convert(event.locationInWindow, from: nil)) != nil { NSCursor.pointingHand.set() }
        else { super.mouseMoved(with: event) }
    }

    /// Index of a checkbox character under `p`, if it starts a line.
    func boxIndex(at p: NSPoint) -> Int? {
        guard let lm = layoutManager, let tc = textContainer, let ts = textStorage, ts.length > 0 else { return nil }
        let tp = NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
        let g = lm.glyphIndex(for: tp, in: tc, fractionOfDistanceThroughGlyph: nil)
        let ci = lm.characterIndexForGlyph(at: g)
        let ns = ts.string as NSString
        guard ci < ns.length, Check.isBox(ns.character(at: ci)),
              ci == 0 || ns.character(at: ci - 1) == 0x0A else { return nil }
        let rect = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc).insetBy(dx: -4, dy: -3)
        return rect.contains(tp) ? ci : nil
    }
}

final class NoteController: NSObject, NSWindowDelegate, NSTextViewDelegate, NSMenuItemValidation {
    var note: Note
    // The window and editor are only built when the note is first shown:
    // a tucked-away note is just data (no window, ~no memory).
    private var _window: NSWindow?
    private var _textView: JotTextView?
    var window: NSWindow { buildUI(); return _window! }
    var textView: JotTextView { buildUI(); return _textView! }
    var hasUI: Bool { _window != nil }
    var isVisible: Bool { _window?.isVisible ?? false }
    private var scroll: NSScrollView!
    private var bar: DragBar!
    private var backdrop: BackdropView!
    private var titleLabel: PassLabel!
    private var buttons: [NSButton] = []
    private var formatButtons: [(NSAttributedString.Key?, NSButton)] = []
    private var rightButtons: [NSButton] = []
    private var listButton: NSButton!
    private var pinButton: NSButton!
    private var bellButton: NSButton!
    private var collapsedFormat: NSButton!
    private var hovering = false
    private var hasImages = false
    private var colorTarget = "bg"
    private var fontCache: [String: (NSFont, Bool)] = [:]
    private var attachments: [String: NSTextAttachment] = [:]
    /// Last single character typed (drives the markdown shortcuts).
    var lastTyped: String?
    var converting = false

    static let barHeight: CGFloat = 26
    static let collapsedHeight: CGFloat = 30
    static let dimLevels: [(String, CGFloat)] = [("None", 0), ("Light", 0.2), ("Medium", 0.4), ("Strong", 0.65)]
    static let linkDetector = try! NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    var ts: NSTextStorage { textView.textStorage! }
    /// Colours as shown right now (preset colours follow Dark Mode when that setting is on).
    var shownColors: (bg: String, fg: String) {
        let dark = Store.shared.settings.adaptiveColors
            && NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return Palette.shown(bg: note.bg, fg: note.fg, dark: dark)
    }
    var fg: NSColor { NSColor(hex: shownColors.fg) }
    /// Set while Jot itself moves the window (so it isn't taken as the user choosing a new home).
    private var relocating = false
    var isCollapsed: Bool { note.collapsed == true }

    init(note: Note) {
        self.note = note
        super.init()
    }

    private func buildUI() {
        guard _window == nil else { return }
        _window = NSWindow(contentRect: note.frame,
                           styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: true)
        _textView = JotTextView(usingTextLayoutManager: false)
        scroll = NSScrollView()
        bar = DragBar()
        backdrop = BackdropView()
        titleLabel = PassLabel(labelWithString: "")
        setupWindow()
        setupText()
        setupBar()
        loadImage()
        applyStyle()
        applyWindowState()
        applyCollapse()
    }

    /// The note with its formatted text captured, for saving.
    func snapshot() -> Note {
        guard hasUI else { return note }     // never shown: the loaded data is already current
        var n = note
        n.text = textView.string
        if cachedSpans == nil { cachedSpans = RichText.spans(from: ts) }   // only re-read text that changed
        n.spans = cachedSpans
        return n
    }
    private var cachedSpans: [Span]?

    /// Replace all text (used by quick capture and the welcome note); markdown is converted.
    func setText(_ s: String) {
        ts.setAttributedString(NSAttributedString(string: s, attributes: visual([:])))
        Markdown.convertAll(self)
        note.text = textView.string
        cachedSpans = nil
        render()
        updateTitle()
    }

    // MARK: Setup

    private func setupWindow() {
        relocating = true
        window.setFrame(Store.shared.resolvedFrame(for: note), display: false)
        relocating = false
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.tabbingMode = .disallowed
        window.isRestorable = false
        window.acceptsMouseMovedEvents = true
        window.minSize = NSSize(width: 140, height: 90)
        window.hasShadow = true
        [.closeButton, .miniaturizeButton, .zoomButton].forEach { window.standardWindowButton($0)?.isHidden = true }
        window.delegate = self

        let content = HoverView(frame: NSRect(origin: .zero, size: note.frame.size))
        content.onHover = { [weak self] inside in self?.setBarVisible(inside) }
        window.contentView = content
    }

    private func setupText() {
        let b = window.contentView!.bounds
        scroll.frame = NSRect(x: 0, y: 0, width: b.width, height: b.height - Self.barHeight)
        scroll.autoresizingMask = [.width, .height]
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay

        let size = scroll.contentSize
        textView.frame = NSRect(origin: .zero, size: size)
        textView.minSize = NSSize(width: 0, height: size.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: size.width, height: .greatestFiniteMagnitude)

        textView.isRichText = true
        textView.importsGraphics = false
        textView.usesFontPanel = false
        textView.usesRuler = false
        textView.allowsUndo = true
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 10, height: 2)
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false   // we detect links ourselves in render()
        textView.delegate = self
        textView.onToggleBox = { [weak self] i in self?.toggleBox(at: i) }
        textView.onImages = { [weak self] names in self?.insertImages(names) }
        ts.setAttributedString(RichText.attributed(note))

        scroll.documentView = textView
        backdrop.frame = b
        backdrop.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(backdrop)
        window.contentView!.addSubview(scroll)
    }

    private func setupBar() {
        let b = window.contentView!.bounds
        bar.frame = NSRect(x: 0, y: b.height - Self.barHeight, width: b.width, height: Self.barHeight)
        bar.autoresizingMask = [.width, .minYMargin]
        bar.alphaValue = 0
        bar.onDoubleClick = { [weak self] in self?.toggleCollapse(nil) }
        bar.snap = { [weak self] o in
            guard let self else { return o }
            return Store.shared.snapped(o, size: self.window.frame.size, for: self.window)
        }
        window.contentView!.addSubview(bar)

        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.frame = NSRect(x: 12, y: b.height - Self.barHeight + 5, width: b.width - 24, height: 16)
        titleLabel.autoresizingMask = [.width, .minYMargin]
        titleLabel.alphaValue = 0
        window.contentView!.addSubview(titleLabel)

        listButton = icon("rectangle.stack", #selector(showLibrary(_:)), "All notes & Trash (⌘O)")
        pinButton = icon("pin", #selector(togglePin(_:)), "Keep on top (⌘T)")
        bellButton = icon("bell.fill", #selector(showReminderMenu(_:)), "Reminder")
        [listButton, pinButton, bellButton].forEach { $0!.autoresizingMask = [.maxXMargin] }

        let fmt: [(String, Selector, String, NSAttributedString.Key?)] = [
            ("bold", #selector(jotBold(_:)), "Bold (⌘B)", .jBold),
            ("italic", #selector(jotItalic(_:)), "Italic (⌘I)", .jItalic),
            ("strikethrough", #selector(jotStrike(_:)), "Strikethrough (⌘⇧X)", .jStrike),
            ("chevron.left.forwardslash.chevron.right", #selector(jotCode(_:)), "Code (⌘E)", .jCode),
            ("checklist", #selector(jotCheckbox(_:)), "Checkbox (⌘⇧L)", nil),
            ("textformat.size.larger", #selector(biggerText(_:)), "Bigger (⌘+)", nil),
            ("textformat.size.smaller", #selector(smallerText(_:)), "Smaller (⌘−)", nil),
        ]
        for f in fmt {
            let btn = icon(f.0, f.1, f.2)
            btn.autoresizingMask = [.maxXMargin]
            formatButtons.append((f.3, btn))
        }
        // On narrow notes the format buttons fold into one menu button.
        collapsedFormat = icon("bold.italic.underline", #selector(showFormatMenu(_:)), "Formatting")
        collapsedFormat.autoresizingMask = [.maxXMargin]

        rightButtons = [
            icon("xmark", #selector(hideNote(_:)), "Tuck away (⌘W)"),
            icon("trash", #selector(deleteNote(_:)), "Move to Trash (⌘⇧⌫)"),
            icon("ellipsis.circle", #selector(showMoreMenu(_:)), "More: font, group, reminder, opacity, export"),
            icon("paintpalette", #selector(showColorMenu(_:)), "Colors"),
            icon("photo", #selector(showImageMenu(_:)), "Background image / GIF"),
        ]
        for (i, btn) in rightButtons.enumerated() {
            btn.frame.origin = NSPoint(x: b.width - 28 - CGFloat(i) * 24, y: 2)
            btn.autoresizingMask = [.minXMargin]
        }
        layoutBar()
    }

    private func icon(_ symbol: String, _ action: Selector, _ tip: String) -> NSButton {
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)
            ?? NSImage(systemSymbolName: "questionmark", accessibilityDescription: tip)!
        let btn = NSButton(image: img, target: self, action: action)
        btn.isBordered = false
        btn.imagePosition = .imageOnly
        btn.symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        btn.toolTip = tip
        btn.frame.size = NSSize(width: 22, height: 22)
        bar.addSubview(btn)
        buttons.append(btn)
        return btn
    }

    /// Place toolbar buttons for the current width: everything when there's room,
    /// formatting folded into one button when narrow, extras dropped when very narrow.
    private func layoutBar() {
        guard listButton != nil else { return }
        let w = window.frame.width
        bellButton.isHidden = note.remindAt == nil
        var x: CGFloat = 6
        for btn in [listButton!, pinButton!, bellButton!] where !btn.isHidden {
            btn.frame.origin = NSPoint(x: x, y: 2); x += 24
        }
        x += 4
        for (i, btn) in rightButtons.enumerated() { btn.isHidden = i >= 2 && w - 28 - CGFloat(i) * 24 < x }
        let rightStart = w - 6 - CGFloat(rightButtons.filter { !$0.isHidden }.count) * 24
        let fullWidth: CGFloat = 7 * 22 + 12
        let showFull = !isCollapsed && x + fullWidth <= rightStart - 4
        for (i, (_, btn)) in formatButtons.enumerated() {
            btn.isHidden = !showFull
            btn.frame.origin = NSPoint(x: x + CGFloat(i) * 22 + (i >= 4 ? 6 : 0) + (i >= 5 ? 6 : 0), y: 2)
        }
        collapsedFormat.frame.origin = NSPoint(x: x, y: 2)
        collapsedFormat.isHidden = showFull || isCollapsed || x + 22 > rightStart
    }

    private func setBarVisible(_ on: Bool) {
        hovering = on
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.15
            bar.animator().alphaValue = on ? 1 : 0
            titleLabel.animator().alphaValue = isCollapsed && !on ? 1 : 0
        }
    }

    private func updateTitle() {
        titleLabel.stringValue = (note.remindAt != nil ? "⏰ " : "") + note.title
    }

    // MARK: Style

    func applyStyle() {
        let bg = NSColor(hex: shownColors.bg)
        window.backgroundColor = bg
        window.appearance = NSAppearance(named: bg.isDark ? .darkAqua : .aqua)
        backdrop.setDim(bg, note.bgDim ?? 0.35)
        bar.wantsLayer = true
        bar.layer?.backgroundColor = backdrop.image == nil ? nil : bg.withAlphaComponent(0.7).cgColor
        textView.insertionPointColor = fg
        textView.selectedTextAttributes = [.backgroundColor: fg.withAlphaComponent(0.18)]
        textView.linkTextAttributes = [.foregroundColor: fg, .underlineStyle: NSUnderlineStyle.single.rawValue,
                                       .underlineColor: fg.withAlphaComponent(0.5), .cursor: NSCursor.pointingHand]
        titleLabel.textColor = fg
        render()
        updateFormatButtons()
    }

    /// Pin, opacity, click-through, reminder bell.
    private func applyWindowState() {
        window.level = note.pinned ? .floating : .normal
        window.collectionBehavior = note.pinned || note.allSpaces == true ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.managed]
        pinButton.image = NSImage(systemSymbolName: note.pinned ? "pin.fill" : "pin", accessibilityDescription: nil)
        window.alphaValue = note.opacity ?? 1
        window.ignoresMouseEvents = note.clickThrough == true
        bellButton.toolTip = note.remindAt.map { "Reminder: " + Ask.format($0) }
        layoutBar()
        updateTitle()
    }

    /// Real font for a run. Returns whether italic had to be faked (font has no italic face).
    private func font(bold: Bool, italic: Bool, code: Bool, scale: CGFloat) -> (NSFont, Bool) {
        let key = "\(bold)\(italic)\(code)\(scale)"
        if let f = fontCache[key] { return f }
        let size = note.size * scale
        var f = code ? NSFont.monospacedSystemFont(ofSize: size * 0.9, weight: .regular) : Palette.font(note.font, size)
        let fm = NSFontManager.shared
        if bold {
            let b = fm.convert(f, toHaveTrait: .boldFontMask)
            f = fm.traits(of: b).contains(.boldFontMask) ? b
                : (NSFont(descriptor: f.fontDescriptor.withSymbolicTraits(.bold), size: f.pointSize) ?? b)
        }
        var fakeItalic = false
        if italic {
            let i = fm.convert(f, toHaveTrait: .italicFontMask)
            if fm.traits(of: i).contains(.italicFontMask) { f = i }
            else if let d = NSFont(descriptor: f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(.italic)), size: f.pointSize),
                    d.fontDescriptor.symbolicTraits.contains(.italic) { f = d }
            else { fakeItalic = true }
        }
        fontCache[key] = (f, fakeItalic)
        return (f, fakeItalic)
    }

    private func paragraph(indent: CGFloat = 0) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.lineSpacing = 2
        p.paragraphSpacing = 1
        p.headIndent = indent
        return p
    }

    private static let ownKeys: [NSAttributedString.Key] = [.jBold, .jItalic, .jStrike, .jCode, .jScale, .jImage]

    /// Visual attributes (font, colour, strike, image…) for a set of our own `jot.*` attributes.
    func visual(_ a: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        let bold = (a[.jBold] as? Bool) == true, italic = (a[.jItalic] as? Bool) == true
        let strike = (a[.jStrike] as? Bool) == true, code = (a[.jCode] as? Bool) == true
        let scale = (a[.jScale] as? CGFloat) ?? 1
        var out: [NSAttributedString.Key: Any] = [:]
        for k in Self.ownKeys { if let v = a[k] { out[k] = v } }
        let (f, fake) = font(bold: bold, italic: italic, code: code, scale: scale)
        out[.font] = f
        out[.foregroundColor] = fg
        out[.paragraphStyle] = paragraph()
        if fake { out[.obliqueness] = 0.18 }
        if strike { out[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if code { out[.backgroundColor] = fg.withAlphaComponent(0.09) }
        if let name = a[.jImage] as? String, let att = attachment(name) { out[.attachment] = att }
        return out
    }

    /// Typing attributes never carry an image (that would turn typed letters into pictures).
    func typingVisual(_ a: [NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any] {
        var a = a
        a[.jImage] = nil
        a[.attachment] = nil
        return visual(a)
    }

    /// Inline image, scaled down to fit the note's width (never up, so it stays sharp).
    private func attachment(_ name: String) -> NSTextAttachment? {
        let att: NSTextAttachment
        if let a = attachments[name] { att = a } else {
            guard let img = NSImage(contentsOf: Store.shared.imageURL(name)) else { return nil }
            att = NSTextAttachment()
            att.image = img
            attachments[name] = att
        }
        guard let s = att.image?.size, s.width > 0, s.height > 0 else { return att }
        let tc = textView.textContainer
        let maxW = max(40, (tc?.size.width ?? 260) - 2 * (tc?.lineFragmentPadding ?? 5) - 4)
        let k = min(1, maxW / s.width)
        att.bounds = CGRect(x: 0, y: 0, width: (s.width * k).rounded(), height: (s.height * k).rounded())
        return att
    }

    /// Text range touched since the last render (typing re-styles just these paragraphs).
    private var pendingEdit: NSRange?

    /// Re-style only the paragraphs that were edited.
    private func renderPending() {
        guard let e = pendingEdit else { return }
        pendingEdit = nil
        let len = ts.length
        let loc = min(e.location, len)
        let r = NSRange(location: loc, length: min(e.length, len - loc))
        render((ts.string as NSString).paragraphRange(for: r))
    }

    /// Recompute how text looks from its `jot.*` attributes, plus list lines and links.
    /// `range` = only those (whole) paragraphs; nil = everything (style changes, loading).
    func render(_ range: NSRange? = nil) {
        if range == nil {
            fontCache.removeAll(keepingCapacity: true)
            hasImages = false
            pendingEdit = nil
        }
        let full = range ?? NSRange(location: 0, length: ts.length)
        if full.length > 0 {
            let ns = ts.string as NSString
            ts.beginEditing()
            ts.enumerateAttributes(in: full, options: []) { a, r, _ in
                var a = a
                if a[.jImage] != nil {
                    // only the attachment character itself may be an image
                    if (0..<r.length).allSatisfy({ ns.character(at: r.location + $0) == Check.attachU }) { hasImages = true }
                    else { a[.jImage] = nil }
                }
                ts.setAttributes(visual(a), range: r)
            }

            let boxFont = NSFont.systemFont(ofSize: note.size * 1.12)
            let boxIndent = ("☐ " as NSString).size(withAttributes: [.font: boxFont]).width
            let bulletIndent = ("• " as NSString).size(withAttributes: [.font: Palette.font(note.font, note.size)]).width
            var loc = full.location
            while loc < NSMaxRange(full) {
                let pr = ns.paragraphRange(for: NSRange(location: loc, length: 0))
                if pr.length > 0 {
                    let c0 = ns.character(at: pr.location)
                    if Check.isBox(c0) {
                        let done = c0 == Check.doneU
                        ts.addAttribute(.paragraphStyle, value: paragraph(indent: boxIndent), range: pr)
                        ts.addAttributes([.font: boxFont, .foregroundColor: fg.withAlphaComponent(done ? 0.55 : 0.8)],
                                         range: NSRange(location: pr.location, length: 1))
                        ts.removeAttribute(.strikethroughStyle, range: NSRange(location: pr.location, length: 1))
                        if done, pr.length > 1 {
                            ts.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue,
                                              .foregroundColor: fg.withAlphaComponent(0.45)],
                                             range: NSRange(location: pr.location + 1, length: pr.length - 1))
                        }
                    } else if c0 == Check.bulletU, pr.length > 1, ns.character(at: pr.location + 1) == 0x20 {
                        ts.addAttribute(.paragraphStyle, value: paragraph(indent: bulletIndent), range: pr)
                        ts.addAttribute(.foregroundColor, value: fg.withAlphaComponent(0.7), range: NSRange(location: pr.location, length: 1))
                    }
                }
                loc = NSMaxRange(pr)
            }
            for m in Self.linkDetector.matches(in: ts.string, range: full) {   // links never span paragraphs
                if let u = m.url { ts.addAttribute(.link, value: u, range: m.range) }
            }
            ts.endEditing()
        }
        textView.typingAttributes = typingVisual(textView.typingAttributes)
    }

    func changed() { Store.shared.scheduleSave() }

    // MARK: Show / hide / collapse

    /// Bring forward without taking focus from the app you're in.
    func reveal() {
        if NSApp.isActive { window.orderFront(nil) } else { window.orderFrontRegardless() }
    }

    func show(focus: Bool) {
        note.isOpen = true
        if let g = note.group, Store.shared.isHidden(g) { Store.shared.setGroup(g, visible: true) }
        if focus {
            if note.clickThrough == true { note.clickThrough = nil; applyWindowState() }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            if !isCollapsed { window.makeFirstResponder(textView) }
        } else {
            reveal()
        }
        changed()
    }

    func hide() {
        guard hasUI else { note.isOpen = false; changed(); return }
        if textView.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, note.bgImage == nil {
            Store.shared.discard(self); return
        }
        note.isOpen = false
        window.orderOut(nil)
        changed()
        releaseUISoon()
    }

    /// After a note is put away, free its window and editor (rebuilt in a few ms when shown again).
    func releaseUISoon() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.hasUI, !self.window.isVisible else { return }
            self.releaseUI()
        }
    }

    private func releaseUI() {
        guard hasUI else { return }
        note = snapshot()          // keep text & formatting as data
        cachedSpans = nil
        teardown()
        _window = nil; _textView = nil
        scroll = nil; bar = nil; backdrop = nil; titleLabel = nil
        buttons = []; formatButtons = []; rightButtons = []
        listButton = nil; pinButton = nil; bellButton = nil; collapsedFormat = nil
        attachments = [:]; fontCache = [:]
        hovering = false; hasImages = false; pendingEdit = nil
    }

    func teardown() {
        guard hasUI else { return }
        window.delegate = nil
        textView.delegate = nil
        window.orderOut(nil)
        window.close()
    }

    private func applyCollapse() {
        scroll.isHidden = isCollapsed
        if isCollapsed {
            window.minSize = NSSize(width: 140, height: Self.collapsedHeight)
            window.maxSize = NSSize(width: 10_000, height: Self.collapsedHeight)
            if window.firstResponder === textView { window.makeFirstResponder(nil) }
        } else {
            window.minSize = NSSize(width: 140, height: 90)
            window.maxSize = NSSize(width: 10_000, height: 10_000)
        }
        titleLabel.alphaValue = isCollapsed && !hovering ? 1 : 0
        updateTitle()
        layoutBar()
    }

    /// Fold the note to a thin title strip (keeping its top edge in place), or unfold it.
    @objc func toggleCollapse(_ sender: Any?) {
        var f = window.frame
        if isCollapsed {
            note.collapsed = nil
            applyCollapse()
            let h = max(note.expandedHeight ?? 240, 90)
            f.origin.y -= h - f.height
            f.size.height = h
            window.setFrame(Store.shared.clamp(f), display: true, animate: window.isVisible)
            if window.isKeyWindow { window.makeFirstResponder(textView) }
        } else {
            note.expandedHeight = f.height
            note.collapsed = true
            applyCollapse()
            f.origin.y += f.height - Self.collapsedHeight
            f.size.height = Self.collapsedHeight
            window.setFrame(f, display: true, animate: window.isVisible)
        }
        note.frame = window.frame
        changed()
    }

    // MARK: Text formatting (selection, or what you type next)

    @objc func jotBold(_ sender: Any?) { toggle(.jBold) }
    @objc func jotItalic(_ sender: Any?) { toggle(.jItalic) }
    @objc func jotStrike(_ sender: Any?) { toggle(.jStrike) }
    @objc func jotCode(_ sender: Any?) { toggle(.jCode) }

    private func toggle(_ key: NSAttributedString.Key) {
        let r = textView.selectedRange()
        if r.length == 0 {
            var ta = textView.typingAttributes
            ta[key] = (ta[key] as? Bool) == true ? nil : true
            textView.typingAttributes = typingVisual(ta)
            updateFormatButtons()
            return
        }
        var allOn = true
        ts.enumerateAttribute(key, in: r, options: []) { v, _, stop in
            if (v as? Bool) != true { allOn = false; stop.pointee = true }
        }
        guard textView.shouldChangeText(in: r, replacementString: nil) else { return }
        if allOn { ts.removeAttribute(key, range: r) } else { ts.addAttribute(key, value: true, range: r) }
        textView.didChangeText()
        updateFormatButtons()
    }

    /// With a selection: step that text's size. Without: the whole note's size.
    @objc func biggerText(_ sender: Any?) { stepSize(+1) }
    @objc func smallerText(_ sender: Any?) { stepSize(-1) }

    private func stepSize(_ dir: Int) {
        let r = textView.selectedRange()
        guard r.length > 0 else { return setSize(min(max(note.size + CGFloat(dir * 2), 9), 96)) }
        let cur = (ts.attribute(.jScale, at: r.location, effectiveRange: nil) as? CGFloat) ?? 1
        let scales = RichText.scales
        let idx = scales.firstIndex { $0 >= cur - 0.001 } ?? 2
        let next = scales[min(max(idx + dir, 0), scales.count - 1)]
        guard textView.shouldChangeText(in: r, replacementString: nil) else { return }
        if next == 1 { ts.removeAttribute(.jScale, range: r) } else { ts.addAttribute(.jScale, value: next, range: r) }
        textView.didChangeText()
    }

    private func setSize(_ s: CGFloat) { note.size = s; applyStyle(); changed() }

    @objc private func pickScale(_ s: NSMenuItem) {
        let r = textView.selectedRange()
        guard r.length > 0, textView.shouldChangeText(in: r, replacementString: nil) else { return }
        let v = s.representedObject as! CGFloat
        if v == 1 { ts.removeAttribute(.jScale, range: r) } else { ts.addAttribute(.jScale, value: v, range: r) }
        textView.didChangeText()
    }

    @objc func clearFormatting(_ sender: Any?) {
        let r = textView.selectedRange()
        guard r.length > 0, textView.shouldChangeText(in: r, replacementString: nil) else { return }
        for k in [NSAttributedString.Key.jBold, .jItalic, .jStrike, .jCode, .jScale] { ts.removeAttribute(k, range: r) }
        textView.didChangeText()
        updateFormatButtons()
    }

    private func updateFormatButtons() {
        let r = textView.selectedRange()
        let a = r.length > 0 && r.location < ts.length ? ts.attributes(at: r.location, effectiveRange: nil) : textView.typingAttributes
        for (key, btn) in formatButtons {
            let on = key.map { (a[$0] as? Bool) == true } ?? false
            btn.contentTintColor = on ? fg : fg.withAlphaComponent(0.5)
        }
        for btn in buttons where !formatButtons.contains(where: { $0.1 === btn }) {
            btn.contentTintColor = fg.withAlphaComponent(0.55)
        }
    }

    // MARK: Lists & checkboxes

    func hasBox(_ ns: NSString, _ i: Int) -> Bool { i < ns.length && Check.isBox(ns.character(at: i)) }

    /// A checkbox or bullet starting at `i`: its length and what the next line should start with.
    func listPrefix(_ ns: NSString, _ i: Int) -> (len: Int, next: String)? {
        guard i < ns.length else { return nil }
        let c = ns.character(at: i)
        let space = i + 1 < ns.length && ns.character(at: i + 1) == 0x20
        if Check.isBox(c) { return (space ? 2 : 1, "\(Check.open) ") }
        if c == Check.bulletU, space { return (2, "• ") }
        return nil
    }

    /// Replace text in an undoable way.
    func replace(_ r: NSRange, _ s: String) {
        replace(r, NSAttributedString(string: s, attributes: visual([:])))
    }

    func replace(_ r: NSRange, _ s: NSAttributedString) {
        guard textView.shouldChangeText(in: r, replacementString: s.string) else { return }
        ts.replaceCharacters(in: r, with: s)
        textView.didChangeText()
    }

    /// Tick / untick. The item stays; render() crosses it out when ticked.
    func toggleBox(at i: Int) {
        let ns = ts.string as NSString
        let r = NSRange(location: i, length: 1)
        let new = ns.character(at: i) == Check.openU ? String(Check.done) : String(Check.open)
        guard textView.shouldChangeText(in: r, replacementString: new) else { return }
        ts.replaceCharacters(in: r, with: new)   // keeps the existing attributes
        textView.didChangeText()
    }

    /// Add checkboxes to the selected lines (bullets become boxes), or remove them if they all have one.
    @objc func jotCheckbox(_ sender: Any?) {
        let ns = ts.string as NSString
        let sel = textView.selectedRange()
        let pr = ns.paragraphRange(for: sel)
        var starts: [Int] = []
        var loc = pr.location
        repeat {
            let p = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            starts.append(p.location)
            loc = NSMaxRange(p)
        } while loc < NSMaxRange(pr)

        let remove = starts.allSatisfy { hasBox(ns, $0) }
        var deltaFirst = 0, deltaTotal = 0
        textView.breakUndoCoalescing()
        textView.undoManager?.beginUndoGrouping()
        for s in starts.reversed() {
            var d = 0
            if remove {
                let len = listPrefix(ns, s)!.len
                d = -len
                replace(NSRange(location: s, length: len), "")
            } else if !hasBox(ns, s) {
                if let lp = listPrefix(ns, s) {            // bullet → checkbox
                    d = 2 - lp.len
                    replace(NSRange(location: s, length: lp.len), "\(Check.open) ")
                } else {
                    d = 2
                    replace(NSRange(location: s, length: 0), "\(Check.open) ")
                }
            }
            deltaTotal += d
            if s == starts.first { deltaFirst = d }
        }
        textView.undoManager?.endUndoGrouping()
        let newLoc = max(pr.location, sel.location + deltaFirst)
        textView.setSelectedRange(NSRange(location: newLoc, length: max(0, sel.length + deltaTotal - deltaFirst)))
    }

    private func isHeading(_ p: NSRange) -> Bool {
        guard p.length > 0, p.location < ts.length else { return false }
        let a = ts.attributes(at: p.location, effectiveRange: nil)
        return (a[.jBold] as? Bool) == true && ((a[.jScale] as? CGFloat) ?? 1) >= 1.25
    }

    func textView(_ tv: NSTextView, doCommandBy sel: Selector) -> Bool {
        let ns = tv.string as NSString
        let r = tv.selectedRange()
        let p = ns.paragraphRange(for: NSRange(location: r.location, length: 0))

        if sel == #selector(NSResponder.insertNewline(_:)) {
            if let lp = listPrefix(ns, p.location) {
                let body = ns.substring(with: NSRange(location: p.location + lp.len, length: p.length - lp.len))
                if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    replace(NSRange(location: p.location, length: lp.len), "")   // Enter on an empty item ends the list
                } else {
                    tv.insertText("\n" + lp.next, replacementRange: r)          // next item (unticked)
                }
                return true
            }
            if isHeading(p) {                                                    // after a heading, back to normal text
                tv.insertText("\n", replacementRange: r)
                var ta = tv.typingAttributes
                ta[.jBold] = nil; ta[.jScale] = nil
                tv.typingAttributes = typingVisual(ta)
                return true
            }
            return false
        }
        if sel == #selector(NSResponder.deleteBackward(_:)), r.length == 0,
           let lp = listPrefix(ns, p.location), r.location == p.location + lp.len {
            replace(NSRange(location: p.location, length: lp.len), "")           // backspace removes the box/bullet
            return true
        }
        return false
    }

    // MARK: Inline images

    /// Put pasted/dropped images into the text, each on its own line.
    func insertImages(_ names: [String]) {
        let r = textView.selectedRange()
        let ns = ts.string as NSString
        let newline = NSAttributedString(string: "\n", attributes: visual([:]))
        let s = NSMutableAttributedString()
        if r.location > 0, ns.character(at: r.location - 1) != 0x0A { s.append(newline) }
        for (i, n) in names.enumerated() {
            if i > 0 { s.append(newline) }
            s.append(NSAttributedString(string: "\u{FFFC}", attributes: visual([.jImage: n])))
        }
        s.append(newline)
        replace(r, s)
        textView.setSelectedRange(NSRange(location: r.location + s.length, length: 0))
    }

    // MARK: Other actions (also reachable from the main menu via the responder chain)

    @objc func hideNote(_ sender: Any?) { hide() }
    @objc func deleteNote(_ sender: Any?) { Store.shared.moveToTrash(self) }
    @objc func showLibrary(_ sender: Any?) { Library.shared.show() }

    @objc func togglePin(_ sender: Any?) {
        note.pinned.toggle()
        if !note.pinned { note.clickThrough = nil }
        applyWindowState(); changed()
    }

    @objc private func pickFont(_ s: NSMenuItem) { note.font = s.representedObject as! String; applyStyle(); changed() }
    @objc private func pickSize(_ s: NSMenuItem) { setSize(CGFloat(s.tag)) }

    @objc private func pickBG(_ s: NSMenuItem) {
        note.bg = s.representedObject as! String
        // keep text readable when flipping between light & dark backgrounds
        let bgDark = NSColor(hex: note.bg).isDark
        if NSColor(hex: note.fg).isDark == bgDark { note.fg = bgDark ? "#F4F4F4" : "#1F1F1F" }
        applyStyle(); changed()
    }
    @objc private func pickFG(_ s: NSMenuItem) { note.fg = s.representedObject as! String; applyStyle(); changed() }

    @objc private func customColor(_ s: NSMenuItem) {
        colorTarget = s.representedObject as! String
        let p = NSColorPanel.shared
        p.setTarget(nil); p.setAction(nil)
        p.color = NSColor(hex: colorTarget == "bg" ? note.bg : note.fg)
        p.isContinuous = true
        p.setTarget(self); p.setAction(#selector(colorPanelChanged(_:)))
        p.orderFront(nil)
    }
    @objc private func colorPanelChanged(_ p: NSColorPanel) {
        if colorTarget == "bg" { note.bg = p.color.hex } else { note.fg = p.color.hex }
        applyStyle(); changed()
    }

    // MARK: Opacity & click-through

    @objc private func opacityChanged(_ s: NSSlider) { setOpacity(CGFloat(s.doubleValue)) }

    func setOpacity(_ v: CGFloat) {
        note.opacity = v >= 0.99 ? nil : max(0.25, v)
        window.alphaValue = note.opacity ?? 1
        changed()
    }

    @objc func toggleClickThrough(_ sender: Any?) {
        if note.clickThrough == true {
            note.clickThrough = nil
        } else {
            note.clickThrough = true
            note.pinned = true              // an overlay only makes sense on top
            if note.opacity == nil { note.opacity = 0.8 }
            if isBundledApp, !Store.shared.settings.clickThroughTipShown {
                Store.shared.settings.clickThroughTipShown = true
                Store.shared.saveSettings()
                let a = NSAlert()
                a.messageText = "This note is now click-through"
                a.informativeText = "Clicks go to whatever is behind it, so it can sit over your work.\n\nTo use it again, pick it in Jot’s menu bar list, or choose “Make Notes Clickable Again” there."
                a.runModal()
            }
        }
        applyWindowState(); changed()
    }

    // MARK: Groups

    func setGroup(_ g: String?) { note.group = g; changed() }

    @objc private func pickGroup(_ s: NSMenuItem) { setGroup(s.representedObject as? String) }

    @objc private func newGroup(_ sender: Any?) {
        guard let name = Ask.text("New Group", info: "Notes in a group can be shown or hidden together from the menu bar.",
                                  placeholder: "e.g. Work"),
              let g = Store.shared.addGroup(name) else { return }
        setGroup(g)
    }

    // MARK: Reminders

    func setReminder(_ d: Date?) {
        note.remindAt = d
        if d != nil { Notify.requestPermission() }
        applyWindowState(); changed()
        Store.shared.scheduleReminders()
    }

    @objc private func remindPreset(_ s: NSMenuItem) { setReminder(s.representedObject as? Date) }
    @objc private func clearReminder(_ sender: Any?) { setReminder(nil) }

    @objc private func customReminder(_ sender: Any?) {
        var info = "Type a time, like “5pm”, “tomorrow 9am”, “friday noon” or “in 20 min”."
        while let s = Ask.text("Remind me…", info: info, placeholder: "5pm", ok: "Set Reminder") {
            if let d = Ask.parseDate(s) { setReminder(d); return }
            info = "Couldn’t understand “\(s)”. Try “5pm”, “tomorrow 9am” or “in 20 min”."
        }
    }

    /// Time's up: bring the note forward, give it a little shake and a sound, and post a notification.
    func fireReminder() {
        let fired = note
        note.remindAt = nil
        if isCollapsed { toggleCollapse(nil) }
        show(focus: false)
        window.orderFrontRegardless()
        NSSound(named: "Glass")?.play()
        let f = window.frame
        for (i, dx) in ([-10, 10, -8, 8, -4, 4, 0] as [CGFloat]).enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05 * Double(i)) { [weak self] in
                self?.window.setFrameOrigin(NSPoint(x: f.minX + dx, y: f.minY))
            }
        }
        Notify.reminder(fired)
        applyWindowState(); changed()
    }

    // MARK: Background image

    private func loadImage() {
        backdrop.image = note.bgImage.flatMap { NSImage(contentsOf: Store.shared.imageURL($0)) }
    }

    @objc func chooseImage(_ sender: Any?) {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.allowsMultipleSelection = false
        p.message = "Choose a picture or GIF for this note’s background"
        NSApp.activate(ignoringOtherApps: true)
        p.beginSheetModal(for: window) { [weak self] r in
            guard let self, r == .OK, let url = p.url, NSImage(contentsOf: url) != nil,
                  let name = Store.shared.importImage(url) else { return }
            self.setImage(name)
        }
    }

    /// Use an image already copied into Jot's folder as the background.
    func setImage(_ name: String) {
        let old = note.bgImage
        note.bgImage = name
        Store.shared.removeImage(old)
        loadImage(); applyStyle(); changed()
    }

    @objc private func removeImage(_ sender: Any?) {
        Store.shared.removeImage(note.bgImage)
        note.bgImage = nil
        loadImage(); applyStyle(); changed()
    }

    @objc private func pickDim(_ s: NSMenuItem) {
        note.bgDim = s.representedObject as? CGFloat
        applyStyle(); changed()
    }

    // MARK: Menus

    private func popUp(_ m: NSMenu, _ sender: NSView) {
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 4), in: sender)
    }

    private func add(_ m: NSMenu, _ title: String, _ action: Selector, _ obj: Any? = nil, on: Bool = false) {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
        it.target = self
        it.representedObject = obj
        it.state = on ? .on : .off
        m.addItem(it)
    }

    @objc private func showImageMenu(_ sender: NSButton) {
        guard note.bgImage != nil else { return chooseImage(nil) }
        let m = NSMenu()
        add(m, "Change Image or GIF…", #selector(chooseImage(_:)))
        m.addItem(.separator())
        m.addItem(header("Fade (for readable text)"))
        for (name, v) in Self.dimLevels {
            add(m, name, #selector(pickDim(_:)), v, on: abs((note.bgDim ?? 0.35) - v) < 0.01)
        }
        m.addItem(.separator())
        add(m, "Remove Image", #selector(removeImage(_:)))
        popUp(m, sender)
    }

    @objc private func showFormatMenu(_ sender: NSButton) {
        let m = NSMenu()
        for (t, a) in [("Bold  ⌘B", #selector(jotBold(_:))), ("Italic  ⌘I", #selector(jotItalic(_:))),
                       ("Strikethrough  ⌘⇧X", #selector(jotStrike(_:))), ("Code  ⌘E", #selector(jotCode(_:))),
                       ("Checkbox  ⌘⇧L", #selector(jotCheckbox(_:))),
                       ("Bigger  ⌘+", #selector(biggerText(_:))), ("Smaller  ⌘−", #selector(smallerText(_:)))] {
            add(m, t, a)
        }
        popUp(m, sender)
    }

    @objc private func showColorMenu(_ sender: NSButton) {
        let m = NSMenu()
        m.addItem(header("Background"))
        for (name, hex) in Palette.backgrounds { m.addItem(colorItem(name, hex, #selector(pickBG(_:)), note.bg)) }
        add(m, "Custom Background…", #selector(customColor(_:)), "bg")
        add(m, note.bgImage == nil ? "Background Image or GIF…" : "Change Background Image…", #selector(chooseImage(_:)))
        m.addItem(.separator())
        m.addItem(header("Text"))
        for (name, hex) in Palette.texts { m.addItem(colorItem(name, hex, #selector(pickFG(_:)), note.fg)) }
        add(m, "Custom Text Color…", #selector(customColor(_:)), "fg")
        m.items.forEach { if $0.action != nil { $0.target = self } }
        popUp(m, sender)
    }

    private func fontMenu() -> NSMenu {
        let m = NSMenu()
        for f in Palette.fonts where Palette.isAvailable(f) {
            let it = NSMenuItem(title: f, action: #selector(pickFont(_:)), keyEquivalent: "")
            it.attributedTitle = NSAttributedString(string: f, attributes: [.font: Palette.font(f, 13)])
            it.representedObject = f; it.target = self
            it.state = note.font == f ? .on : .off
            m.addItem(it)
        }
        m.addItem(.separator())
        let all = NSMenuItem(title: "All Fonts", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for f in NSFontManager.shared.availableFontFamilies where !f.hasPrefix(".") {
            add(sub, f, #selector(pickFont(_:)), f, on: note.font == f)
        }
        all.submenu = sub
        m.addItem(all)
        return m
    }

    private func reminderMenu() -> NSMenu {
        let m = NSMenu()
        if let d = note.remindAt {
            m.addItem(header("Reminds " + Ask.format(d)))
            add(m, "Clear Reminder", #selector(clearReminder(_:)))
            m.addItem(.separator())
        }
        let cal = Calendar.current, now = Date()
        add(m, "In 15 Minutes", #selector(remindPreset(_:)), now.addingTimeInterval(15 * 60))
        add(m, "In 1 Hour", #selector(remindPreset(_:)), now.addingTimeInterval(3600))
        if let six = cal.date(bySettingHour: 18, minute: 0, second: 0, of: now), six > now.addingTimeInterval(600) {
            add(m, "This Evening (6 PM)", #selector(remindPreset(_:)), six)
        }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now),
           let nine = cal.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) {
            add(m, "Tomorrow Morning (9 AM)", #selector(remindPreset(_:)), nine)
        }
        add(m, "Custom…", #selector(customReminder(_:)))
        return m
    }

    @objc private func showReminderMenu(_ sender: NSButton) { popUp(reminderMenu(), sender) }

    private func submenu(_ title: String, _ menu: NSMenu, _ symbol: String? = nil) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        it.submenu = menu
        if let symbol { it.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return it
    }

    /// The "…" menu: font, size, group, reminder, opacity, click-through, collapse, export.
    func moreMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(submenu("Font: \(note.font)", fontMenu(), "textformat"))
        let sizes = NSMenu()
        for s in Palette.sizes {
            let it = NSMenuItem(title: "\(s) pt", action: #selector(pickSize(_:)), keyEquivalent: "")
            it.tag = s; it.target = self; it.state = Int(note.size) == s ? .on : .off
            sizes.addItem(it)
        }
        m.addItem(submenu("Note Size: \(Int(note.size)) pt", sizes, "textformat.size"))
        m.addItem(.separator())

        let groups = NSMenu()
        add(groups, "None", #selector(pickGroup(_:)), nil, on: note.group == nil)
        for g in Store.shared.settings.groups { add(groups, g, #selector(pickGroup(_:)), g, on: note.group == g) }
        groups.addItem(.separator())
        add(groups, "New Group…", #selector(newGroup(_:)))
        m.addItem(submenu("Group: \(note.group ?? "None")", groups, "folder"))
        m.addItem(submenu(note.remindAt.map { "Reminder: " + Ask.format($0) } ?? "Remind Me", reminderMenu(), "bell"))
        m.addItem(.separator())

        // Opacity slider
        let v = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 28))
        let icon = NSImageView(image: NSImage(systemSymbolName: "circle.lefthalf.filled", accessibilityDescription: nil)!)
        icon.frame = NSRect(x: 14, y: 6, width: 16, height: 16)
        icon.contentTintColor = .labelColor
        v.addSubview(icon)
        let label = NSTextField(labelWithString: "Opacity")
        label.font = .menuFont(ofSize: 0)
        label.frame = NSRect(x: 38, y: 5, width: 60, height: 18)
        v.addSubview(label)
        let slider = NSSlider(value: Double(note.opacity ?? 1), minValue: 0.25, maxValue: 1, target: self, action: #selector(opacityChanged(_:)))
        slider.isContinuous = true
        slider.controlSize = .small
        slider.frame = NSRect(x: 100, y: 4, width: 124, height: 20)
        v.addSubview(slider)
        let op = NSMenuItem(); op.view = v
        m.addItem(op)
        add(m, "Click-Through Overlay", #selector(toggleClickThrough(_:)), on: note.clickThrough == true)
        add(m, "Keep on Top", #selector(togglePin(_:)), on: note.pinned)
        add(m, "Show on All Desktops", #selector(toggleAllSpaces(_:)), on: note.pinned || note.allSpaces == true)
        add(m, isCollapsed ? "Expand  (⌘M)" : "Collapse to Title  (⌘M)", #selector(toggleCollapse(_:)))
        m.addItem(.separator())

        let export = NSMenu()
        add(export, "Markdown…", #selector(exportMarkdown(_:)))
        add(export, "PDF…", #selector(exportPDF(_:)))
        export.addItem(.separator())
        add(export, "Copy as Markdown", #selector(copyMarkdown(_:)))
        m.addItem(submenu("Export", export, "square.and.arrow.up"))
        m.addItem(.separator())
        add(m, "Move to Trash", #selector(deleteNote(_:)))
        return m
    }

    @objc private func showMoreMenu(_ sender: NSButton) { popUp(moreMenu(), sender) }

    /// Format items at the top of the text's right-click menu.
    func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        var idx = 0
        func ins(_ it: NSMenuItem) { menu.insertItem(it, at: idx); idx += 1 }
        for (t, a) in [("Bold", #selector(jotBold(_:))), ("Italic", #selector(jotItalic(_:))),
                       ("Strikethrough", #selector(jotStrike(_:))), ("Code", #selector(jotCode(_:))),
                       ("Checkbox", #selector(jotCheckbox(_:)))] {
            let it = NSMenuItem(title: t, action: a, keyEquivalent: ""); it.target = self; ins(it)
        }
        let sub = NSMenu()
        for (name, v) in [("Small", 0.75), ("Normal", 1), ("Large", 1.5), ("Huge", 2.5)] as [(String, CGFloat)] {
            add(sub, name, #selector(pickScale(_:)), v)
        }
        ins(submenu("Text Size", sub))
        let clear = NSMenuItem(title: "Clear Formatting", action: #selector(clearFormatting(_:)), keyEquivalent: ""); clear.target = self
        ins(clear)
        ins(.separator())
        return menu
    }

    private func header(_ t: String) -> NSMenuItem {
        let it = NSMenuItem(title: t, action: nil, keyEquivalent: "")
        it.attributedTitle = NSAttributedString(string: t.uppercased(), attributes: [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor])
        it.isEnabled = false
        return it
    }

    private func colorItem(_ name: String, _ hex: String, _ action: Selector, _ current: String) -> NSMenuItem {
        let it = NSMenuItem(title: name, action: action, keyEquivalent: "")
        it.image = NSColor(hex: hex).swatch()
        it.representedObject = hex
        it.state = current.caseInsensitiveCompare(hex) == .orderedSame ? .on : .off
        return it
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let r = textView.selectedRange()
        switch item.action {
        case #selector(togglePin(_:)): item.state = note.pinned ? .on : .off
        case #selector(toggleCollapse(_:)) where item.keyEquivalent == "m":
            item.title = isCollapsed ? "Expand Note" : "Collapse to Title"
        case #selector(pickScale(_:)), #selector(clearFormatting(_:)): return r.length > 0
        case #selector(jotBold(_:)), #selector(jotItalic(_:)), #selector(jotStrike(_:)), #selector(jotCode(_:)):
            let key: NSAttributedString.Key = item.action == #selector(jotBold(_:)) ? .jBold
                : item.action == #selector(jotItalic(_:)) ? .jItalic
                : item.action == #selector(jotStrike(_:)) ? .jStrike : .jCode
            let a = r.length > 0 && r.location < ts.length ? ts.attributes(at: r.location, effectiveRange: nil) : textView.typingAttributes
            item.state = (a[key] as? Bool) == true ? .on : .off
            return !isCollapsed
        default: break
        }
        return true
    }

    // MARK: Delegates

    func textView(_ tv: NSTextView, shouldChangeTextIn r: NSRange, replacementString s: String?) -> Bool {
        if !converting { lastTyped = (r.length == 0 && s?.count == 1) ? s : nil }
        let edit = NSRange(location: r.location, length: max(s.map { ($0 as NSString).length } ?? r.length, 1))
        pendingEdit = pendingEdit.map { NSUnionRange($0, edit) } ?? edit
        return true
    }

    func textDidChange(_ notification: Notification) {
        if !converting, let ch = lastTyped {
            lastTyped = nil
            converting = true
            Markdown.typed(ch, in: self)
            converting = false
        }
        note.text = textView.string
        note.modified = Date()
        cachedSpans = nil
        renderPending()
        updateTitle()
        changed()
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        if textView.typingAttributes[.jImage] != nil { textView.typingAttributes = typingVisual(textView.typingAttributes) }
        updateFormatButtons()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { hide(); return false }

    /// Remember which display the note is on (and where on it), so it returns there.
    private func rememberHome() {
        note.frame = window.frame
        guard !relocating, let s = window.screen ?? NSScreen.screens.first(where: { $0.frame.intersects(window.frame) }) else { return }
        note.screenID = s.uuid
        note.screenOffset = CGPoint(x: window.frame.minX - s.frame.minX, y: window.frame.minY - s.frame.minY)
    }

    func relocate(to f: CGRect) {
        guard hasUI, f != window.frame else { return }
        relocating = true
        window.setFrame(f, display: true)
        relocating = false
    }

    @objc func toggleAllSpaces(_ sender: Any?) {
        note.allSpaces = note.allSpaces == true ? nil : true
        applyWindowState(); changed()
    }

    func windowDidMove(_ notification: Notification) { rememberHome(); changed() }
    func windowDidResize(_ notification: Notification) {
        rememberHome()
        layoutBar()
        if hasImages { render() }      // re-fit inline images to the new width
        changed()
    }
}
