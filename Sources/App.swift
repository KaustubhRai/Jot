import AppKit
import Carbon.HIToolbox
import CoreSpotlight
import ServiceManagement
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    private var statusItem: NSStatusItem!
    private var hotKey: EventHotKeyRef?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let img = NSImage(systemSymbolName: "note.text", accessibilityDescription: "Jot")
        img?.isTemplate = true
        statusItem.button?.image = img
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        registerHotKey()
        if isBundledApp { UNUserNotificationCenter.current().delegate = self }
        Store.shared.load()
    }

    func applicationWillTerminate(_ notification: Notification) { Store.shared.saveNow() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: Opening a note from Spotlight or a reminder notification

    func application(_ application: NSApplication, continue userActivity: NSUserActivity,
                     restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void) -> Bool {
        guard userActivity.activityType == CSSearchableItemActionType,
              let id = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return false }
        openNote(id: id)
        return true
    }

    private func openNote(id: String) {
        if let c = Store.shared.controller(id: id) { c.show(focus: true) }
        else if Store.shared.trash.contains(where: { $0.id.uuidString == id }) { Library.shared.show(trash: true) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        if let id = response.notification.request.content.userInfo["id"] as? String {
            DispatchQueue.main.async { self.openNote(id: id) }
        }
        done()
    }

    // MARK: Global hotkey ⌃⌥N → quick capture (Carbon: no accessibility permission needed)

    private func registerHotKey() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { QuickCapture.shared.toggle() }
            return noErr
        }, 1, &spec, nil, nil)
        let id = EventHotKeyID(signature: OSType(0x4A4F_5421), id: 1) // 'JOT!'
        RegisterEventHotKey(UInt32(kVK_ANSI_N), UInt32(controlKey | optionKey), id,
                            GetApplicationEventTarget(), 0, &hotKey)
    }

    // MARK: Status bar menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        let st = Store.shared
        menu.removeAllItems()

        let capture = item("Quick Capture…", #selector(quickCapture(_:)), symbol: "square.and.pencil")
        capture.keyEquivalent = "n"
        capture.keyEquivalentModifierMask = [.control, .option]
        menu.addItem(capture)
        menu.addItem(item("New Note", #selector(newNote(_:)), symbol: "plus"))
        menu.addItem(item("All Notes…", #selector(showLibrary(_:)), symbol: "rectangle.stack"))
        let n = st.trash.count
        menu.addItem(item(n == 0 ? "Trash" : "Trash (\(n))", #selector(showTrash(_:)), symbol: n == 0 ? "trash" : "trash.fill"))

        // Groups: click to show/hide; hold ⌥ to delete.
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Groups"))
        for g in st.settings.groups {
            let count = st.controllers.filter { $0.note.group == g }.count
            let it = item("\(g)  ·  \(count)", #selector(toggleGroup(_:)))
            it.representedObject = g
            it.state = st.isHidden(g) ? .off : .on
            it.toolTip = "Show or hide this group’s notes"
            menu.addItem(it)
            let del = item("Delete Group “\(g)” (keeps notes)", #selector(deleteGroup(_:)), symbol: "folder.badge.minus")
            del.representedObject = g
            del.keyEquivalentModifierMask = .option
            del.isAlternate = true
            menu.addItem(del)
        }
        menu.addItem(item("New Group…", #selector(newGroup(_:)), symbol: "folder.badge.plus"))

        // Most recently edited notes; the rest are in All Notes.
        let notes = st.controllers.sorted { ($0.note.modified ?? $0.note.created) > ($1.note.modified ?? $1.note.created) }
        if !notes.isEmpty { menu.addItem(.separator()); menu.addItem(.sectionHeader(title: "Recent")) }
        for c in notes.prefix(12) {
            let open = item(c.note.title, #selector(openNote(_:)))
            open.image = NSColor(hex: c.note.bg).swatch()
            open.representedObject = c
            open.state = c.note.isOpen && !st.isHidden(c.note.group) ? .on : .off
            if c.note.clickThrough == true { open.toolTip = "Click-through — choose to make it clickable again" }
            menu.addItem(open)

            let del = item("Move “\(c.note.title)” to Trash", #selector(trashNote(_:)), symbol: "trash")
            del.representedObject = c
            del.keyEquivalentModifierMask = .option
            del.isAlternate = true
            menu.addItem(del)
        }

        menu.addItem(.separator())
        menu.addItem(item("Show All Notes", #selector(showAll(_:))))
        menu.addItem(item("Hide All Notes", #selector(hideAll(_:))))
        menu.addItem(item("Tidy Up", #selector(tidyUp(_:)), symbol: "square.grid.2x2"))
        if st.controllers.contains(where: { $0.note.clickThrough == true }) {
            menu.addItem(item("Make Notes Clickable Again", #selector(unClickThrough(_:)), symbol: "cursorarrow.click"))
        }

        menu.addItem(.separator())
        let settings = NSMenu()
        let snap = item("Snap Notes to Edges", #selector(toggleSnap(_:)))
        snap.state = st.settings.snap ? .on : .off
        snap.toolTip = "Hold ⌥ while dragging to skip snapping"
        settings.addItem(snap)
        let spot = item("Show Notes in Spotlight", #selector(toggleSpotlight(_:)))
        spot.state = st.settings.spotlight ? .on : .off
        spot.toolTip = "Uses macOS’s on-device search index"
        settings.addItem(spot)
        let login = item("Open at Login", #selector(toggleLogin(_:)))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        settings.addItem(login)
        settings.addItem(.separator())
        settings.addItem(item("Show Data Folder", #selector(showDataFolder(_:))))
        let settingsItem = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        settingsItem.submenu = settings
        menu.addItem(settingsItem)
        menu.addItem(NSMenuItem(title: "Quit Jot", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    private func item(_ title: String, _ action: Selector, symbol: String? = nil) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
        it.target = self
        if let symbol { it.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
        return it
    }

    @objc func newNote(_ sender: Any?) { Store.shared.newNote() }
    @objc func quickCapture(_ sender: Any?) { QuickCapture.shared.show() }
    @objc private func openNote(_ s: NSMenuItem) { (s.representedObject as? NoteController)?.show(focus: true) }
    @objc private func trashNote(_ s: NSMenuItem) {
        if let c = s.representedObject as? NoteController { Store.shared.moveToTrash(c) }
    }
    @objc func showLibrary(_ s: Any?) { Library.shared.show() }
    @objc private func showTrash(_ s: Any?) { Library.shared.show(trash: true) }
    @objc private func showAll(_ s: Any?) {
        Store.shared.showAll()
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func hideAll(_ s: Any?) { Store.shared.controllers.forEach { $0.hide() } }
    @objc func tidyUp(_ s: Any?) { Store.shared.tidyUp() }
    @objc private func unClickThrough(_ s: Any?) {
        for c in Store.shared.controllers where c.note.clickThrough == true { c.toggleClickThrough(nil) }
    }

    @objc private func toggleGroup(_ s: NSMenuItem) {
        guard let g = s.representedObject as? String else { return }
        Store.shared.setGroup(g, visible: Store.shared.isHidden(g))
    }
    @objc private func deleteGroup(_ s: NSMenuItem) {
        if let g = s.representedObject as? String { Store.shared.removeGroup(g) }
    }
    @objc private func newGroup(_ s: Any?) {
        if let name = Ask.text("New Group", info: "Put notes in it from a note’s ⋯ menu → Group.", placeholder: "e.g. Work") {
            Store.shared.addGroup(name)
        }
    }

    @objc private func toggleSnap(_ s: Any?) { Store.shared.settings.snap.toggle(); Store.shared.saveSettings() }
    @objc private func toggleSpotlight(_ s: Any?) {
        Store.shared.settings.spotlight.toggle()
        Store.shared.saveSettings()
        Store.shared.saveNow()
    }
    @objc private func showDataFolder(_ s: Any?) {
        NSWorkspace.shared.activateFileViewerSelecting([Store.shared.imagesDir.deletingLastPathComponent()])
    }

    @objc private func toggleLogin(_ s: Any?) {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            let a = NSAlert(error: error)
            a.informativeText = "Install Jot to /Applications (./install.sh) and try again."
            a.runModal()
        }
    }

    // MARK: Main menu (invisible for a menu bar app, but powers the keyboard shortcuts)

    private func buildMainMenu() {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let host = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            host.submenu = m
            main.addItem(host)
        }
        func mi(_ t: String, _ a: Selector?, _ k: String, _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
            let it = NSMenuItem(title: t, action: a, keyEquivalent: k)
            it.keyEquivalentModifierMask = mods
            it.target = target
            return it
        }

        sub("Jot", [mi("Quit Jot", #selector(NSApplication.terminate(_:)), "q")])
        sub("File", [mi("New Note", #selector(newNote(_:)), "n", target: self),
                     mi("Quick Capture", #selector(quickCapture(_:)), "n", [.control, .option], target: self),
                     mi("All Notes…", #selector(showLibrary(_:)), "o", target: self),
                     .separator(),
                     mi("Tuck Away", #selector(NSWindow.performClose(_:)), "w"),
                     mi("Move to Trash", #selector(NoteController.deleteNote(_:)), "\u{8}", [.command, .shift]),
                     .separator(),
                     mi("Background Image or GIF…", #selector(NoteController.chooseImage(_:)), ""),
                     mi("Export as Markdown…", #selector(NoteController.exportMarkdown(_:)), "e", [.command, .shift]),
                     mi("Export as PDF…", #selector(NoteController.exportPDF(_:)), "p"),
                     mi("Copy as Markdown", #selector(NoteController.copyMarkdown(_:)), "c", [.command, .option])])
        let find = mi("Find…", #selector(NSTextView.performFindPanelAction(_:)), "f")
        find.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        sub("Edit", [mi("Undo", Selector(("undo:")), "z"),
                     mi("Redo", Selector(("redo:")), "z", [.command, .shift]),
                     .separator(),
                     mi("Cut", #selector(NSText.cut(_:)), "x"),
                     mi("Copy", #selector(NSText.copy(_:)), "c"),
                     mi("Paste", #selector(NSText.paste(_:)), "v"),
                     mi("Select All", #selector(NSText.selectAll(_:)), "a"),
                     .separator(),
                     find])
        sub("Format", [mi("Bold", #selector(NoteController.jotBold(_:)), "b"),
                       mi("Italic", #selector(NoteController.jotItalic(_:)), "i"),
                       mi("Strikethrough", #selector(NoteController.jotStrike(_:)), "x", [.command, .shift]),
                       mi("Code", #selector(NoteController.jotCode(_:)), "e"),
                       mi("Checkbox", #selector(NoteController.jotCheckbox(_:)), "l", [.command, .shift]),
                       mi("Clear Formatting", #selector(NoteController.clearFormatting(_:)), "\\"),
                       .separator(),
                       mi("Bigger", #selector(NoteController.biggerText(_:)), "="),
                       mi("Bigger", #selector(NoteController.biggerText(_:)), "+"),
                       mi("Smaller", #selector(NoteController.smallerText(_:)), "-")])
        sub("Note", [mi("Collapse to Title", #selector(NoteController.toggleCollapse(_:)), "m"),
                     mi("Keep on Top", #selector(NoteController.togglePin(_:)), "t"),
                     mi("Tidy Up Notes", #selector(tidyUp(_:)), "t", [.command, .option], target: self)])
        NSApp.mainMenu = main
    }
}
