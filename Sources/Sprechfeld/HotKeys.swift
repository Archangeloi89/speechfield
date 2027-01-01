import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var name: String
    var media: Bool?          // a media key, such as pause
    var mouse: Bool?          // a mouse button
    var device: String?       // only this remote, not the same key on the keyboard
    private static let letters: [Int: String] = [kVK_ANSI_A: "A", kVK_ANSI_C: "C", kVK_ANSI_S: "S", kVK_ANSI_V: "V", kVK_ANSI_X: "X", kVK_ANSI_Z: "Z"]
    private static let names: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "Return", kVK_Escape: "Esc", kVK_Tab: "Tab", kVK_Delete: "Delete",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14",
        kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓", kVK_Function: "fn"]
    static let optionSpace = Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey), name: "⌥ Space")

    init(keyCode: UInt32, modifiers: UInt32, name: String) { self.keyCode = keyCode; self.modifiers = modifiers; self.name = name }

    init(_ p: RemoteKeys.Press) {
        let media: [Int64: String] = [0: "Volume up", 1: "Volume down", 7: "Mute", 16: "Pause", 17: "Next", 18: "Previous", 19: "Fast forward", 20: "Rewind"]
        var label = ""
        for (m, s) in [(Self.fnBit, "fn "), (controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")] where p.modifiers & UInt32(m) != 0 { label += s }
        // With fn any key counts, so its letter comes from the keyboard layout.
        let typed = p.modifiers & UInt32(Self.fnBit) == 0 || p.media || p.mouse ? nil : CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(p.code), keyDown: true).flatMap { NSEvent(cgEvent: $0) }?.charactersIgnoringModifiers?.uppercased()
        let withFn = typed.map { label + (Self.names[Int(p.code)] ?? $0) }
        let key = p.mouse ? (p.code == 1 ? "Right click" : p.code == 2 ? "Middle mouse button" : "Mouse button \(p.code + 1)") : p.media ? media[p.code] ?? "Media key \(p.code)" : label + (Self.names[Int(p.code)] ?? Self.letters[Int(p.code)] ?? "button \(p.code)")
        self.init(keyCode: UInt32(p.code), modifiers: p.modifiers, name: withFn ?? (p.device.map { $0 + ", " } ?? "") + key)
        self.media = p.media; mouse = p.mouse; device = p.device
    }
    /// Set for buttons that macOS cannot register as a normal shortcut.
    var press: RemoteKeys.Press? {
        media == true || mouse == true || device != nil || isFn || modifiers & UInt32(Self.fnBit) != 0 ? .init(media: media == true, code: Int64(keyCode), modifiers: modifiers, device: device, mouse: mouse == true) : nil
    }
    /// The fn key alone, 🌐 on newer keyboards.
    var isFn: Bool { Int(keyCode) == kVK_Function && media != true && mouse != true }
    /// fn held together with another key. macOS cannot register that as a normal shortcut either.
    static let fnBit = Int(kEventKeyModifierFnMask)
    /// Arrows, function keys and their neighbours always say that fn is down, so for them it means nothing.
    static func carriesFn(_ key: Int) -> Bool {
        names[key]?.hasPrefix("F") == true || (114...126).contains(key) && key != 118 && key != 120 && key != 122 || [129, 130, 131, 144, 145, 160, 176, 177, 178, 179].contains(key)
    }
    /// ⌘C and its relatives belong to every app; taking one would break copying everywhere.
    var isReserved: Bool { press == nil && (modifiers == UInt32(cmdKey) || modifiers == UInt32(cmdKey | shiftKey)) && !name.contains("F1") }

    init?(event: NSEvent) {
        let f = event.modifierFlags
        var m = 0, label = ""
        if f.contains(.control) { m |= controlKey; label += "⌃" }
        if f.contains(.option) { m |= optionKey; label += "⌥" }
        if f.contains(.shift) { m |= shiftKey; label += "⇧" }
        if f.contains(.command) { m |= cmdKey; label += "⌘" }
        let special = Self.names
        let code = Int(event.keyCode)
        let isFunction = special[code]?.hasPrefix("F") == true
        // A bare letter as a global shortcut would make it impossible to type that letter.
        guard isFunction || m & (controlKey | optionKey | cmdKey) != 0 else { return nil }
        self.init(keyCode: UInt32(code), modifiers: UInt32(m),
                  name: label + (label.isEmpty ? "" : " ") + (special[code] ?? event.charactersIgnoringModifiers?.uppercased() ?? "Key \(code)"))
    }
}

final class HotKeys {
    static let shared = HotKeys()
    /// With the key code, so that a hold can be told from a tap.
    var onPress: ((UInt32) -> Void)?
    var onRelease: (() -> Void)?
    private var refs: [EventHotKeyRef] = [], codes: [UInt32: UInt32] = [:]
    /// Whether the key is down right now, whatever happened to its events.
    static var isDown: (UInt32) -> Bool = {
        Int($0) == kVK_Function ? CGEventSource.flagsState(.combinedSessionState).contains(.maskSecondaryFn)
            // A key that RemoteKeys has taken only shows in the second one.
            : CGEventSource.keyState(.combinedSessionState, key: CGKeyCode($0)) || CGEventSource.keyState(.hidSystemState, key: CGKeyCode($0))
    }

    private init() {
        let spec = [kEventHotKeyPressed, kEventHotKeyReleased].map { EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0)) }
        InstallEventHandler(GetApplicationEventTarget(), { _, e, _ in
            if GetEventKind(e) == UInt32(kEventHotKeyReleased) { DispatchQueue.main.async { HotKeys.shared.onRelease?() }; return noErr }
            var id = EventHotKeyID()
            GetEventParameter(e, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            DispatchQueue.main.async { HotKeys.shared.onPress?(HotKeys.shared.codes[id.id] ?? .max) }
            return noErr
        }, 2, spec, nil, nil)
    }

    /// Returns the shortcuts macOS refused.
    func register(_ list: [Shortcut]) -> [Shortcut] {
        refs.forEach { UnregisterEventHotKey($0) }; refs = []; codes = [:]
        return list.enumerated().compactMap { i, s in
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x53505246, id: UInt32(i + 1))
            let r = RegisterEventHotKey(s.keyCode, s.modifiers, id, GetApplicationEventTarget(), 0, &ref)
            if r == noErr, let ref { refs.append(ref); codes[id.id] = s.keyCode; return nil }
            return s
        }
    }
}
