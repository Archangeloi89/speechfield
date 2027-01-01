import AppKit
import Carbon.HIToolbox
import IOKit.hid
import os

/// Mouse buttons, and buttons on a remote such as the Ulanzi Dial. They send ordinary keys (⌘C) or media keys (pause),
/// so only the device they come from tells them apart from the same keys on the keyboard.
final class RemoteKeys: @unchecked Sendable {
    static let shared = RemoteKeys()
    /// A button press: which key, and the remote's name.
    struct Press: Equatable { var media: Bool, code: Int64, modifiers: UInt32, device: String?, mouse = false }

    var onPress: (() -> Void)?
    /// fn was tapped or is being held, or another key went down together with it. With the key and the moment it went down.
    var onFn: ((UInt32, Date) -> Void)?
    /// Whether holding fn means something right now. Main thread.
    var fnHolds: () -> Bool = { false }
    private static let log = Logger(subsystem: "com.jirirose.sprechfeld", category: "remote")
    private let lock = NSLock()
    private var wanted: [Press] = []
    private var recorder: ((Press) -> Void)?
    private var tap: CFMachPort?
    private var devices: [UInt64: String?] = [:]      // tap thread only
    private var dialPressed = Date.distantPast        // tap thread only
    private var heldMedia: Int64?                     // tap thread only
    private var heldButton: Int64?                    // tap thread only
    private var fnDown: Date?                         // within the lock; nil once it has counted, or another key has joined

    func listen(for p: [Press]) { lock.withLock { wanted = p }; update() }
    func record(_ f: ((Press) -> Void)?) { lock.withLock { recorder = f }; update() }

