import AppKit

/// Backups, dark-mode colours, displays, shortcuts, command palette, settings, onboarding, lazy windows.
func moreFeatureTests() {
    let st = Store.shared
    let fm = FileManager.default

    section("Lazy windows")
    let lazy = st.newNote(text: "keep **this** bold")
    lazy.hide()
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    check(!lazy.hasUI, "a tucked-away note releases its window")
    check(lazy.note.spans?.contains { $0.t == "this" && $0.b == true } == true, "its text and formatting are kept")
    lazy.show(focus: false)
    check(lazy.hasUI && lazy.isVisible && (attr(lazy, .jBold, at: "this") as? Bool) == true, "showing it rebuilds it exactly")

    section("Backups")
    try? fm.removeItem(at: st.backupsDir)
    st.saveNow()
    check(st.backups().count == 1, "first save of the day makes a backup")
    let day = { (d: Int) in Date().addingTimeInterval(Double(d) * 86_400) }
    st.backupIfDue(now: day(1))
    check(st.backups().count == 1, "no new backup when nothing changed")
    st.saveNow()
    check(st.backups().count == 1, "only one backup per day")
    lazy.setText("changed text")
    st.saveNow()
    st.backupIfDue(now: day(1))
    check(st.backups().count == 2, "next day + a change = a new backup")
    for d in 2...40 { lazy.setText("day \(d)"); st.saveNow(); st.backupIfDue(now: day(d)) }
    check(st.backups().count == Store.backupsKept, "keeps only the newest \(Store.backupsKept) (\(st.backups().count))")
    try? fm.removeItem(at: st.backupsDir)      // (the loop above made future-dated backups)
    // images are hard links (no extra disk space)
    let img = NSImage(size: NSSize(width: 40, height: 40), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }
    let png = NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    let name = st.saveImageData(png, ext: "png")!
    lazy.insertImages([name])
    st.saveNow()
    let b = st.makeBackup(named: "test")
    let links = (try? fm.attributesOfItem(atPath: b.appendingPathComponent("images/\(name)").path)[.referenceCount] as? Int) ?? 0
    check(links >= 2, "backup images are hard links (\(links) links)")
    // restore
    let old = b
    let oldText = (try? JSONDecoder().decode([Note].self, from: Data(contentsOf: old.appendingPathComponent("notes.json"))))?.map(\.text) ?? []
    check(st.restoreBackup(old), "restore a backup")
    check(st.controllers.map(\.note.text).sorted() == oldText.sorted(), "notes now match that backup")
    check(st.backups().contains { $0.lastPathComponent.hasSuffix("before restore") }, "current notes were backed up before restoring")

    section("Dark Mode colours")
    let lemon = Palette.shown(bg: "#FFF4A3", fg: "#1F1F1F", dark: true)
    check(lemon.bg == "#4A4424" && NSColor(hex: lemon.fg).isDark == false, "preset colour gets a dark version with light text")
    check(Palette.shown(bg: "#FFF4A3", fg: "#1F1F1F", dark: false) == ("#FFF4A3", "#1F1F1F"), "light mode unchanged")
    check(Palette.shown(bg: "#12AB34", fg: "#000000", dark: true) == ("#12AB34", "#000000"), "custom colours stay as picked")
    let dn = st.newNote(text: "dark test")
    NSApp.appearance = NSAppearance(named: .darkAqua)
    st.appearanceChanged()
    check(dn.window.backgroundColor.hex == "#4A4424", "note switches when the Mac goes dark (\(dn.window.backgroundColor.hex))")
    st.settings.adaptiveColors = false
    st.appearanceChanged()
    check(dn.window.backgroundColor.hex == "#FFF4A3", "setting off keeps the original colour")
    st.settings.adaptiveColors = true
    NSApp.appearance = NSAppearance(named: .aqua)
    st.appearanceChanged()
    check(dn.snapshot().bg == "#FFF4A3", "the saved colour never changes")

    section("Displays")
    let main = NSScreen.screens[0]
    dn.window.setFrameOrigin(NSPoint(x: main.frame.minX + 200, y: main.frame.minY + 150))
    check(dn.note.screenID == main.uuid && dn.note.screenOffset == CGPoint(x: 200, y: 150), "remembers its display and spot")
    var away = dn.note
    away.frame.origin = CGPoint(x: -5000, y: -5000)
    check(st.resolvedFrame(for: away).origin == CGPoint(x: main.frame.minX + 200, y: main.frame.minY + 150), "returns to its display and spot")
    away.screenID = "UNPLUGGED-DISPLAY"
    check(main.visibleFrame.contains(st.resolvedFrame(for: away)), "if its display is gone, it stays visible on another")
    dn.window.orderOut(nil)
    dn.toggleAllSpaces(nil)
    check(dn.window.collectionBehavior.contains(.canJoinAllSpaces), "Show on All Desktops")

    section("Shortcuts")
    let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option], timestamp: 0, windowNumber: 0,
                              context: nil, characters: "j", charactersIgnoringModifiers: "j", isARepeat: false, keyCode: 38)!
    let hk = HotKeys.hotKey(from: ev)
    check(hk.display == "⌃⌥J" && hk.keyCode == 38 && hk.modifiers == 0x1800, "records a shortcut (\(hk.display))")
    check(HotKeys.register(99, hk, {}), "registers a global shortcut")
    HotKeys.unregister(99)
    let oldSettings = try! JSONDecoder().decode(Settings.self, from: Data(#"{"groups":["A"],"snap":false}"#.utf8))
    check(oldSettings.groups == ["A"] && !oldSettings.snap && oldSettings.captureKey == .defaultCapture && oldSettings.adaptiveColors,
          "older settings files still load, new options get defaults")

    section("Command palette")
    let wk = st.newNote(text: "Weekend plans\nfarmers market")
    wk.setGroup("Personal")
    check(CommandPalette.score("wkd", "Weekend plans") != nil && CommandPalette.score("xyz", "Weekend plans") == nil, "fuzzy matching")
    let p = CommandPalette.shared
    p.show()
    check(p.isVisible && p.panel.styleMask.contains(.nonactivatingPanel), "opens without taking focus from your app")
    check(p.results.count > 3, "shows recent notes and actions before you type")
    p.search("wknd")
    check(p.results.first?.title == "Weekend plans", "finds a note by fuzzy title (\(p.results.first?.title ?? "none"))")
    p.search("farmers")
    check(p.results.first?.title == "Weekend plans", "finds a note by its text")
    p.search("tidy")
    check(p.results.first?.title == "Tidy Up", "finds actions")
    wk.hide()
    p.search("weekend")
    p.runSelected()
    check(wk.isVisible && !p.isVisible, "⏎ opens the note and closes the palette")

    section("Settings & onboarding")
    SettingsWindow.shared.show()
    let sw = NSApp.windows.first { $0.title == "Jot Settings" }
    check((sw?.contentViewController as? NSTabViewController)?.tabViewItems.map(\.label) == ["General", "Shortcuts", "Backups", "About"],
          "Settings window with General, Shortcuts, Backups, About")
    sw?.close()
    st.settings.onboardingDone = false
    Onboarding.shared.show()
    check(Onboarding.shared.isVisible, "welcome tour opens")
    NSApp.windows.first { $0.isVisible && $0.contentView is NSVisualEffectView && $0.title.isEmpty && $0.styleMask.contains(.closable) && !($0 is NSPanel) && $0.frame.width == 520 }?.close()
    check(st.settings.onboardingDone, "closing it marks the tour as seen")
}
