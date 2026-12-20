import AppKit

/// How Jot behaves with a lot of notes. Limits are generous so CI machines pass; the numbers are printed.
func performanceTests() {
    section("Performance")
    let st = Store.shared
    st.load()
    st.controllers.forEach { st.discard($0) }

    func sampleText(_ i: Int, lines: Int) -> String {
        (0..<lines).map { l in
            switch l % 6 {
            case 0: return "# Note \(i) heading \(l)"
            case 1: return "[] task \(l) with **bold** and *italic* words"
            case 2: return "- bullet \(l) see https://example.com/\(i)/\(l)"
            case 3: return "plain line \(l) with some `code` in it and more words to wrap around"
            case 4: return "[x] done item \(l) ~~old~~"
            default: return "just text \(l)"
            }
        }.joined(separator: "\n")
    }

    // 1. Creating 500 notes
    let create = measure(1) {
        for i in 0..<500 { st.newNote(text: sampleText(i, lines: 20), focus: false).window.orderOut(nil) }
    }
    check(st.controllers.count == 500, "500 notes created")
    print("    500 notes created in \(Int(create)) ms (\(String(format: "%.1f", create / 500)) ms each)")

    // 2. Saving everything
    st.controllers.forEach { $0.changed() }
    let save = measure(3) { st.saveNow() }
    print("    save all 500: \(Int(save)) ms")
    check(save < 1500, "saving 500 notes stays fast (\(Int(save)) ms)")

    // 3. Loading (decode + build every note window)
    let data = try! JSONEncoder().encode(st.controllers.map { $0.snapshot() })
    var loaded: [NoteController] = []
    let load = measure(1) {
        let notes = try! JSONDecoder().decode([Note].self, from: data)
        loaded = notes.map { NoteController(note: $0) }
    }
    print("    load 500: \(Int(load)) ms")
    check(load < 8000, "loading 500 notes (\(Int(load)) ms)")
    loaded.forEach { $0.teardown() }

    // 4. Typing in a long note (3,000 lines)
    let big = st.newNote(text: sampleText(9999, lines: 3000), focus: false)
    big.textView.setSelectedRange(NSRange(location: (big.textView.string as NSString).length / 2, length: 0))
    let key = measure(10) { big.textView.insertText("x", replacementRange: big.textView.selectedRange()) }
    print("    keystroke in a 3,000-line note: \(String(format: "%.2f", key)) ms")
    check(key < 16, "typing stays under one frame (16 ms) in a huge note (\(String(format: "%.2f", key)) ms)")
    let small = st.controllers[0]
    small.textView.setSelectedRange(NSRange(location: 5, length: 0))
    let keySmall = measure(10) { small.textView.insertText("x", replacementRange: small.textView.selectedRange()) }
    print("    keystroke in a normal note: \(String(format: "%.2f", keySmall)) ms")
    check(keySmall < 4, "typing in a normal note is instant (\(String(format: "%.2f", keySmall)) ms)")

    // 5. Memory: 500 notes, 20 on screen (tucked-away notes keep no window)
    func residentMB() -> Double {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count) } }
        return Double(info.resident_size) / 1_048_576
    }
    for (i, c) in st.controllers.enumerated() where i >= 20 { c.hide() }
    let released = measure(1) { waitUntil { st.controllers.filter(\.hasUI).count <= 21 } }   // windows are freed just after hiding
    print("    released 480 windows in \(Int(released)) ms")
    let withUI = st.controllers.filter(\.hasUI).count
    print("    notes holding a window: \(withUI) of \(st.controllers.count)")
    check(withUI <= 21, "tucked-away notes release their windows (\(withUI) still built)")
    let before = residentMB()
    var extra: [NoteController] = []
    for i in 0..<20 { extra.append(st.newNote(text: sampleText(i, lines: 20), focus: false)) }
    let perVisible = (residentMB() - before) / 20
    print("    each visible note: \(String(format: "%.1f", perVisible)) MB")
    check(perVisible < 6, "a visible note costs little memory (\(String(format: "%.1f", perVisible)) MB)")
    extra.forEach { $0.hide() }
    let reopen = measure(5) { let c = st.controllers[100]; c.show(focus: false); c.hide() }
    print("    re-open a tucked-away note: \(String(format: "%.1f", reopen)) ms")
    check(reopen < 50, "re-opening a note is instant (\(String(format: "%.1f", reopen)) ms)")

    // 6. Idle: nothing runs on a timer unless a reminder is set
    st.controllers.forEach { if $0.note.remindAt != nil { $0.setReminder(nil) } }
    st.scheduleReminders()
    check(!st.isReminderTimerArmed, "no timer running when there are no reminders")
    let c0 = st.controllers[0]
    c0.setReminder(Date().addingTimeInterval(3600))
    check(st.isReminderTimerArmed, "one timer armed for the next reminder")
    c0.setReminder(nil)
    check(!st.isReminderTimerArmed, "timer removed when the reminder is cleared")
}
