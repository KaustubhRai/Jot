import AppKit
import CoreSpotlight
import UniformTypeIdentifiers
import UserNotifications

/// App-wide preferences, saved to settings.json next to the notes.
struct Settings: Codable {
    var groups: [String] = ["Personal", "Work"]
    var hidden: [String] = []          // groups whose notes are hidden
    var snap = true
    var spotlight = true
    var clickThroughTipShown = false
    var adaptiveColors = true          // preset note colours switch to dark versions in Dark Mode
    var onboardingDone = false
    var newNoteColor = "#FFF4A3"
    var captureKey = HotKey.defaultCapture
    var paletteKey = HotKey.defaultPalette

    init() {}

    // Tolerant decoding: settings from older versions (missing keys) still load.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        groups = try c.decodeIfPresent([String].self, forKey: .groups) ?? groups
        hidden = try c.decodeIfPresent([String].self, forKey: .hidden) ?? hidden
        snap = try c.decodeIfPresent(Bool.self, forKey: .snap) ?? snap
        spotlight = try c.decodeIfPresent(Bool.self, forKey: .spotlight) ?? spotlight
        clickThroughTipShown = try c.decodeIfPresent(Bool.self, forKey: .clickThroughTipShown) ?? clickThroughTipShown
        adaptiveColors = try c.decodeIfPresent(Bool.self, forKey: .adaptiveColors) ?? adaptiveColors
        onboardingDone = try c.decodeIfPresent(Bool.self, forKey: .onboardingDone) ?? onboardingDone
        newNoteColor = try c.decodeIfPresent(String.self, forKey: .newNoteColor) ?? newNoteColor
        captureKey = try c.decodeIfPresent(HotKey.self, forKey: .captureKey) ?? captureKey
        paletteKey = try c.decodeIfPresent(HotKey.self, forKey: .paletteKey) ?? paletteKey
    }
}

/// A global keyboard shortcut (Carbon key code + modifiers). keyCode 0 with no modifiers = off.
struct HotKey: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32     // Carbon: cmdKey, optionKey, controlKey, shiftKey
    var display: String

    static let defaultCapture = HotKey(keyCode: 45, modifiers: 0x1000 | 0x0800, display: "⌃⌥N")   // kVK_ANSI_N, control|option
    static let defaultPalette = HotKey(keyCode: 40, modifiers: 0x1000 | 0x0800, display: "⌃⌥K")   // kVK_ANSI_K
    static let off = HotKey(keyCode: 0, modifiers: 0, display: "")
    var isOff: Bool { modifiers == 0 && keyCode == 0 }
}

/// True when running as a real Jot.app (not a bare test binary).
var isBundledApp: Bool { Bundle.main.bundleURL.pathExtension == "app" }

/// Spotlight: notes are added to macOS's on-device search index so ⌘Space finds them.
enum Spotlight {
    private static var indexed: [UUID: Int] = [:]
    private static var cleared = false

    static func sync(_ notes: [Note], enabled: Bool) {
        guard isBundledApp else { return }
        let index = CSSearchableIndex.default()
        guard enabled else {
            if !cleared { index.deleteAllSearchableItems(); indexed = [:]; cleared = true }
            return
        }
        cleared = false
        var items: [CSSearchableItem] = []
        var live = Set<UUID>()
        for n in notes {
            live.insert(n.id)
            var h = Hasher(); h.combine(n.text); h.combine(n.group)
            let v = h.finalize()
            if indexed[n.id] == v { continue }
            indexed[n.id] = v
            let a = CSSearchableItemAttributeSet(contentType: .text)
            a.title = n.title
            a.contentDescription = String(n.plain.prefix(300))
            a.textContent = n.plain
            a.contentCreationDate = n.created
            a.contentModificationDate = n.modified ?? n.created
            if let g = n.group { a.keywords = [g] }
            items.append(CSSearchableItem(uniqueIdentifier: n.id.uuidString, domainIdentifier: "notes", attributeSet: a))
        }
        let gone = indexed.keys.filter { !live.contains($0) }
        gone.forEach { indexed[$0] = nil }
        if !items.isEmpty { index.indexSearchableItems(items) }
        if !gone.isEmpty { index.deleteSearchableItems(withIdentifiers: gone.map(\.uuidString)) }
    }
}

/// Local notifications for reminders (shown by macOS; nothing is sent anywhere).
enum Notify {
    static func requestPermission() {
        guard isBundledApp else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func reminder(_ n: Note) {
        guard isBundledApp else { return }
        let c = UNMutableNotificationContent()
        c.title = n.title
        c.subtitle = "Jot reminder"
        c.body = n.plain.split(whereSeparator: \.isNewline).dropFirst().prefix(3).joined(separator: "\n")
        c.userInfo = ["id": n.id.uuidString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: n.id.uuidString, content: c, trigger: nil))
    }
}

enum Ask {
    /// A small text prompt. Returns nil on Cancel or empty input.
    static func text(_ title: String, info: String = "", placeholder: String = "", initial: String = "", ok: String = "OK") -> String? {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = info
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        f.placeholderString = placeholder
        f.stringValue = initial
        a.accessoryView = f
        a.addButton(withTitle: ok)
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return nil }
        let v = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return v.isEmpty ? nil : v
    }

    /// "5pm", "tomorrow 9am", "friday noon", "in 20 minutes" → a future date (parsed on-device).
    static func parseDate(_ s: String, now: Date = Date()) -> Date? {
        let lower = s.lowercased()
        // "in 20 min", "in 2 hours", "20m", "1h"
        if let m = try? NSRegularExpression(pattern: #"^(?:in\s+)?(\d+(?:\.\d+)?)\s*(m|min|mins|minute|minutes|h|hr|hrs|hour|hours|d|day|days)$"#)
            .firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
           let nr = Range(m.range(at: 1), in: lower), let ur = Range(m.range(at: 2), in: lower), let v = Double(lower[nr]) {
            let unit = lower[ur].first!
            let secs = unit == "m" ? 60.0 : unit == "h" ? 3600 : 86_400
            return now.addingTimeInterval(v * secs)
        }
        guard let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.date.rawValue),
              let m = det.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), var d = m.date else { return nil }
        if d <= now {   // "5pm" when it's already 6pm → tomorrow
            guard let next = Calendar.current.date(byAdding: .day, value: 1, to: d), next > now else { return nil }
            d = next
        }
        return d
    }

    static func format(_ d: Date) -> String {
        let f = DateFormatter()
        f.doesRelativeDateFormatting = true
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: d)
    }
}
