import AppKit
import UniformTypeIdentifiers

// MARK: - Note model

struct Note: Codable {
    var id = UUID()
    var text = ""
    var frame: CGRect
    var bg = "#FFF4A3"
    var fg = "#1F1F1F"
    var font = "System"
    var size: CGFloat = 15
    var isOpen = true
    var pinned = false
    var created = Date()
    /// Formatted runs. `nil` for notes saved before formatting existed (plain `text` is used then).
    var spans: [Span]?
    var modified: Date?
    /// Set when the note is in the Trash.
    var deletedAt: Date?
    /// File name of the background image/GIF inside Jot's images folder.
    var bgImage: String?
    /// How much of the background colour is laid over the image (keeps text readable).
    var bgDim: CGFloat?
    /// Name of the group ("Work", "Personal"…) or nil.
    var group: String?
    /// Folded down to just its title strip.
    var collapsed: Bool?
    var expandedHeight: CGFloat?
    var remindAt: Date?
    /// Window opacity 0.25…1 (nil = fully opaque).
    var opacity: CGFloat?
    /// Clicks pass through to whatever is behind the note.
    var clickThrough: Bool?
    /// The display this note lives on, and its position relative to that display.
    var screenID: String?
    var screenOffset: CGPoint?
    /// Show on every desktop (Space).
    var allSpaces: Bool?

    var title: String {
        let strip = CharacterSet.whitespaces.union(Check.boxes).union(CharacterSet(charactersIn: "•\u{FFFC}"))
        var first = ""
        text.enumerateLines { line, stop in   // stops at the first real line (fast on huge notes)
            let t = line.trimmingCharacters(in: strip)
            if !t.isEmpty { first = t; stop = true }
        }
        if first.isEmpty { return text.contains("\u{FFFC}") ? "Image" : "Empty note" }
        return first.count > 40 ? String(first.prefix(40)) + "…" : first
    }

    /// Text without image placeholders, for previews, search and Spotlight.
    var plain: String { text.replacingOccurrences(of: "\u{FFFC}", with: "") }
}

// MARK: - Formatting

/// One run of text with the same formatting. Optional fields keep the JSON small.
struct Span: Codable, Equatable {
    var t: String
    var b: Bool?        // bold
    var i: Bool?        // italic
    var s: Bool?        // strikethrough
    var c: Bool?        // code
    var z: CGFloat?     // size scale relative to the note's size
    var img: String?    // inline image file name (text is the attachment character)

    func sameStyle(_ o: Span) -> Bool { img == nil && o.img == nil && b == o.b && i == o.i && s == o.s && c == o.c && z == o.z }
}

/// Our own attributes. They describe *what* the text is; `NoteController.render` turns them into
/// actual fonts and colours, so changing a note's font or colour keeps all bold/italic/sizes intact.
extension NSAttributedString.Key {
    static let jBold = Self("jot.bold")
    static let jItalic = Self("jot.italic")
    static let jStrike = Self("jot.strike")
    static let jCode = Self("jot.code")
    static let jScale = Self("jot.scale")
    static let jImage = Self("jot.image")
}

enum Check {
    static let open: Character = "☐", done: Character = "☑"
    static let openU: unichar = 0x2610, doneU: unichar = 0x2611, bulletU: unichar = 0x2022, attachU: unichar = 0xFFFC
    static let boxes = CharacterSet(charactersIn: "☐☑")
    static func isBox(_ c: unichar) -> Bool { c == openU || c == doneU }
}

enum RichText {
    static let scales: [CGFloat] = [0.75, 0.875, 1, 1.25, 1.5, 2, 2.5, 3]

    static func spans(from s: NSAttributedString) -> [Span] {
        var out: [Span] = []
        let ns = s.string as NSString
        s.enumerateAttributes(in: NSRange(location: 0, length: s.length), options: []) { a, r, _ in
            if let img = a[.jImage] as? String {
                let t = ns.substring(with: r)
                if t.utf16.allSatisfy({ $0 == Check.attachU }) { out.append(Span(t: t, img: img)); return }
            }
            func flag(_ k: NSAttributedString.Key) -> Bool? { (a[k] as? Bool) == true ? true : nil }
            let z = (a[.jScale] as? CGFloat).flatMap { $0 == 1 ? nil : $0 }
            let sp = Span(t: ns.substring(with: r), b: flag(.jBold), i: flag(.jItalic),
                          s: flag(.jStrike), c: flag(.jCode), z: z)
            if let last = out.last, last.sameStyle(sp) { out[out.count - 1].t += sp.t } else { out.append(sp) }
        }
        return out
    }

