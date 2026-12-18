import AppKit

/// Table that sends Delete / Return to the library.
final class LibraryTable: NSTableView {
    var onDelete: (() -> Void)?
    var onReturn: (() -> Void)?
    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117: onDelete?()          // delete, forward delete
        case 36, 76: onReturn?()           // return, enter
        default: super.keyDown(with: event)
        }
    }
}

/// "All Notes" window: every note, searchable, plus the Trash.
final class Library: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate, NSWindowDelegate, NSMenuDelegate {
    static let shared = Library()

    private var window: NSWindow!
    private let tabs = NSSegmentedControl(labels: ["Notes", "Trash"], trackingMode: .selectOne, target: nil, action: nil)
    private let search = NSSearchField()
    private let groupFilter = NSPopUpButton(frame: .zero, pullsDown: false)
    private let table = LibraryTable()
    private let empty = NSTextField(labelWithString: "")
    private let footer = NSTextField(labelWithString: "")
    private var bottomButtons: [NSButton] = []
    private var rows: [Note] = []
    private var thumbs: [String: NSImage] = [:]
    private var inTrash: Bool { tabs.selectedSegment == 1 }

    func show(trash: Bool = false) {
        if window == nil { build() }
        tabs.selectedSegment = trash ? 1 : 0
        reload()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(table)
    }

    // MARK: UI

