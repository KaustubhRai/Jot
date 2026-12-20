import AppKit
import UniformTypeIdentifiers

/// Owns every note, the Trash, settings, and Jot's folder on disk.
/// Everything lives in ~/Library/Application Support/Jot — nothing leaves the Mac.
final class Store {
    static let shared = Store()
    static let trashDays = 30
    static let changed = Notification.Name("JotStoreChanged")

    var controllers: [NoteController] = []
    /// Notes in the Trash (no windows). Emptied automatically after `trashDays`.
    var trash: [Note] = []
    var settings = Settings()

    private var pending: DispatchWorkItem?
    /// One timer, set for the exact moment the next reminder is due (nothing polls).
    private var reminderTimer: Timer?

    private let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Jot", isDirectory: true)
        try? FileManager.default.createDirectory(at: d.appendingPathComponent("images"), withIntermediateDirectories: true)
        return d
    }()
    private var url: URL { dir.appendingPathComponent("notes.json") }
    private var settingsURL: URL { dir.appendingPathComponent("settings.json") }
    var imagesDir: URL { dir.appendingPathComponent("images", isDirectory: true) }
    var backupsDir: URL { dir.appendingPathComponent("Backups", isDirectory: true) }
    static let backupsKept = 30

    // MARK: Load / save

    func load() {
        settings = (try? Data(contentsOf: settingsURL)).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
        startTimers()

        guard FileManager.default.fileExists(atPath: url.path) else { return welcome() }
        guard let data = try? Data(contentsOf: url), let notes = try? JSONDecoder().decode([Note].self, from: data) else {
            // Never overwrite notes we couldn't read: keep a copy before anything is saved again.
            let backup = dir.appendingPathComponent("notes-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: url, to: backup)
            return
        }
        let cutoff = Date().addingTimeInterval(-Double(Self.trashDays) * 86_400)
        for n in notes {
            if let d = n.deletedAt {
                if d >= cutoff { trash.append(n) }
                continue
            }
            let c = NoteController(note: n)
            controllers.append(c)
            if n.isOpen, !isHidden(n.group) { c.reveal() }
        }
        cleanUpImages()
        checkReminders()
        saveNow()
    }

    func scheduleSave() {
        pending?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    func saveNow() {
        pending?.cancel()
        let live = controllers.map { $0.snapshot() }
        let enc = JSONEncoder(); enc.outputFormatting = .prettyPrinted
        if let data = try? enc.encode(live + trash) { try? data.write(to: url, options: .atomic) }
        backupIfDue()
        Spotlight.sync(live, enabled: settings.spotlight)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    func saveSettings() {
        if let data = try? JSONEncoder().encode(settings) { try? data.write(to: settingsURL, options: .atomic) }
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    /// Delete image files no note (or trashed note) uses any more.
    private func cleanUpImages() {
        var used = Set<String>()
        for n in controllers.map({ $0.snapshot() }) + trash {
            if let b = n.bgImage { used.insert(b) }
            n.spans?.forEach { if let i = $0.img { used.insert(i) } }
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: imagesDir.path)) ?? []
        for f in files where !used.contains(f) { try? FileManager.default.removeItem(at: imagesDir.appendingPathComponent(f)) }
    }

    // MARK: Notes

    var keyController: NoteController? { controllers.first { $0.hasUI && $0.window.isKeyWindow } }

    @discardableResult
    func newNote(text: String = "", topLeft: NSPoint? = nil, focus: Bool = true) -> NoteController {
        let size = CGSize(width: 300, height: 250)
        var note: Note
        if let p = topLeft {
            note = Note(frame: CGRect(x: p.x, y: p.y - size.height, width: size.width, height: size.height))
        } else if let src = keyController {
            let f = src.window.frame
            note = Note(frame: CGRect(x: f.minX + 28, y: f.maxY - 28 - size.height, width: size.width, height: size.height))
            note.bg = src.note.bg; note.fg = src.note.fg; note.font = src.note.font; note.size = src.note.size
            note.group = src.note.group
        } else {
            let m = NSEvent.mouseLocation
            note = Note(frame: CGRect(x: m.x - size.width / 2, y: m.y - size.height - 12, width: size.width, height: size.height))
            note.bg = settings.newNoteColor
            if NSColor(hex: note.bg).isDark { note.fg = "#F4F4F4" }
        }
        note.frame = clamp(note.frame)
        let c = NoteController(note: note)
        controllers.append(c)
        if !text.isEmpty { c.setText(text) }
        c.show(focus: focus)
        scheduleSave()
        return c
    }

    func controller(id: String) -> NoteController? { controllers.first { $0.note.id.uuidString == id } }

    // MARK: Trash

    func moveToTrash(_ c: NoteController) {
        var n = c.snapshot()
        n.deletedAt = Date()
        n.isOpen = false
        n.remindAt = nil
        c.teardown()
        controllers.removeAll { $0 === c }
        trash.append(n)
        scheduleReminders()
        saveNow()
    }

    /// Remove a note with nothing in it (no Trash needed).
    func discard(_ c: NoteController) {
        removeImage(c.note.bgImage)
        c.teardown()
        controllers.removeAll { $0 === c }
        saveNow()
    }

    func restore(_ id: UUID) {
        guard let i = trash.firstIndex(where: { $0.id == id }) else { return }
        var n = trash.remove(at: i)
        n.deletedAt = nil
        n.frame = clamp(n.frame)
        let c = NoteController(note: n)
        controllers.append(c)
        c.show(focus: true)
        saveNow()
    }

    func deleteForever(_ ids: Set<UUID>) {
        for n in trash where ids.contains(n.id) {
            removeImage(n.bgImage)
            n.spans?.forEach { removeImage($0.img) }
        }
        trash.removeAll { ids.contains($0.id) }
        saveNow()
    }

    // MARK: Groups

    func isHidden(_ group: String?) -> Bool { group.map { settings.hidden.contains($0) } ?? false }

    func setGroup(_ g: String, visible: Bool) {
        settings.hidden.removeAll { $0 == g }
        if !visible { settings.hidden.append(g) }
        saveSettings()
        for c in controllers where c.note.group == g {
            if !visible { if c.hasUI { c.window.orderOut(nil); c.releaseUISoon() } } else if c.note.isOpen { c.reveal() }
        }
    }

    @discardableResult
    func addGroup(_ name: String) -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return nil }
        if !settings.groups.contains(n) { settings.groups.append(n); saveSettings() }
        return n
    }

    /// Delete a group. Its notes are kept, just no longer grouped.
    func removeGroup(_ g: String) {
        settings.groups.removeAll { $0 == g }
        if isHidden(g) { setGroup(g, visible: true) }
        for c in controllers where c.note.group == g { c.note.group = nil }
        for i in trash.indices where trash[i].group == g { trash[i].group = nil }
        saveSettings()
        saveNow()
    }

    /// Show everything: every group and every tucked-away note.
    func showAll() {
        settings.hidden = []
        saveSettings()
        controllers.forEach { $0.show(focus: false) }
    }

    // MARK: Snap & tidy

    /// Where a note being dragged to `o` should land: snapped to screen edges and nearby notes.
    func snapped(_ o: NSPoint, size: NSSize, for w: NSWindow) -> NSPoint {
        guard settings.snap else { return o }
        let t: CGFloat = 10, gap: CGFloat = 10
        let r = NSRect(origin: o, size: size)
        let center = NSPoint(x: r.midX, y: r.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? w.screen else { return o }
        let vf = screen.visibleFrame
        var xs: [CGFloat] = [vf.minX + gap, vf.maxX - size.width - gap]
        var ys: [CGFloat] = [vf.minY + gap, vf.maxY - size.height - gap]
        for c in controllers where c.isVisible && c.window !== w {
            let f = c.window.frame
            let near = f.insetBy(dx: -60, dy: -60)
            if near.minY < r.maxY && near.maxY > r.minY {
                xs += [f.minX, f.maxX - size.width, f.maxX + gap, f.minX - gap - size.width]
            }
            if near.minX < r.maxX && near.maxX > r.minX {
                ys += [f.minY, f.maxY - size.height, f.maxY + gap, f.minY - gap - size.height]
            }
        }
        func best(_ v: CGFloat, _ cs: [CGFloat]) -> CGFloat {
            guard let b = cs.min(by: { abs($0 - v) < abs($1 - v) }), abs(b - v) <= t else { return v }
            return b
        }
        return NSPoint(x: best(o.x, xs), y: best(o.y, ys))
    }

    /// The frames Tidy Up would move each visible note to: rows from the top-left of its screen.
    func tidyPlan() -> [(NoteController, NSRect)] {
        let gap: CGFloat = 12
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return [] }
        var byScreen: [Int: [NoteController]] = [:]
        for c in controllers where c.isVisible {
            let f = c.window.frame
            let i = screens.firstIndex { $0.frame.contains(NSPoint(x: f.midX, y: f.midY)) } ?? 0
            byScreen[i, default: []].append(c)
        }
        var plan: [(NoteController, NSRect)] = []
        for (i, cs) in byScreen {
            let vf = screens[i].visibleFrame
            let sorted = cs.sorted { a, b in
                let fa = a.window.frame, fb = b.window.frame
                if abs(fa.maxY - fb.maxY) > 40 { return fa.maxY > fb.maxY }
                return fa.minX < fb.minX
            }
            var x = vf.minX + gap, top = vf.maxY - gap, rowH: CGFloat = 0
            for c in sorted {
                let s = c.window.frame.size
                if x + s.width > vf.maxX - gap, x > vf.minX + gap { x = vf.minX + gap; top -= rowH + gap; rowH = 0 }
                let y = max(top - s.height, vf.minY + gap)
                plan.append((c, NSRect(x: x, y: y, width: s.width, height: s.height)))
                x += s.width + gap
                rowH = max(rowH, s.height)
            }
        }
        return plan
    }

    func tidyUp() {
        let plan = tidyPlan()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.3
            ctx.allowsImplicitAnimation = true
            for (c, f) in plan { c.window.animator().setFrame(f, display: true) }
        } completionHandler: {
            for (c, _) in plan { c.note.frame = c.window.frame }
            self.saveNow()
        }
    }

    func clamp(_ r: CGRect, to s: NSScreen? = nil) -> CGRect {
        let center = CGPoint(x: r.midX, y: r.midY)
        let screen = s ?? NSScreen.screens.first { $0.frame.contains(center) }
            ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.main
        guard let vf = screen?.visibleFrame else { return r }
        var o = r.origin
        o.x = min(max(o.x, vf.minX + 8), vf.maxX - r.width - 8)
        o.y = min(max(o.y, vf.minY + 8), vf.maxY - r.height - 8)
        return CGRect(origin: o, size: r.size)
    }

    // MARK: Displays

    /// Where a note should appear: on its own display if that's connected, otherwise kept on screen.
    func resolvedFrame(for n: Note) -> CGRect {
        if let id = n.screenID, let off = n.screenOffset, let s = NSScreen.screens.first(where: { $0.uuid == id }) {
            let r = CGRect(x: s.frame.minX + off.x, y: s.frame.minY + off.y, width: n.frame.width, height: n.frame.height)
            return clamp(r, to: s)
        }
        let onScreen = NSScreen.screens.contains { $0.visibleFrame.intersects(n.frame.insetBy(dx: 40, dy: 20)) }
        return onScreen ? n.frame : clamp(n.frame)
    }

    /// A display was plugged in or out: send notes back to their own display, or keep them visible.
    func displaysChanged() {
        for c in controllers where c.isVisible { c.relocate(to: resolvedFrame(for: c.note)) }
    }

    /// Dark/Light Mode changed: re-colour visible notes.
    func appearanceChanged() {
        for c in controllers where c.hasUI { c.applyStyle() }
    }

    // MARK: Backups

    /// Once a day, if anything changed: notes, settings and images (images are hard links, so they take
    /// no extra space). Keeps the newest 30. Costs nothing the rest of the day: one folder check per save.
    func backupIfDue(now: Date = Date()) {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        let dest = backupsDir.appendingPathComponent(f.string(from: now))
        guard !FileManager.default.fileExists(atPath: dest.path) else { return }
        if let last = backups().first,
           (try? Data(contentsOf: last.appendingPathComponent("notes.json"))) == (try? Data(contentsOf: url)) { return }
        makeBackup(at: dest)
    }

    @discardableResult
    func makeBackup(named name: String? = nil) -> URL {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"; f.locale = Locale(identifier: "en_US_POSIX")
        let dest = backupsDir.appendingPathComponent(f.string(from: Date()) + (name.map { " " + $0 } ?? ""))
        makeBackup(at: dest)
        return dest
    }

    private func makeBackup(at dest: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return }
        try? fm.createDirectory(at: dest.appendingPathComponent("images"), withIntermediateDirectories: true)
        try? fm.copyItem(at: url, to: dest.appendingPathComponent("notes.json"))
        if fm.fileExists(atPath: settingsURL.path) { try? fm.copyItem(at: settingsURL, to: dest.appendingPathComponent("settings.json")) }
        for img in (try? fm.contentsOfDirectory(atPath: imagesDir.path)) ?? [] {
            let from = imagesDir.appendingPathComponent(img), to = dest.appendingPathComponent("images").appendingPathComponent(img)
            if (try? fm.linkItem(at: from, to: to)) == nil { try? fm.copyItem(at: from, to: to) }
        }
        for old in backups().dropFirst(Self.backupsKept) { try? fm.removeItem(at: old) }
    }

    /// Newest first.
    func backups() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: backupsDir, includingPropertiesForKeys: nil)) ?? []
        return items.filter { $0.hasDirectoryPath || FileManager.default.fileExists(atPath: $0.appendingPathComponent("notes.json").path) }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// Replace all notes with a backup. What you have now is backed up first, so this can be undone.
    @discardableResult
    func restoreBackup(_ b: URL) -> Bool {
        guard let data = try? Data(contentsOf: b.appendingPathComponent("notes.json")),
              let notes = try? JSONDecoder().decode([Note].self, from: data) else { return false }
        saveNow()
        makeBackup(named: "before restore")
        let fm = FileManager.default
        for img in (try? fm.contentsOfDirectory(atPath: b.appendingPathComponent("images").path)) ?? []
        where !fm.fileExists(atPath: imagesDir.appendingPathComponent(img).path) {
            try? fm.copyItem(at: b.appendingPathComponent("images").appendingPathComponent(img), to: imagesDir.appendingPathComponent(img))
        }
        controllers.forEach { $0.teardown() }
        controllers = []
        trash = []
        for n in notes {
            if n.deletedAt != nil { trash.append(n); continue }
            let c = NoteController(note: n)
            controllers.append(c)
            if n.isOpen, !isHidden(n.group) { c.reveal() }
        }
        scheduleReminders()
        saveNow()
        return true
    }

    // MARK: Reminders (local; one precise timer, no polling)

    private func startTimers() {
        let nc = NSWorkspace.shared.notificationCenter
        // After sleep or a clock change the timer may be late or wrong: check and re-arm.
        nc.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.checkReminders() }
        NotificationCenter.default.addObserver(forName: .NSSystemClockDidChange, object: nil, queue: .main) { [weak self] _ in self?.checkReminders() }
    }

    /// Fire anything due, then arm a single timer for the next reminder (or none).
    func checkReminders(now: Date = Date()) {
        for c in controllers where (c.note.remindAt.map { $0 <= now } ?? false) { c.fireReminder() }
        scheduleReminders()
    }

    var nextReminder: Date? { controllers.compactMap(\.note.remindAt).min() }

    func scheduleReminders() {
        reminderTimer?.invalidate()
        reminderTimer = nil
        guard let next = nextReminder else { return }
        let t = Timer(fire: max(next, Date()), interval: 0, repeats: false) { [weak self] _ in self?.checkReminders() }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        reminderTimer = t
    }

    var isReminderTimerArmed: Bool { reminderTimer?.isValid == true }

    // MARK: Images

    /// Copy an image/GIF into Jot's own folder, so moving or deleting the original doesn't break the note.
    func importImage(_ src: URL) -> String? {
        let name = UUID().uuidString + "." + (src.pathExtension.isEmpty ? "png" : src.pathExtension.lowercased())
        do { try FileManager.default.copyItem(at: src, to: imagesDir.appendingPathComponent(name)); return name }
        catch { return nil }
    }

    func saveImageData(_ data: Data, ext: String) -> String? {
        let name = UUID().uuidString + "." + ext
        do { try data.write(to: imagesDir.appendingPathComponent(name)); return name } catch { return nil }
    }

    static let gifType = NSPasteboard.PasteboardType("com.compuserve.gif")

    /// Images from a paste or drop: image files, or image data (screenshots, "Copy Image" in a browser).
    /// Returns nil when the pasteboard holds text (or non-image files), so it's pasted as text instead.
    func importImages(from pb: NSPasteboard) -> [String]? {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            let imgs = urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
            return imgs.isEmpty ? nil : imgs.compactMap { importImage($0) }
        }
        let types = pb.types ?? []
        // Word, Pages etc. put a picture of copied *text* on the pasteboard next to RTF: that's text.
        if types.contains(.rtf) || types.contains(.rtfd) { return nil }
        if let d = pb.data(forType: Self.gifType) { return saveImageData(d, ext: "gif").map { [$0] } }
        if let d = pb.data(forType: .png) { return saveImageData(d, ext: "png").map { [$0] } }
        if let d = pb.data(forType: .tiff), let rep = NSBitmapImageRep(data: d),
           let png = rep.representation(using: .png, properties: [:]) {
            return saveImageData(png, ext: "png").map { [$0] }
        }
        return nil
    }

    func imageURL(_ name: String) -> URL { imagesDir.appendingPathComponent(name) }

    func removeImage(_ name: String?) {
        guard let name, !name.isEmpty, !name.contains("/") else { return }
        try? FileManager.default.removeItem(at: imageURL(name))
    }

    private func welcome() {
        newNote(text: """
        # Welcome to Jot ✦
        [] Click a box to tick it off
        [x] Ticked items stay, just crossed out
        - Type **stars** for bold, *one* for italic, `backticks` for code
        - Paste or drop pictures right into the text
        ⌃⌥N  quick capture from anywhere
        ⌘M  fold a note to its title (or double-click the top)
        Hover the top edge for everything else.
        """)
    }
}
