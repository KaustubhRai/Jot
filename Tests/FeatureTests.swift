import AppKit
import PDFKit

/// End-to-end checks of every feature, against the real code, in a throwaway data folder.
func featureTests() {
    section("Features")
    let st = Store.shared
    st.load()   // fresh folder → welcome note
    check(st.controllers.count == 1, "welcome note on first run")
    let w = st.controllers[0]
    check(w.textView.string.hasPrefix("Welcome to Jot") && w.textView.string.contains("☐ Click") && w.textView.string.contains("☑ Ticked") && w.textView.string.contains("• Type stars for bold"), "welcome note markdown converted:\n" + w.textView.string)

    // 3. Markdown while typing
    let c = st.newNote()
    type(c, "# Plan\n")
    check(c.textView.string == "Plan\n" && (attr(c, .jScale, at: "Plan") as? CGFloat) == 2 && (attr(c, .jBold, at: "Plan") as? Bool) == true, "# heading")
    check(c.textView.typingAttributes[.jScale] == nil, "after heading, Enter returns to normal text")
    type(c, "[] milk\n")
    check(c.textView.string.hasSuffix("☐ milk\n☐ "), "[] → checkbox, Enter continues list")
    type(c, "\n")
    type(c, "- one\n")
    check(c.textView.string.contains("• one\n• "), "- → bullet, continues: \(c.textView.string.debugDescription)")
    type(c, "\nsay **hi** and *there* ~~old~~ `x=1` snake_case_word 2*3*4 ok")
    let s = c.textView.string
    check(s.hasSuffix("say hi and there old x=1 snake_case_word 2*3*4 ok"), "markers removed only where intended: \(s.components(separatedBy: "\n").last!)")
    check((attr(c, .jBold, at: "hi") as? Bool) == true, "**bold**")
    check((attr(c, .jItalic, at: "there") as? Bool) == true, "*italic*")
    check((attr(c, .jStrike, at: "old") as? Bool) == true, "~~strike~~")
    check((attr(c, .jCode, at: "x=1") as? Bool) == true, "`code`")
    check(attr(c, .jItalic, at: "case") == nil, "snake_case not italicised")
    check(attr(c, .jBold, at: " and") == nil, "typing after **bold** is normal")

    // 4. Links
    type(c, " see https://example.com/docs.")
    let lr = (c.textView.string as NSString).range(of: "https://example.com/docs")
    check((c.ts.attribute(.link, at: lr.location, effectiveRange: nil) as? URL)?.absoluteString == "https://example.com/docs", "URL becomes clickable link")

    // 1. Collapse
    let f0 = c.window.frame
    c.toggleCollapse(nil)
    check(c.window.frame.height == NoteController.collapsedHeight && abs(c.window.frame.maxY - f0.maxY) < 1, "collapse keeps top edge, height \(c.window.frame.height)")
    check(c.snapshot().collapsed == true, "collapsed state saved")
    c.toggleCollapse(nil)
    check(abs(c.window.frame.height - f0.height) < 1 && abs(c.window.frame.maxY - f0.maxY) < 1, "expand restores size")

    // 9. Inline images: paste PNG data
    let img = NSImage(size: NSSize(width: 800, height: 400), flipped: false) { r in NSColor.systemTeal.setFill(); r.fill(); return true }
    let png = NSBitmapImageRep(data: img.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    let pb = NSPasteboard(name: .init("jot-test-\(UUID())"))
    pb.clearContents(); pb.setData(png, forType: .png)
    c.textView.setSelectedRange(NSRange(location: (c.textView.string as NSString).length, length: 0))
    check(c.textView.readSelection(from: pb, type: .png), "paste image accepted")
    let att = c.ts.attribute(.attachment, at: (c.textView.string as NSString).range(of: "\u{FFFC}").location, effectiveRange: nil) as? NSTextAttachment
    check(att != nil && att!.bounds.width <= c.textView.textContainer!.size.width && att!.bounds.width > 100, "image inline, fitted to width \(att?.bounds.width ?? 0)")
    type(c, "after")
    check(c.ts.attribute(.jImage, at: (c.textView.string as NSString).length - 1, effectiveRange: nil) == nil, "text typed after an image stays text")
    let textPB = NSPasteboard(name: .init("jot-test2-\(UUID())")); textPB.clearContents(); textPB.setString("plain words", forType: .string)
    check(st.importImages(from: textPB) == nil, "pasting text is still text")
    let rtfPB = NSPasteboard(name: .init("jot-test3-\(UUID())")); rtfPB.clearContents()
    rtfPB.setData(Data("{\\rtf1 hi}".utf8), forType: .rtf); rtfPB.setData(png, forType: .png)
    check(st.importImages(from: rtfPB) == nil, "rich text from Word/Pages (with picture of text) pastes as text")
    c.window.setContentSize(NSSize(width: 200, height: 300))
    let att2 = c.ts.attribute(.attachment, at: (c.textView.string as NSString).range(of: "\u{FFFC}").location, effectiveRange: nil) as? NSTextAttachment
    check((att2?.bounds.width ?? 999) <= 200, "image shrinks when note narrows: \(att2?.bounds.width ?? 0)")
    c.window.setContentSize(NSSize(width: 320, height: 300))

    // save/load roundtrip keeps image + formatting
    let snap = c.snapshot()
    let back = try! JSONDecoder().decode(Note.self, from: JSONEncoder().encode(snap))
    let c2 = NoteController(note: back)
    check(c2.textView.string == c.textView.string && RichText.spans(from: c2.ts) == snap.spans, "roundtrip keeps text, formatting, images")
    check(snap.spans!.contains { $0.img != nil }, "image stored as its own span")
    c2.teardown()

    // 10. Export
    let md = Markdown.export(c.ts) { "img/" + $0 }
    print("---- markdown ----\n" + md + "\n------------------")
    check(md.hasPrefix("# Plan\n- [ ] milk"), "md heading + checkbox")
    check(md.contains("- one") && md.contains("**hi**") && md.contains("*there*") && md.contains("~~old~~") && md.contains("`x=1`"), "md inline styles")
    check(md.contains("2\\*3\\*4"), "literal stars escaped")
    check(md.contains("![](img/"), "md image link")
    let out = scratchDir
    c.writeMarkdown(to: out.appendingPathComponent("My note.md"))
    let imgs = try! FileManager.default.contentsOfDirectory(atPath: out.appendingPathComponent("My note images").path)
    check(imgs.count == 1 && (try! String(contentsOf: out.appendingPathComponent("My note.md"), encoding: .utf8)).contains("My%20note%20images/"), "md export copies images alongside")
    c.writePDF(to: out.appendingPathComponent("note.pdf"))
    let pdf = PDFDocument(url: out.appendingPathComponent("note.pdf"))?.pageCount ?? 0
    check(pdf > 0, "PDF written with \(pdf) page(s)")

    // 5. Groups
    c.setGroup("Work")
    let other = st.newNote(text: "personal stuff"); other.setGroup("Personal")
    st.setGroup("Work", visible: false)
    check(!c.window.isVisible && other.window.isVisible, "hiding Work hides only Work notes")
    st.setGroup("Work", visible: true)
    check(c.window.isVisible, "showing Work brings them back")
    st.addGroup("Side Project")
    check(st.settings.groups == ["Personal", "Work", "Side Project"], "new group")
    st.removeGroup("Work")
    check(c.note.group == nil && !st.settings.groups.contains("Work"), "deleting a group keeps its notes")

    // 6. Snap & tidy
    let vf = c.window.screen?.visibleFrame ?? NSScreen.main!.visibleFrame
    let near = st.snapped(NSPoint(x: vf.minX + 14, y: vf.midY), size: c.window.frame.size, for: c.window)
    check(near.x == vf.minX + 10, "snaps to left screen edge")
    other.window.setFrame(NSRect(x: vf.midX, y: vf.midY, width: 300, height: 250), display: false)
    _ = ("DEBUG vf", vf, "other", other.window.frame, "c size", c.window.frame.size, "visible", st.controllers.map { ($0.note.title, $0.window.frame, $0.window.isVisible) })
    let beside = st.snapped(NSPoint(x: vf.midX + 300 + 16, y: vf.midY + 5), size: c.window.frame.size, for: c.window)
    check(beside.x == other.window.frame.maxX + 10 && beside.y == other.window.frame.minY, "snaps beside another note and lines up edges: \(beside)")
    st.settings.snap = false
    check(st.snapped(NSPoint(x: vf.minX + 14, y: vf.midY), size: c.window.frame.size, for: c.window).x == vf.minX + 14, "snap off = free move")
    st.settings.snap = true
    let plan = st.tidyPlan()
    var overlap = false
    for i in plan.indices { for j in plan.indices where j > i { if plan[i].1.intersects(plan[j].1) { overlap = true } } }
    check(plan.count == st.controllers.filter { $0.window.isVisible }.count && !overlap && plan.allSatisfy { vf.contains($0.1) }, "tidy: \(plan.count) notes, no overlaps, all on screen")

    // 7. Reminders
    let now = Date()
    let cal = Calendar.current
    func hm(_ d: Date?) -> String { d.map { "\(cal.component(.hour, from: $0)):\(cal.component(.minute, from: $0))" } ?? "nil" }
    check(abs((Ask.parseDate("in 20 min", now: now)?.timeIntervalSince(now) ?? 0) - 1200) < 1, "in 20 min")
    check(abs((Ask.parseDate("2h", now: now)?.timeIntervalSince(now) ?? 0) - 7200) < 1, "2h")
    let five = Ask.parseDate("5pm", now: now)
    check(five != nil && five! > now && hm(five) == "17:0", "5pm → next 5 PM (\(five.map(Ask.format) ?? "nil"))")
    let tm = Ask.parseDate("tomorrow 9:30am", now: now)
    check(tm != nil && hm(tm) == "9:30" && cal.isDateInTomorrow(tm!), "tomorrow 9:30am")
    check(Ask.parseDate("banana", now: now) == nil, "nonsense rejected")
    c.toggleCollapse(nil)
    c.setReminder(now.addingTimeInterval(-1))
    c.hide()
    st.checkReminders()
    check(c.note.remindAt == nil && c.window.isVisible && !c.isCollapsed, "reminder fires: note reappears, expanded")

    // 8. Opacity & click-through
    c.setOpacity(0.5)
    check(abs(c.window.alphaValue - 0.5) < 0.01 && c.snapshot().opacity == 0.5, "opacity")
    c.toggleClickThrough(nil)
    check(c.window.ignoresMouseEvents && c.note.pinned && c.window.level == .floating, "click-through overlay (auto-pinned)")
    c.show(focus: true)
    check(!c.window.ignoresMouseEvents, "opening it from the menu makes it clickable again")

    // 2. Quick capture
    QuickCapture.shared.show()
    check(QuickCapture.shared.isVisible && QuickCapture.shared.panel.styleMask.contains(.nonactivatingPanel), "capture panel shows without activating Jot")
    QuickCapture.shared.text.string = "Call Sam re **budget**\n[] send deck"
    let before = st.controllers.count
    QuickCapture.shared.save(open: false)
    let cap = st.controllers.last!
    check(st.controllers.count == before + 1 && !QuickCapture.shared.isVisible, "Enter saves a note and closes the box")
    check(cap.textView.string == "Call Sam re budget\n☐ send deck" && (attr(cap, .jBold, at: "budget") as? Bool) == true, "captured text gets markdown: \(cap.textView.string.debugDescription)")
    check(QuickCapture.shared.text.string.isEmpty, "box is cleared for next time")

    // data safety
    st.saveNow()
    let saved = try! JSONDecoder().decode([Note].self, from: Data(contentsOf: st.imagesDir.deletingLastPathComponent().appendingPathComponent("notes.json")))
    check(saved.count == st.controllers.count, "all notes saved")
}