    private func build() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 560),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "All Notes"
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 440, height: 320)
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("JotLibrary")

        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        window.contentView = v
        let W = v.bounds.width, H = v.bounds.height

        tabs.target = self; tabs.action = #selector(tabChanged)
        tabs.frame = NSRect(x: 16, y: H - 66, width: 150, height: 24)
        tabs.autoresizingMask = [.maxXMargin, .minYMargin]
        v.addSubview(tabs)

        search.placeholderString = "Search"
        search.delegate = self
        groupFilter.frame = NSRect(x: 178, y: H - 67, width: 110, height: 26)
        groupFilter.autoresizingMask = [.maxXMargin, .minYMargin]
        groupFilter.controlSize = .regular
        groupFilter.target = self
        groupFilter.action = #selector(tabChanged)
        groupFilter.toolTip = "Show one group"
        v.addSubview(groupFilter)

        search.frame = NSRect(x: 300, y: H - 66, width: W - 316, height: 24)
        search.autoresizingMask = [.width, .minYMargin]
        v.addSubview(search)

        let col = NSTableColumn(identifier: .init("note"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.headerView = nil
        table.rowHeight = 52
        table.style = .inset
        table.backgroundColor = .clear
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        table.onDelete = { [weak self] in self?.inTrash == true ? self?.deleteForever() : self?.moveToTrash() }
        table.onReturn = { [weak self] in self?.inTrash == true ? self?.restore() : self?.open() }
        let menu = NSMenu(); menu.delegate = self
        table.menu = menu

        let sv = NSScrollView(frame: NSRect(x: 0, y: 52, width: W, height: H - 126))
        sv.documentView = table
        sv.hasVerticalScroller = true
        sv.drawsBackground = false
        sv.autoresizingMask = [.width, .height]
        v.addSubview(sv)

        empty.frame = NSRect(x: 0, y: H / 2, width: W, height: 20)
        empty.alignment = .center
        empty.textColor = .tertiaryLabelColor
        empty.autoresizingMask = [.width, .minYMargin, .maxYMargin]
        v.addSubview(empty)

        footer.font = .systemFont(ofSize: 11)
        footer.textColor = .secondaryLabelColor
        footer.frame = NSRect(x: 18, y: 18, width: 200, height: 16)
        footer.autoresizingMask = [.maxXMargin]
        v.addSubview(footer)

        NotificationCenter.default.addObserver(self, selector: #selector(storeChanged), name: Store.changed, object: nil)
    }

    private func button(_ title: String, _ symbol: String, _ action: Selector, destructive: Bool = false) -> NSButton {
        let b = NSButton(title: title, image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!, target: self, action: action)
        b.imagePosition = .imageLeading
        b.bezelStyle = .rounded
        b.controlSize = .regular
        if destructive { b.hasDestructiveAction = true; b.contentTintColor = .systemRed }
        b.sizeToFit()
        return b
    }

    /// Bottom-right buttons change with the tab.
    private func layoutButtons() {
        bottomButtons.forEach { $0.removeFromSuperview() }
        bottomButtons = inTrash
            ? [button("Restore", "arrow.uturn.backward", #selector(restore)),
               button("Delete Forever", "trash.slash", #selector(deleteForever), destructive: true),
               button("Empty Trash", "trash", #selector(emptyTrash), destructive: true)]
            : [button("Open", "macwindow", #selector(open)),
               button("Move to Trash", "trash", #selector(moveToTrash))]
        var x = window.contentView!.bounds.width - 14
        for b in bottomButtons.reversed() {
            x -= b.frame.width
            b.frame.origin = NSPoint(x: x, y: 12)
            b.autoresizingMask = [.minXMargin]
            window.contentView!.addSubview(b)
            x -= 6
        }
        footer.frame.size.width = max(60, x - 24)
    }

    // MARK: Data

    @objc private func storeChanged() { if window?.isVisible == true { reload() } }
    @objc private func tabChanged() { table.deselectAll(nil); reload() }

    private func reload() {
        let st = Store.shared
        var list = inTrash
            ? st.trash.sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
            : st.controllers.map(\.note).sorted { ($0.modified ?? $0.created) > ($1.modified ?? $1.created) }
        let q = search.stringValue.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { list = list.filter { $0.plain.localizedCaseInsensitiveContains(q) || ($0.group ?? "").localizedCaseInsensitiveContains(q) } }

        // Group filter: All / each group / No Group
        let picked = groupFilter.titleOfSelectedItem ?? "All Groups"
        groupFilter.removeAllItems()
        groupFilter.addItems(withTitles: ["All Groups"] + st.settings.groups + ["No Group"])
        groupFilter.selectItem(withTitle: groupFilter.itemTitles.contains(picked) ? picked : "All Groups")
        switch groupFilter.titleOfSelectedItem {
        case "All Groups", nil: break
        case "No Group": list = list.filter { $0.group == nil }
        case let g?: list = list.filter { $0.group == g }
        }

        let selected = Set(table.selectedRowIndexes.compactMap { $0 < rows.count ? rows[$0].id : nil })
        rows = list
        table.reloadData()
        table.selectRowIndexes(IndexSet(rows.indices.filter { selected.contains(rows[$0].id) }), byExtendingSelection: false)

        tabs.setLabel("Notes  \(st.controllers.count)", forSegment: 0)
        tabs.setLabel(st.trash.isEmpty ? "Trash" : "Trash  \(st.trash.count)", forSegment: 1)
        tabs.sizeToFit()
        empty.stringValue = !q.isEmpty ? "No matches" : inTrash ? "Trash is empty" : "No notes yet — press ⌃⌥N"
        empty.isHidden = !rows.isEmpty
        footer.stringValue = inTrash ? "Deleted after \(Store.trashDays) days" : ""
        layoutButtons()
        bottomButtons.forEach { $0.isEnabled = !rows.isEmpty }
    }

    func controlTextDidChange(_ obj: Notification) { reload() }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let n = rows[row]
        let cell = NSTableCellView()

        let swatch = NSImageView(frame: NSRect(x: 4, y: 9, width: 34, height: 34))
        swatch.wantsLayer = true
        swatch.layer?.cornerRadius = 7
        swatch.layer?.masksToBounds = true
        swatch.layer?.borderWidth = 0.5
        swatch.layer?.borderColor = NSColor.black.withAlphaComponent(0.15).cgColor
        swatch.layer?.backgroundColor = NSColor(hex: n.bg).cgColor
        swatch.imageScaling = .scaleAxesIndependently
        if let img = n.bgImage { swatch.image = thumb(img) }
        cell.addSubview(swatch)

        let title = NSTextField(labelWithString: n.title)
        title.font = .systemFont(ofSize: 13, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        title.frame = NSRect(x: 48, y: 26, width: 300, height: 18)
        title.autoresizingMask = [.width]
        cell.addSubview(title)

        let lines = n.text.split(whereSeparator: \.isNewline).dropFirst()
            .map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(Check.boxes).union(CharacterSet(charactersIn: "•\u{FFFC}"))) }
            .filter { !$0.isEmpty }
        let date = inTrash ? n.deletedAt ?? Date() : n.modified ?? n.created
        let rel: String = {
            if abs(date.timeIntervalSinceNow) < 60 { return "just now" }
            let f = RelativeDateTimeFormatter(); f.unitsStyle = .short
            return f.localizedString(for: date, relativeTo: Date())
        }()
        var meta = [inTrash ? "Deleted \(rel)" : rel]
        if let g = n.group { meta.append(g) }
        if let r = n.remindAt { meta.append("⏰ " + Ask.format(r)) }
        let sub = NSTextField(labelWithString: (meta + lines.prefix(1)).joined(separator: "  ·  "))
        sub.font = .systemFont(ofSize: 11)
        sub.textColor = .secondaryLabelColor
        sub.lineBreakMode = .byTruncatingTail
        sub.frame = NSRect(x: 48, y: 8, width: 300, height: 16)
        sub.autoresizingMask = [.width]
        cell.addSubview(sub)

        if !inTrash, n.pinned || !n.isOpen || n.collapsed == true {
            let sym = n.pinned ? "pin.fill" : !n.isOpen ? "eye.slash" : "rectangle.compress.vertical"
            let tag = NSImageView(image: NSImage(systemSymbolName: sym, accessibilityDescription: nil)
                                  ?? NSImage(systemSymbolName: "minus", accessibilityDescription: nil)!)
            tag.contentTintColor = .tertiaryLabelColor
            tag.frame = NSRect(x: tableView.bounds.width - 40, y: 18, width: 16, height: 16)
            tag.autoresizingMask = [.minXMargin]
            cell.addSubview(tag)
        }
        return cell
    }

    private func thumb(_ name: String) -> NSImage? {
        if let t = thumbs[name] { return t }
        guard let src = NSImage(contentsOf: Store.shared.imageURL(name)) else { return nil }
        let t = NSImage(size: NSSize(width: 68, height: 68), flipped: false) { r in
            let s = max(r.width / src.size.width, r.height / src.size.height)
            let w = src.size.width * s, h = src.size.height * s
            src.draw(in: NSRect(x: (r.width - w) / 2, y: (r.height - h) / 2, width: w, height: h))
            return true
        }
        thumbs[name] = t
        return t
    }

    // MARK: Actions

    /// Selected rows, or the right-clicked one.
    private var targets: [Note] {
        var idx = table.selectedRowIndexes
        if table.clickedRow >= 0, !idx.contains(table.clickedRow) { idx = [table.clickedRow] }
        return idx.compactMap { $0 < rows.count ? rows[$0] : nil }
    }

    private func controller(_ n: Note) -> NoteController? { Store.shared.controllers.first { $0.note.id == n.id } }

    @objc private func doubleClicked() {
        guard table.clickedRow >= 0 else { return }
        inTrash ? restore() : open()
    }

    @objc private func open() { targets.forEach { controller($0)?.show(focus: true) } }

    @objc private func moveToTrash() {
        targets.compactMap(controller).forEach { Store.shared.moveToTrash($0) }
    }

    @objc private func restore() { targets.forEach { Store.shared.restore($0.id) } }

    @objc private func deleteForever() {
        let t = targets
        guard !t.isEmpty, confirm(t.count == 1 ? "Delete “\(t[0].title)” forever?" : "Delete \(t.count) notes forever?") else { return }
        Store.shared.deleteForever(Set(t.map(\.id)))
    }

    @objc private func emptyTrash() {
        let n = Store.shared.trash.count
        guard n > 0, confirm("Empty the Trash?", "\(n) note\(n == 1 ? "" : "s") will be deleted forever.") else { return }
        Store.shared.deleteForever(Set(Store.shared.trash.map(\.id)))
    }

    private func confirm(_ title: String, _ info: String = "This can’t be undone.") -> Bool {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = info
        a.alertStyle = .warning
        a.addButton(withTitle: "Delete").hasDestructiveAction = true
        a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard table.clickedRow >= 0 else { return }
        let items: [(String, Selector)] = inTrash
            ? [("Restore", #selector(restore)), ("Delete Forever…", #selector(deleteForever))]
            : [("Open", #selector(open)), ("Move to Trash", #selector(moveToTrash))]
        for (t, a) in items { menu.addItem(withTitle: t, action: a, keyEquivalent: "").target = self }
    }
}
