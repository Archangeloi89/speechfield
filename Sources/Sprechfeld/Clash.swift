import AppKit
import Carbon.HIToolbox

/// What macOS itself does with a shortcut, read from this person's own settings, and where to turn it off.
enum Clash {
    struct Found { var text: String, settings: URL }
    private static func page(_ anchor: String) -> URL { URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?" + anchor)! }

    /// The best known shortcuts of macOS: its number in the settings, key and modifiers unless changed there, and what it does.
    private static let known: [(id: Int, key: Int, modifiers: Int, does: String)] = [
        (60, kVK_Space, controlKey, "switches the language"), (61, kVK_Space, controlKey | optionKey, "switches the language"),
        (64, kVK_Space, cmdKey, "opens Spotlight"), (65, kVK_Space, cmdKey | optionKey, "opens a Finder search"),
        (50, kVK_Space, cmdKey | controlKey, "opens the emoji picker"),
        (32, kVK_UpArrow, controlKey, "opens Mission Control"), (33, kVK_DownArrow, controlKey, "shows the windows of an app"),
        (79, kVK_LeftArrow, controlKey, "moves to the space on the left"), (81, kVK_RightArrow, controlKey, "moves to the space on the right"),
        (36, kVK_F11, 0, "shows the desktop"), (190, kVK_ANSI_Q, Shortcut.fnBit, "opens a Quick Note"),
        (196, kVK_ANSI_H, Shortcut.fnBit, "shows the desktop"), (197, kVK_ANSI_F, Shortcut.fnBit, "switches to full screen"),
        (210, kVK_ANSI_A, Shortcut.fnBit, "goes to the Dock"), (211, kVK_ANSI_C, Shortcut.fnBit, "opens Control Center"),
        (212, kVK_ANSI_N, Shortcut.fnBit, "opens Notification Center"), (213, kVK_ANSI_M, Shortcut.fnBit, "goes to the menu bar"),
        (-1, kVK_ANSI_E, Shortcut.fnBit, "opens the emoji picker"), (-1, kVK_ANSI_D, Shortcut.fnBit, "starts Apple’s dictation")]

    static func find(_ s: Shortcut,
                     fn: Int? = UserDefaults(suiteName: "com.apple.HIToolbox")?.object(forKey: "AppleFnUsageType") as? Int,
                     changed: [String: Any] = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys") ?? [:],
                     inUse: [(key: Int, modifiers: Int)] = inUse()) -> Found? {
        if s.isFn {
            let stop = " In macOS, set “Press 🌐 key to” to “Do Nothing”."
            switch fn {
            case 0: return nil
            case 1: return .init(text: "fn also switches the language." + stop, settings: page("Keyboard"))
            case 2: return .init(text: "fn also opens the emoji picker." + stop, settings: page("Keyboard"))
            case 3: return .init(text: "fn twice also starts Apple’s dictation." + stop, settings: page("Keyboard"))
            // Never chosen: what fn does then depends on the keyboard.
            default: return .init(text: "If macOS reacts to fn as well, set “Press 🌐 key to” to “Do Nothing”.", settings: page("Keyboard"))
            }
        }
        guard s.media != true, s.mouse != true, s.device == nil else { return nil }
        // macOS lists keys such as F11 and the arrows with fn, since they always carry it.
        func plain(_ key: Int, _ m: Int) -> Int { Shortcut.carriesFn(key) ? m & ~Shortcut.fnBit : m }
        let key = Int(s.keyCode), modifiers = Int(s.modifiers)
        // These two are missing in the list macOS gives out.
        let always = modifiers == Shortcut.fnBit && [kVK_ANSI_E, kVK_ANSI_D].contains(key)
        guard always || inUse.contains(where: { $0.key == key && plain(key, $0.modifiers) == modifiers }) else { return nil }
        let does = known.first { k in
            guard let own = ((changed["\(k.id)"] as? [String: Any])?["value"] as? [String: Any])?["parameters"] as? [Int], own.count == 3 else { return k.key == key && k.modifiers == modifiers }
            return own[1] == key && plain(key, carbon(own[2])) == modifiers
        }?.does
        // Speechfield takes a key with fn before macOS sees it.
        if modifiers & Shortcut.fnBit != 0 { return does.map { .init(text: "\(s.name) usually \($0) in macOS. Now it belongs to Speechfield.", settings: page("Shortcuts")) } }
        return .init(text: does.map { "\(s.name) also \($0). Turn that off in macOS under Keyboard Shortcuts." }
                        ?? "macOS uses \(s.name), too. Turn that off under Keyboard Shortcuts.", settings: page("Shortcuts"))
    }

    /// The settings note modifiers differently from the rest.
    private static func carbon(_ f: Int) -> Int {
        [(0x20000, shiftKey), (0x40000, controlKey), (0x80000, optionKey), (0x100000, cmdKey), (0x800000, Shortcut.fnBit)].reduce(0) { f & $1.0 != 0 ? $0 | $1.1 : $0 }
    }
    /// Every shortcut of macOS that is switched on right now.
    static func inUse() -> [(key: Int, modifiers: Int)] {
        var a: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&a) == noErr, let l = a?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return l.compactMap {
            guard ($0[kHISymbolicHotKeyEnabled as String] as? NSNumber)?.boolValue == true, let k = $0[kHISymbolicHotKeyCode as String] as? Int, let m = $0[kHISymbolicHotKeyModifiers as String] as? Int else { return nil }
            return (k, m)
        }
    }
}
