import AppKit

// A tiny test harness (no Xcode needed): `./test.sh` compiles Sources + Tests and runs them.

var failures = 0
var passes = 0

func section(_ name: String) { print("\n== \(name) ==") }

func check(_ ok: Bool, _ message: @autoclosure () -> String) {
    if ok { passes += 1; print("  ✓ \(message())") }
    else { failures += 1; print("  ✗ FAIL: \(message())") }
}

/// Milliseconds taken by `block` (best of `runs`).
@discardableResult
func measure(_ runs: Int = 3, _ block: () -> Void) -> Double {
    var best = Double.infinity
    for _ in 0..<runs {
        let t = DispatchTime.now().uptimeNanoseconds
        block()
        best = min(best, Double(DispatchTime.now().uptimeNanoseconds - t) / 1_000_000)
    }
    return best
}

/// Scratch folder for exported files.
let scratchDir: URL = {
    let u = FileManager.default.temporaryDirectory.appendingPathComponent("jot-tests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}()

/// Type like a user: characters one by one, Enter through the real Enter-key path.
func type(_ c: NoteController, _ s: String) {
    for ch in s {
        if ch == "\n" { c.textView.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
        else { c.textView.insertText(String(ch), replacementRange: c.textView.selectedRange()) }
    }
}

func attr(_ c: NoteController, _ k: NSAttributedString.Key, at word: String) -> Any? {
    let r = (c.textView.string as NSString).range(of: word)
    return r.location == NSNotFound ? nil : c.ts.attribute(k, at: r.location, effectiveRange: nil)
}

/// Let the app run until `condition` is true (or `timeout` passes). Slow CI machines need longer than a laptop.
@discardableResult
func waitUntil(timeout: TimeInterval = 15, _ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    return condition()
}
