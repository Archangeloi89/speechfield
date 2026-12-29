import AppKit
import ApplicationServices

/// Lets a background window accept typed text without coming to the front.
/// Browsers drop keystrokes unless their window believes it is active. These window server
/// calls are undocumented, so everything degrades to "wait for the user" if they disappear.
enum BackgroundFocus {
    private struct PSN { var high: UInt32 = 0, low: UInt32 = 0 }
    private typealias Post = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt8>) -> Int32
    private typealias GetPSN = @convention(c) (pid_t, UnsafeMutableRawPointer) -> OSStatus
    private typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<UInt32>) -> Int32

    private static func symbol<T>(_ handle: UnsafeMutableRawPointer?, _ name: String, _ type: T.Type) -> T? {
        dlsym(handle, name).map { unsafeBitCast($0, to: type) }
    }
    private static let anywhere = UnsafeMutableRawPointer(bitPattern: -2)
    private static let post = symbol(dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY), "SLPSPostEventRecordTo", Post.self)
    private static let getPSN = symbol(anywhere, "GetProcessForPID", GetPSN.self)
    private static let getWindow = symbol(anywhere, "_AXUIElementGetWindow", GetWindow.self)

    /// The number under which the window server knows the window of `element`.
    static func windowNumber(_ element: AXUIElement) -> UInt32? {
        guard let getWindow, let w = FieldTarget.value(element, kAXWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        var n: UInt32 = 0
        return getWindow(w as! AXUIElement, &n) == 0 && n != 0 ? n : nil
    }

    /// Runs `body` while the window of `element` believes it is active. False: not possible.
    static func with(_ element: AXUIElement, pid: pid_t, again: Double? = nil, _ body: () -> Void) -> Bool {
        guard let post, let getPSN, let getWindow,
              let w = FieldTarget.value(element, kAXWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() else { return false }
        var window: UInt32 = 0, psn = PSN()
        guard getWindow(w as! AXUIElement, &window) == 0, window != 0, getPSN(pid, &psn) == noErr else { return false }
        func send(_ edit: (inout [UInt8]) -> Void) -> Bool {
            var r = [UInt8](repeating: 0, count: 0xf8)
            r[0x04] = 0xf8
            withUnsafeBytes(of: window.littleEndian) { for i in 0..<4 { r[0x3c + i] = $0[i] } }
            edit(&r)
            return post(&psn, &r) == 0
        }
        func active(_ on: Bool) -> Bool { send { $0[0x08] = 0x0d; $0[0x8a] = on ? 1 : 2 } }
        guard active(true) else { return false }
        for kind: UInt8 in [1, 2] {
            _ = send { r in r[0x08] = kind; r[0x3a] = 0x10; for i in 0x20..<0x30 { r[i] = 0xff } }
        }
        usleep(60_000)
        // Tests only: the window has to believe it for a whole dictation.
        if let again { let end = Date() + again; while Date() < end { usleep(400_000); _ = active(true) } }
        body()
        usleep(60_000)
        // If the user came back in the meantime, the window really is active now.
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != pid { _ = active(false) }
        return true
    }
}
