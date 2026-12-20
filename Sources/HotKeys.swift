import AppKit
import Carbon.HIToolbox
import ServiceManagement

/// System-wide shortcuts (Carbon hot keys: no Accessibility permission needed, zero cost while idle).
enum HotKeys {
    static let captureID: UInt32 = 1
    static let paletteID: UInt32 = 2

    private static var refs: [UInt32: EventHotKeyRef] = [:]
    private static var actions: [UInt32: () -> Void] = [:]
    private static var installed = false

    /// Register both shortcuts from Settings. Returns the ids that couldn't be registered (taken by another app).
    @discardableResult
    static func apply() -> [UInt32] {
        let s = Store.shared.settings
        var failed: [UInt32] = []
        if !register(captureID, s.captureKey, { QuickCapture.shared.toggle() }) { failed.append(captureID) }
        if !register(paletteID, s.paletteKey, { CommandPalette.shared.toggle() }) { failed.append(paletteID) }
        return failed
    }

    /// Stop listening (while a new shortcut is being recorded).
    static func pause() { for id in Array(refs.keys) { unregister(id) } }

    @discardableResult
    static func register(_ id: UInt32, _ key: HotKey, _ action: @escaping () -> Void) -> Bool {
        install()
        unregister(id)
        actions[id] = action
        guard !key.isOff else { return true }
        var ref: EventHotKeyRef?
        let hid = EventHotKeyID(signature: OSType(0x4A4F_5421), id: id)   // 'JOT!'
        guard RegisterEventHotKey(key.keyCode, key.modifiers, hid, GetApplicationEventTarget(), 0, &ref) == noErr, let ref else { return false }
        refs[id] = ref
        return true
    }

    static func unregister(_ id: UInt32) {
        if let r = refs.removeValue(forKey: id) { UnregisterEventHotKey(r) }
    }

    private static func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hid = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hid)
            let id = hid.id
            DispatchQueue.main.async { HotKeys.actions[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    // MARK: Converting key presses

    static func carbonModifiers(_ f: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if f.contains(.command) { m |= UInt32(cmdKey) }
        if f.contains(.option) { m |= UInt32(optionKey) }
        if f.contains(.control) { m |= UInt32(controlKey) }
        if f.contains(.shift) { m |= UInt32(shiftKey) }
        return m
    }

    static func symbols(_ f: NSEvent.ModifierFlags) -> String {
        (f.contains(.control) ? "⌃" : "") + (f.contains(.option) ? "⌥" : "")
            + (f.contains(.shift) ? "⇧" : "") + (f.contains(.command) ? "⌘" : "")
    }

    static func keyName(_ e: NSEvent) -> String {
        let named: [UInt16: String] = [49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 117: "⌦", 123: "←", 124: "→", 125: "↓", 126: "↑",
                                       115: "↖", 119: "↘", 116: "⇞", 121: "⇟", 122: "F1", 120: "F2", 99: "F3", 118: "F4",
                                       96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"]
        if let n = named[e.keyCode] { return n }
        return (e.charactersIgnoringModifiers ?? "?").uppercased()
    }

    static func hotKey(from e: NSEvent) -> HotKey {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        return HotKey(keyCode: UInt32(e.keyCode), modifiers: carbonModifiers(f), display: symbols(f) + keyName(e))
    }
}

/// Open at Login (macOS login items).
enum LoginItem {
    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            let a = NSAlert(error: error)
            a.informativeText = "Install Jot in /Applications and try again."
            a.runModal()
        }
    }
}