    static func attributed(_ note: Note) -> NSAttributedString {
        guard let spans = note.spans else { return NSAttributedString(string: note.text) }
        let out = NSMutableAttributedString()
        for sp in spans {
            var a: [NSAttributedString.Key: Any] = [:]
            if sp.b == true { a[.jBold] = true }
            if sp.i == true { a[.jItalic] = true }
            if sp.s == true { a[.jStrike] = true }
            if sp.c == true { a[.jCode] = true }
            if let z = sp.z { a[.jScale] = z }
            if let img = sp.img { a = [.jImage: img] }
            out.append(NSAttributedString(string: sp.t, attributes: a))
        }
        return out
    }
}

// MARK: - Palettes

enum Palette {
    static let backgrounds: [(String, String)] = [
        ("Lemon", "#FFF4A3"), ("Peach", "#FFD9BA"), ("Rose", "#FFD0E0"),
        ("Lavender", "#E4D9FF"), ("Sky", "#CFE5FF"), ("Mint", "#CFF3DD"),
        ("Sand", "#EFE6D8"), ("Paper", "#FAFAF7"), ("Graphite", "#2C2C2F"),
        ("Midnight", "#1B2235"), ("Black", "#121212"),
    ]
    static let texts: [(String, String)] = [
        ("Ink", "#1F1F1F"), ("Slate", "#5E6470"), ("White", "#F4F4F4"),
        ("Red", "#D23B2E"), ("Orange", "#DD7A00"), ("Green", "#1E8E4A"),
        ("Blue", "#1F63D6"), ("Purple", "#7A3EE6"), ("Pink", "#D6336C"),
    ]
    static let fonts = [
        "System", "System Rounded", "System Serif", "System Mono",
        "Helvetica Neue", "Avenir Next", "Futura", "Gill Sans", "Optima",
        "Georgia", "Baskerville", "Palatino", "Hoefler Text",
        "Menlo", "Courier New", "American Typewriter",
        "Marker Felt", "Noteworthy", "Chalkboard SE", "Bradley Hand",
        "Snell Roundhand", "Comic Sans MS",
    ]
    static let sizes = [11, 12, 13, 14, 15, 17, 20, 24, 30, 36, 48]

    /// Dark Mode versions of the light preset backgrounds (same hue, low brightness).
    static let darkVariants: [String: String] = [
        "#FFF4A3": "#4A4424", "#FFD9BA": "#4E3B2C", "#FFD0E0": "#4D2F3B", "#E4D9FF": "#3A3452",
        "#CFE5FF": "#28394F", "#CFF3DD": "#28433A", "#EFE6D8": "#423C33", "#FAFAF7": "#2D2D30",
    ]

    /// The colours a note actually shows. In Dark Mode, preset backgrounds switch to their dark
    /// version and dark text turns light; custom colours are left exactly as picked.
    static func shown(bg: String, fg: String, dark: Bool) -> (bg: String, fg: String) {
        guard dark, let d = darkVariants[bg.uppercased()] else { return (bg, fg) }
        let text = NSColor(hex: fg)
        let shownFG = text.isDark ? (text.blended(withFraction: 0.82, of: .white) ?? .white).hex : fg
        return (d, shownFG)
    }

    static func font(_ name: String, _ size: CGFloat) -> NSFont {
        switch name {
        case "System": return .systemFont(ofSize: size)
        case "System Rounded": return designed(.rounded, size)
        case "System Serif": return designed(.serif, size)
        case "System Mono": return .monospacedSystemFont(ofSize: size, weight: .regular)
        default:
            return NSFontManager.shared.font(withFamily: name, traits: [], weight: 5, size: size)
                ?? .systemFont(ofSize: size)
        }
    }

    private static func designed(_ d: NSFontDescriptor.SystemDesign, _ size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: size)
        if let desc = base.fontDescriptor.withDesign(d), let f = NSFont(descriptor: desc, size: size) { return f }
        return base
    }

    private static let installed = Set(NSFontManager.shared.availableFontFamilies)
    static func isAvailable(_ name: String) -> Bool { name.hasPrefix("System") || installed.contains(name) }
}

// MARK: - Color helpers

extension NSColor {
    convenience init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        let v = UInt32(s, radix: 16) ?? 0xFFF4A3
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255,
                  green: CGFloat((v >> 8) & 0xFF) / 255,
                  blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    var hex: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X",
                      Int(round(c.redComponent * 255)),
                      Int(round(c.greenComponent * 255)),
                      Int(round(c.blueComponent * 255)))
    }

    var isDark: Bool {
        let c = usingColorSpace(.sRGB) ?? self
        return 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent < 0.5
    }

    func swatch(_ d: CGFloat = 12) -> NSImage {
        NSImage(size: NSSize(width: d, height: d), flipped: false) { r in
            let p = NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5))
            self.setFill(); p.fill()
            NSColor.black.withAlphaComponent(0.2).setStroke(); p.lineWidth = 1; p.stroke()
            return true
        }
    }
}


extension NSScreen {
    /// Stable ID of a display (survives unplugging and reconnecting).
    var uuid: String? {
        guard let n = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let u = CGDisplayCreateUUIDFromDisplayID(n)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, u) as String
    }
}
