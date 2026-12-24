import AppKit
import Carbon.HIToolbox

struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    var modifiers: UInt32
    var name: String
    static let optionSpace = Shortcut(keyCode: UInt32(kVK_Space), modifiers: UInt32(optionKey), name: "⌥ Space")

    init(keyCode: UInt32, modifiers: UInt32, name: String) { self.keyCode = keyCode; self.modifiers = modifiers; self.name = name }

    init?(event: NSEvent) {
        let f = event.modifierFlags
        var m = 0, label = ""
        if f.contains(.control) { m |= controlKey; label += "⌃" }
        if f.contains(.option) { m |= optionKey; label += "⌥" }
        if f.contains(.shift) { m |= shiftKey; label += "⇧" }
        if f.contains(.command) { m |= cmdKey; label += "⌘" }
        let special: [Int: String] = [
            kVK_Space: "Space", kVK_Return: "Return", kVK_Escape: "Esc", kVK_Tab: "Tab", kVK_Delete: "Delete",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
            kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13", kVK_F14: "F14",
            kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓"]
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
    var onPress: (() -> Void)?
    private var refs: [EventHotKeyRef] = []

    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { HotKeys.shared.onPress?() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    /// Returns the shortcuts macOS refused.
    func register(_ list: [Shortcut]) -> [Shortcut] {
        refs.forEach { UnregisterEventHotKey($0) }; refs = []
        return list.enumerated().compactMap { i, s in
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x53505246, id: UInt32(i + 1))
            let r = RegisterEventHotKey(s.keyCode, s.modifiers, id, GetApplicationEventTarget(), 0, &ref)
            if r == noErr, let ref { refs.append(ref); return nil }
            return s
        }
    }
}
