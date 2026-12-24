import AppKit
import ApplicationServices

/// One particular text field in one particular app, kept while the user works elsewhere.
final class FieldTarget {
    let element: AXUIElement
    let pid: pid_t
    let appName: String
    private var backgroundBlocked = false
    private var prefersTyping = false
    private(set) var lastMethod = ""

    private init(element: AXUIElement, pid: pid_t) {
        self.element = element; self.pid = pid
        appName = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "App"
    }

    // MARK: Finding the field

    static func value(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    static func focused(in pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        // Electron apps only expose their text fields after this request.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        guard let v = value(app, kAXFocusedUIElementAttribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return (v as! AXUIElement)
    }

    /// Browsers build the list of their text fields only once an assistive app asks for it,
    /// and need two or three seconds to do so. Callers look again shortly after.
    /// Asking again too early starts the browser over, and the field would never appear.
    private static func wake(_ pid: pid_t) {
        lock.lock(); defer { lock.unlock() }
        if let t = asked[pid], Date().timeIntervalSince(t) < 6 { return }
        asked[pid] = Date()
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var asked: [pid_t: Date] = [:]

    enum Finding { case field(FieldTarget), password, none }

    static func current(pid wanted: pid_t? = nil) -> Finding {
        guard let pid = wanted ?? NSWorkspace.shared.frontmostApplication?.processIdentifier,
              pid != getpid() else { return .none }
        guard let e = focused(in: pid) else { wake(pid); return .none }
        if value(e, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole { return .password }
        let role = value(e, kAXRoleAttribute) as? String ?? ""
        var settable = DarwinBoolean(false)
        AXUIElementIsAttributeSettable(e, kAXSelectedTextAttribute as CFString, &settable)
        let textRoles = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole]
        guard textRoles.contains(role) || settable.boolValue else { wake(pid); return .none }
        AXUIElementSetMessagingTimeout(e, 1)
        return .field(FieldTarget(element: e, pid: pid))
    }

    var stillExists: Bool {
        var v: CFTypeRef?
        let r = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &v)
        return r != .invalidUIElement && NSRunningApplication(processIdentifier: pid)?.isTerminated == false
    }

    var isFocusedInItsApp: Bool { Self.focused(in: pid).map { CFEqual($0, element) } ?? false }
    private var isFrontmost: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }
    var text: String? { Self.value(element, kAXValueAttribute) as? String }

    /// Whether a space belongs before the first dictated word.
    var needsLeadingSpace: Bool {
        guard let v = Self.value(element, kAXSelectedTextRangeAttribute), CFGetTypeID(v) == AXValueGetTypeID(),
              let s = text as NSString? else { return false }
        var r = CFRange()
        guard AXValueGetValue(v as! AXValue, .cfRange, &r), r.location > 0, r.location <= s.length else { return false }
        return !s.substring(with: NSRange(location: r.location - 1, length: 1))
            .unicodeScalars.allSatisfy { CharacterSet.whitespacesAndNewlines.contains($0) || "([{\"„“".unicodeScalars.contains($0) }
    }

    // MARK: Writing

    /// False means nothing was written and the text should wait for the user's return.
    func insert(_ s: String) -> Bool {
        if isFrontmost {
            if isFocusedInItsApp { type(s); lastMethod = "typed"; return true }
            return !backgroundBlocked && insertThroughAccessibility(s)
        }
        if backgroundBlocked { return false }
        if !prefersTyping, insertThroughAccessibility(s) { return true }
        // Typing goes to whatever field that app has focused, so it must still be ours,
        // and the result must be visible, otherwise it is never tried again.
        guard isFocusedInItsApp else { return false }
        if let before = text, BackgroundFocus.with(element, pid: pid, { type(s) }), changed(from: before, by: s) {
            lastMethod = "typed in background"; prefersTyping = true; return true
        }
        backgroundBlocked = true
        return false
    }

    /// Return, typed after everything written before it.
    func pressReturn() {
        let press = { [self] in
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: 36, keyDown: down) else { continue }
                e.flags = []; e.setIntegerValueField(.eventSourceUserData, value: ReturnKey.ownEvent); e.postToPid(pid)
            }
        }
        if isFrontmost { press() } else { _ = BackgroundFocus.with(element, pid: pid, press) }
    }

    private func insertThroughAccessibility(_ s: String) -> Bool {
        guard let before = text else { return false }
        guard AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, s as CFString) == .success,
              changed(from: before, by: s) else { return false }
        lastMethod = "accessibility"
        return true
    }

    private func changed(from before: String, by s: String) -> Bool {
        for _ in 0..<16 {
            if let now = text, now != before { return true }
            usleep(25_000)
        }
        return false
    }

    private func type(_ s: String) {
        let source = CGEventSource(stateID: .privateState)
        var units = Array(s.utf16)[...]
        while !units.isEmpty {
            var n = min(20, units.count)
            if n < units.count, UTF16.isLeadSurrogate(units[units.startIndex + n - 1]) { n -= 1 }
            let chunk = Array(units.prefix(n)); units = units.dropFirst(n)
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { continue }
                e.flags = []
                e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                e.postToPid(pid)
            }
            usleep(4_000)
        }
    }
}