    /// The tap only exists while there is something to listen for.
    private func update() {
        let needed = lock.withLock { !wanted.isEmpty || recorder != nil }
        if !needed { if let tap { CGEvent.tapEnable(tap: tap, enable: false) }; return }
        if let tap { CGEvent.tapEnable(tap: tap, enable: true); return }
        let types: [UInt32] = [10, 12, 14, 3, 4, 25, 26]      // keys, modifiers, media keys, right and other mouse buttons
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1)) }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
                                callback: { _, type, e, _ in RemoteKeys.shared.handle(type, e) ? nil : Unmanaged.passUnretained(e) }, userInfo: nil)
        guard let tap else { return }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        Thread.detachNewThread { [self] in CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode); watchDial(); CFRunLoopRun() }
    }

    /// fn belongs to many combinations, such as fn ←. It only counts alone, when it is let go again soon.
    private func fn(_ e: CGEvent) {
        let isFn = e.getIntegerValueField(.keyboardEventKeycode) == kVK_Function, down = e.flags.contains(.maskSecondaryFn)
        let alone = e.flags.isDisjoint(with: [.maskControl, .maskAlternate, .maskShift, .maskCommand])
        guard isFn, alone else { return lock.withLock { fnDown = nil } }
        guard down else { return fnCounts(nil) }
        let now = Date()
        lock.withLock { fnDown = now }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if self.fnHolds() { self.fnCounts(now) } }
    }
    private func fnCounts(_ moment: Date?) {
        let (since, record, isWanted) = lock.withLock { () -> (Date?, ((Press) -> Void)?, Bool) in
            guard let d = fnDown, moment == nil || moment == d else { return (nil, nil, false) }
            fnDown = nil
            guard d.timeIntervalSinceNow > -1 else { return (nil, nil, false) }
            return (d, recorder, wanted.contains { $0.code == kVK_Function && !$0.media && !$0.mouse })
        }
        guard let since else { return }
        if let record { Self.onMain { record(Press(media: false, code: Int64(kVK_Function), modifiers: 0, device: nil)) } }
        else if isWanted { Self.onMain { self.onFn?(UInt32(kVK_Function), since) } }
    }

    /// True swallows the key. Tests call it directly.
    func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap, lock.withLock({ !wanted.isEmpty || recorder != nil }) { CGEvent.tapEnable(tap: tap, enable: true) }; return false
        }
        if type == .flagsChanged { fn(e); return false }
        // 🌐 reports itself as a key of its own, too.
        if type != .keyDown || e.getIntegerValueField(.keyboardEventKeycode) != 179 { lock.withLock { fnDown = nil } }
        let (want, record) = lock.withLock { (wanted, recorder) }
        var p: Press, down = true
        if type == .keyDown {
            let f = e.flags
            var m = 0
            if f.contains(.maskControl) { m |= controlKey }; if f.contains(.maskAlternate) { m |= optionKey }
            if f.contains(.maskShift) { m |= shiftKey }; if f.contains(.maskCommand) { m |= cmdKey }
            let key = Int(e.getIntegerValueField(.keyboardEventKeycode))
            if f.contains(.maskSecondaryFn), !Shortcut.carriesFn(key) { m |= Shortcut.fnBit }
            p = Press(media: false, code: Int64(key), modifiers: UInt32(m), device: nil)
        } else if type.rawValue != 14 {
            let button = e.getIntegerValueField(.mouseEventButtonNumber)
            // The release belongs to a press that was taken.
            if type == .rightMouseUp || type == .otherMouseUp { defer { if heldButton == button { heldButton = nil } }; return heldButton == button }
            p = Press(media: false, code: button, modifiers: 0, device: nil, mouse: true)
        } else {
            guard let n = NSEvent(cgEvent: e), n.type == .systemDefined, n.subtype.rawValue == 8 else { return false }
            down = (n.data1 >> 8) & 0xff == 0x0a
            p = Press(media: true, code: Int64(n.data1 >> 16), modifiers: 0, device: nil)
            // The release belongs to a press that was taken.
            if !down, heldMedia == p.code { heldMedia = nil; return true }
            guard down else { return false }
        }
        // The device is only looked up for the one key that matters.
        guard record != nil || want.contains(where: { $0.media == p.media && $0.mouse == p.mouse && $0.code == p.code && $0.modifiers == p.modifiers }) else { return false }
        let withFn = p.modifiers & UInt32(Shortcut.fnBit) != 0
        p.device = withFn ? nil : p.media ? (dialJustPressed() ? Self.dialName : nil) : remote(e)
        if let record {
            Self.log.notice("recorder: media \(p.media) mouse \(p.mouse) code \(p.media || p.mouse || p.device != nil ? p.code : -1) device \(p.device ?? "unknown", privacy: .public)")
            // An ordinary right click stays a right click.
            guard p.media || p.device != nil || withFn || (p.mouse && p.code >= 2) else { return false }
            if p.media { heldMedia = p.code }; if p.mouse { heldButton = p.code }
            Self.onMain { record(p) }
            return true
        }
        // A button recorded without a device counts from any device.
        guard want.contains(where: { var w = $0; if w.device == nil { w.device = p.device }; return w == p }) else { return false }
        if p.media { heldMedia = p.code }; if p.mouse { heldButton = p.code }
        if type != .keyDown || e.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            let now = Date()
            Self.onMain { if withFn { self.onFn?(UInt32(p.code), now) } else { self.onPress?() } }
        }
        return true
    }

    /// The recorder's window runs inside a main queue block, which holds up everything else on that queue.
    private static func onMain(_ f: @escaping () -> Void) {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue, f); CFRunLoopWakeUp(CFRunLoopGetMain())
    }

    // MARK: Which device

    /// macOS passes media keys on without their device, so the dial's own report of the press tells them apart.
    private static let dialName = "Ulanzi Dial", dialMode = CFRunLoopMode("sprechfeld.dial" as CFString)
    private let dial = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private func watchDial() {
        IOHIDManagerSetDeviceMatching(dial, [kIOHIDVendorIDKey: 0xfff1, kIOHIDProductIDKey: 0x82] as CFDictionary)
        IOHIDManagerSetInputValueMatching(dial, [kIOHIDElementUsagePageKey: kHIDPage_Consumer] as CFDictionary)
        IOHIDManagerRegisterInputValueCallback(dial, { _, _, _, v in
            if IOHIDValueGetIntegerValue(v) != 0 { RemoteKeys.shared.dialPressed = Date() }
        }, nil)
        // It may be scheduled only once, so its own mode joins the common ones.
        CFRunLoopAddCommonMode(CFRunLoopGetCurrent(), Self.dialMode)
        IOHIDManagerScheduleWithRunLoop(dial, CFRunLoopGetCurrent(), CFRunLoopMode.commonModes.rawValue)
        let r = IOHIDManagerOpen(dial, IOOptionBits(kIOHIDOptionsTypeNone))
        Self.log.notice("dial open \(r), access \(IOHIDCheckAccess(kIOHIDRequestTypeListenEvent).rawValue)")
    }
    private func dialJustPressed() -> Bool {
        func recent() -> Bool { Date().timeIntervalSince(dialPressed) < 0.25 }
        // The two reports travel separately; give the dial's a moment.
        if !recent() { CFRunLoopRunInMode(Self.dialMode, 0.04, true) }
        return recent()
    }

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
