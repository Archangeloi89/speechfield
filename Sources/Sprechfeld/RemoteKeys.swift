import AppKit
import Carbon.HIToolbox
import IOKit

/// Buttons on a remote such as the Ulanzi Dial. They send ordinary keys (⌘C) or media keys (pause),
/// so only the device they come from tells them apart from the same keys on the keyboard.
final class RemoteKeys: @unchecked Sendable {
    static let shared = RemoteKeys()
    /// A button press: which key, and the remote's name.
    struct Press: Equatable { var media: Bool, code: Int64, modifiers: UInt32, device: String? }

    var onPress: (() -> Void)?
    private let lock = NSLock()
    private var wanted: Press?
    private var recorder: ((Press) -> Void)?
    private var tap: CFMachPort?
    private var devices: [UInt64: String?] = [:]      // tap thread only

    func listen(for p: Press?) { lock.withLock { wanted = p }; update() }
    func record(_ f: ((Press) -> Void)?) { lock.withLock { recorder = f }; update() }

    /// The tap only exists while there is something to listen for.
    private func update() {
        let needed = lock.withLock { wanted != nil || recorder != nil }
        if !needed { if let tap { CGEvent.tapEnable(tap: tap, enable: false) }; return }
        if let tap { CGEvent.tapEnable(tap: tap, enable: true); return }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << 14)     // 14: media keys
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                callback: { _, type, e, _ in RemoteKeys.shared.handle(type, e) ? nil : Unmanaged.passUnretained(e) }, userInfo: nil)
        guard let tap else { return }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        Thread.detachNewThread { CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes); CFRunLoopRun() }
    }

    /// True swallows the key.
    private func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap, lock.withLock({ wanted != nil || recorder != nil }) { CGEvent.tapEnable(tap: tap, enable: true) }; return false
        }
        let (want, record) = lock.withLock { (wanted, recorder) }
        var p: Press, down = true
        if type == .keyDown {
            let f = e.flags
            var m = 0
            if f.contains(.maskControl) { m |= controlKey }; if f.contains(.maskAlternate) { m |= optionKey }
            if f.contains(.maskShift) { m |= shiftKey }; if f.contains(.maskCommand) { m |= cmdKey }
            p = Press(media: false, code: e.getIntegerValueField(.keyboardEventKeycode), modifiers: UInt32(m), device: nil)
        } else {
            guard let n = NSEvent(cgEvent: e), n.type == .systemDefined, n.subtype.rawValue == 8 else { return false }
            down = (n.data1 >> 8) & 0xff == 0x0a
            p = Press(media: true, code: Int64(n.data1 >> 16), modifiers: 0, device: nil)
        }
        // The device is only looked up for the one key that matters.
        guard record != nil || (want.map { $0.media == p.media && $0.code == p.code && $0.modifiers == p.modifiers } ?? false) else { return false }
        p.device = remote(e)
        if let record {
            NSLog("Sprechfeld recorder: media %d code %lld device %@", p.media ? 1 : 0, p.code, p.device ?? "not a remote")
            guard p.media || p.device != nil else { return false }
            if down { DispatchQueue.main.async { record(p) } }
            return true
        }
        guard p == want else { return false }
        if down, type != .keyDown || e.getIntegerValueField(.keyboardEventAutorepeat) == 0 { DispatchQueue.main.async { self.onPress?() } }
        return true
    }

    // MARK: Which device

    private static let copyEvent: (@convention(c) (CGEvent) -> Unmanaged<CFTypeRef>?)? = symbol("CGEventCopyIOHIDEvent")
    private static let sender: (@convention(c) (CFTypeRef) -> UInt64)? = symbol("IOHIDEventGetSenderID")
    private static func symbol<T>(_ n: String) -> T? { dlsym(UnsafeMutableRawPointer(bitPattern: -2), n).map { unsafeBitCast($0, to: T.self) } }

    /// The remote's name, or nil for keyboards and anything unknown.
    private func remote(_ e: CGEvent) -> String? {
        guard let hid = Self.copyEvent?(e)?.takeRetainedValue(), let id = Self.sender?(hid), id != 0 else { return nil }
        if let known = devices[id] { return known }
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(id))
        guard s != 0 else { return nil }
        defer { IOObjectRelease(s) }
        let name = IORegistryEntrySearchCFProperty(s, kIOServicePlane, "Product" as CFString, nil, IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents)) as? String
        let found = name.flatMap { $0.localizedCaseInsensitiveContains("ulanzi") ? $0 : nil }
        devices[id] = .some(found)
        return found
    }
    static var isSupported: Bool { copyEvent != nil && sender != nil }
}
