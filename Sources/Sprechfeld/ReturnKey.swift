import AppKit

/// Holds back Return in the app being dictated into, just long enough to write the last words and full stop.
/// Exists only while a dictation runs and lives on its own thread so typing never lags. Of other keys it only notes when one
/// that changes text was pressed, never which one.
final class ReturnKey: @unchecked Sendable {
    static let ownEvent: Int64 = 0x5350_4648
    private static let noted = NSLock()
    nonisolated(unsafe) private static var _typed = Date.distantPast
    /// When the user last typed, deleted, cut or pasted something, however that key was made: by a keyboard, a mouse or a remote.
    static var typed: Date { get { noted.withLock { _typed } } set { noted.withLock { _typed = newValue } } }
    private static func note(_ e: CGEvent) {
        let key = e.getIntegerValueField(.keyboardEventKeycode), command = e.flags.contains(.maskCommand)
        // Return may have sent the message, ⌘ with most keys leads somewhere else. ⌘ with X, V, Z and the delete keys changes the text.
        guard ![36, 76].contains(key), !e.flags.contains(.maskControl), !command || [7, 9, 6, 51, 117].contains(key),
              e.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()) else { return }
        typed = Date()
    }
    private let lock = NSLock()
    private var _pid: pid_t?
    /// The app whose Return belongs to the dictation.
    var pid: pid_t? { get { lock.withLock { _pid } } set { lock.withLock { _pid = newValue } } }
    private let keys: Set<Int64>
    private let onPress: (CGEventFlags) -> Void
    private var tap: CFMachPort?
    private var loop: CFRunLoop?

    init(keys: Set<Int64> = [36, 76], onPress: @escaping (CGEventFlags) -> Void) { self.keys = keys; self.onPress = onPress }

    /// False when macOS does not allow it; Return then simply works as usual.
    func start() -> Bool {
        let me = Unmanaged.passUnretained(self).toOpaque()
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: 1 << CGEventType.keyDown.rawValue, callback: { _, type, event, me in
            Unmanaged<ReturnKey>.fromOpaque(me!).takeUnretainedValue().handle(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: me)
        guard let tap else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        let ready = DispatchSemaphore(value: 0)
        Thread.detachNewThread { [self] in     // keeps self alive while the tap exists
            loop = CFRunLoopGetCurrent(); CFRunLoopAddSource(loop, source, .commonModes); ready.signal()
            while CFMachPortIsValid(tap) { CFRunLoopRunInMode(.defaultMode, 3600, false) }
            withExtendedLifetime(self) {}
        }
        ready.wait()
        return true
    }
    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap); if let loop { CFRunLoopStop(loop) }
        self.tap = nil
    }

    /// True swallows the key.
    private func handle(_ type: CGEventType, _ e: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { if let tap { CGEvent.tapEnable(tap: tap, enable: true) }; return false }
        Self.note(e)
        guard keys.contains(e.getIntegerValueField(.keyboardEventKeycode)),
              e.getIntegerValueField(.eventSourceUserData) != Self.ownEvent,
              // ⇧ and ⌥ make a new line in chat apps, ⌘ often sends.
              !e.flags.contains(.maskControl),
              let pid, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        if e.getIntegerValueField(.keyboardEventAutorepeat) == 0 { onPress(e.flags.intersection([.maskShift, .maskAlternate, .maskCommand])) }
        return true
    }
}
