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
    var piece: AXUIElement?                   // the outline's queue only

    /// Word shows assistive apps its page, but neither the text nor a text field. What is typed there cannot be read back.
    private let isPage: Bool

    private init(element: AXUIElement, pid: pid_t, isPage: Bool = false) {
        self.element = element; self.pid = pid; self.isPage = isPage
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
        let (last, times) = asked[pid] ?? (.distantPast, 0)
        // A large page on a busy Mac can need longer, so every further request waits twice as long.
        guard Date().timeIntervalSince(last) > 6 * pow(2, Double(min(times, 4)) - 1) else { return }
        asked[pid] = (Date(), times + 1)
        AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid), "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var asked: [pid_t: (Date, Int)] = [:]

    /// Electron apps, such as Claude, are asked as soon as they come to the front, so that their field is known before the first dictation.
    static func prepare(_ app: NSRunningApplication) {
        guard let b = app.bundleURL, FileManager.default.fileExists(atPath: b.appendingPathComponent("Contents/Frameworks/Electron Framework.framework").path) else { return }
        let pid = app.processIdentifier
        DispatchQueue.global(qos: .utility).async { if case .none = current(pid: pid) {} }
    }

    enum Finding { case field(FieldTarget), password, none }

    /// The app in front; tests name one of their own.
    static var front: pid_t? { testFront ?? NSWorkspace.shared.frontmostApplication?.processIdentifier }
    static var testFront: pid_t?
    static func current(pid wanted: pid_t? = nil) -> Finding {
        guard let pid = wanted ?? front,
              pid != getpid() else { return .none }
        guard var e = focused(in: pid) else { wake(pid); return .none }
        if let owner = field(of: e, in: pid) { e = owner }
        if value(e, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole { return .password }
        let role = value(e, kAXRoleAttribute) as? String ?? ""
        var settable = DarwinBoolean(false)
        AXUIElementIsAttributeSettable(e, kAXSelectedTextAttribute as CFString, &settable)
        guard textRoles.contains(role) || settable.boolValue else {
            if let page = page(in: pid) { return .field(FieldTarget(element: page, pid: pid, isPage: true)) }
            wake(pid); return .none
        }
        AXUIElementSetMessagingTimeout(e, 1)
        return .field(FieldTarget(element: e, pid: pid))
    }

    /// Which field this is, also after the app has built it anew: the same kind of field on the same page. Claude shows its
    /// conversation in the page's address. Nil where an app says too little to be sure.
    private(set) lazy var place: String? = placeNow
    var placeNow: String? {
        func text(_ e: AXUIElement, _ n: String) -> String { (Self.value(e, n) as? String) ?? (Self.value(e, n) as? [String])?.joined(separator: " ") ?? "" }
        let kind = [kAXRoleAttribute, "AXDOMIdentifier", kAXDescriptionAttribute, kAXTitleAttribute].map { text(element, $0) }
        var e = element
        for _ in 0..<60 {
            guard let p = Self.value(e, kAXParentAttribute), CFGetTypeID(p) == AXUIElementGetTypeID() else { return nil }
            e = (p as! AXUIElement)
            guard text(e, kAXRoleAttribute) == "AXWebArea" else { continue }
            guard let u = Self.value(e, kAXURLAttribute) as? URL else { return nil }
            return (kind + [u.host ?? "", u.path]).joined(separator: "|")
        }
        return nil
    }

    static let textRoles = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole]

    /// The page of the document window in front, in Word.
    private static func page(in pid: pid_t) -> AXUIElement? {
        guard NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == "com.microsoft.Word",
              let w = value(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() else { return nil }
        var level = [w as! AXUIElement]
        for _ in 0..<12 where !level.isEmpty {
            if let page = level.first(where: { value($0, kAXRoleAttribute) as? String == kAXLayoutAreaRole }) {
                AXUIElementSetMessagingTimeout(page, 1); return page
            }
            // The ribbon and the toolbar are large and never contain the page.
            level = level.filter { ![kAXTabGroupRole, kAXToolbarRole].contains(value($0, kAXRoleAttribute) as? String ?? "") }
                .flatMap { value($0, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
        }
        return nil
    }

    var stillExists: Bool {
        var v: CFTypeRef?
        let r = AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &v)
        return r != .invalidUIElement && NSRunningApplication(processIdentifier: pid)?.isTerminated == false
    }

    /// Whether the cursor of that app is in a menu or a dialog right now.
    static func isInMenu(_ pid: pid_t) -> Bool {
        var e = focused(in: pid)
        for _ in 0..<12 {
            guard let x = e else { return false }
            if [kAXMenuRole, kAXMenuItemRole, kAXListRole, kAXPopoverRole, kAXSheetRole].contains(value(x, kAXRoleAttribute) as? String ?? "")
                || ["AXApplicationDialog", "AXApplicationAlertDialog", kAXDialogSubrole].contains(value(x, kAXSubroleAttribute) as? String ?? "") { return true }
            guard let p = value(x, kAXParentAttribute), CFGetTypeID(p) == AXUIElementGetTypeID() else { return false }
            e = (p as! AXUIElement)
        }
        return false
    }

    var isFocusedInItsApp: Bool {
        guard let f = Self.focused(in: pid) else { return false }
        if isPage { return !Self.textRoles.contains(Self.value(f, kAXRoleAttribute) as? String ?? "") && Self.page(in: pid).map { CFEqual($0, element) } ?? false }
        return CFEqual(f, element) || Self.suggests(f, for: element)
    }
    /// While a search field shows suggestions, browsers report one of them as focused. The cursor is still in the field.
    private static func suggests(_ f: AXUIElement, for field: AXUIElement) -> Bool {
        guard textRoles.contains(value(field, kAXRoleAttribute) as? String ?? ""), let list = list(around: f) else { return false }
        let linked = ["AXLinkedUIElements", "AXOwns"].flatMap { value(field, $0) as? [AXUIElement] ?? [] }
        return linked.contains { CFEqual($0, list) || CFEqual($0, f) } || value(field, "AXExpanded") as? Bool == true
    }
    private static func list(around f: AXUIElement) -> AXUIElement? {
        guard !textRoles.contains(value(f, kAXRoleAttribute) as? String ?? "") else { return nil }
        var e = f
        for _ in 0..<5 {
            if value(e, kAXRoleAttribute) as? String == kAXListRole { return e }
            guard let p = value(e, kAXParentAttribute), CFGetTypeID(p) == AXUIElementGetTypeID() else { return nil }
            e = (p as! AXUIElement)
        }
        return nil
    }
    /// The search field whose suggestion is reported as focused.
    private static func field(of suggestion: AXUIElement, in pid: pid_t) -> AXUIElement? {
        guard list(around: suggestion) != nil, var top = value(suggestion, kAXParentAttribute).map({ $0 as! AXUIElement }) else { return nil }
        for _ in 0..<60 { if value(top, kAXRoleAttribute) as? String == "AXWebArea" { break }; guard let p = value(top, kAXParentAttribute) else { break }; top = p as! AXUIElement }
        var level = [top], seen = 0
        while !level.isEmpty, seen < 3000 {
            if let e = level.first(where: { suggests(suggestion, for: $0) }) { return e }
            seen += level.count; level = level.flatMap { value($0, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
        }
        return nil
    }
    /// Claude and others report no focus at all, or a button, once the user has left for another app. Our field is still there
    /// and nobody types in that app, so it may have the cursor back. Never while another text field or a menu has it.
    private var isIdleInItsApp: Bool {
        guard !isPage, stillExists else { return false }
        guard let f = Self.focused(in: pid) else { return true }
        return !Self.textRoles.contains(Self.value(f, kAXRoleAttribute) as? String ?? "") && !Self.isInMenu(pid)
    }
    /// Only true once the app confirms it.
    private func takeFocus() -> Bool {
        if isFocusedInItsApp { return true }
        guard AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else { return false }
        for _ in 0..<12 {
            if isFocusedInItsApp { return true }
            usleep(25_000)
        }
        return false
    }
    /// Moves the cursor by one character and back. A window that is out of sight does not carry that out.
    private func answers() -> Bool {
        guard isFocusedInItsApp else { return isIdleInItsApp && takeFocus() }
        guard let at = home ?? cursor else { return false }
        // Nothing to move in an empty field: then it only has to be on screen.
        guard at.location > 0 || at.length > 0 else {
            let info = BackgroundFocus.windowNumber(element).flatMap { CGWindowListCopyWindowInfo([.optionIncludingWindow], $0) as? [[String: Any]] }?.first
            return info?[kCGWindowIsOnscreen as String] as? Bool == true
        }
        let near = CFRange(location: max(0, at.location - 1), length: 0)
        guard setCursor(near) else { _ = setCursor(at); return false }
        // Requests from before may still arrive, so the cursor has to stay where it belongs.
        for _ in 0..<5 {
            guard setCursor(at) else { return false }
            usleep(200_000)
            if let c = cursor, c.location == at.location, c.length == at.length { return true }
        }
        return false
    }
    /// What was added to the text at the place where we wrote, if nothing else changed.
    private func scrap(since before: String) -> CFRange? {
        guard let at = home, at.length == 0, let now = text as NSString? else { return nil }
        let old = before as NSString, n = now.length - old.length
        guard n > 0, n < 200, at.location <= old.length,
              now.replacingCharacters(in: NSRange(location: at.location, length: n), with: "") == before else { return nil }
        return CFRange(location: at.location, length: n)
    }
    private var cursor: CFRange? {
        guard let v = Self.value(element, kAXSelectedTextRangeAttribute), CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var r = CFRange(); return AXValueGetValue(v as! AXValue, .cfRange, &r) ? r : nil
    }
    private func setCursor(_ r: CFRange) -> Bool {
        var r = r
        guard let v = AXValueCreate(.cfRange, &r), AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, v) == .success else { return false }
        for _ in 0..<12 {
            if let c = cursor, c.location == r.location, c.length == r.length { return true }
            usleep(25_000)
        }
        return false
    }
    private var isFrontmost: Bool { Self.front == pid }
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
        // A browser whose window is out of sight may take a word and show it only later. Then it must not be written twice.
        if let u = unsure, isFrontmost, !changed(from: u.before, by: u.word) { unsure = nil; backgroundBlocked = false }
        if let u = unsure, let now = text, now != u.before, now.contains(u.word) { arrived = u.word; unsure = nil; backgroundBlocked = false; prefersTyping = true }
        if backgroundBlocked, let u = unsure, !isFrontmost, prefersTyping || retries < 4, Date().timeIntervalSince(missed) > min(5, 1.2 * Double(retries + 1)) {
            retries += 1; missed = Date()
            // The field answers, yet the word is not there: it was lost, so it may be written again.
            // No answer: the window is out of sight and the word may still show up. Then it waits for the user.
            var answers = false
            if isFocusedInItsApp || isIdleInItsApp, BackgroundFocus.with(element, pid: pid, { answers = self.answers() }), answers {
                if text == u.before { unsure = nil; backgroundBlocked = false }
                // Only a scrap of it arrived while the window was coming back. It is selected, so that the whole word replaces it.
                else if let scrap = scrap(since: u.before), setCursor(scrap) { unsure = nil; backgroundBlocked = false }
            }
        }
        guard !arrived.isEmpty else { return write(s) }
        let all = s.drop { $0 == " " }
        guard all.hasPrefix(arrived) else { arrived = ""; return write(s) }
        let rest = String(all.dropFirst(arrived.count))
        guard rest.isEmpty || write(rest) else { return false }
        arrived = ""; return true
    }
    private var unsure: (before: String, word: String)?, arrived = "", missed = Date.distantPast, retries = 0, home: CFRange?

    private func write(_ s: String) -> Bool {
        if isFrontmost {
            if isFocusedInItsApp { type(s); lastMethod = "typed"; return true }
            return !backgroundBlocked && insertThroughAccessibility(s)
        }
        if backgroundBlocked { return false }
        if !prefersTyping, insertThroughAccessibility(s) { return true }
        // Typing goes to whatever field that app has focused, so it must still be ours,
        // and the result must be visible, otherwise it is never tried again.
        let focused = isFocusedInItsApp
        guard focused || isIdleInItsApp else { return false }
        if isPage, BackgroundFocus.with(element, pid: pid, { type(s); usleep(UInt32(min(s.utf16.count * 2_000, 1_500_000))) }) { lastMethod = "typed in background"; return true }
        var ready = false
        let place = cursor
        if let before = text, BackgroundFocus.with(element, pid: pid, {
            // Asked again right before typing: the user may just have clicked into another field.
            ready = isFocusedInItsApp || (isIdleInItsApp && takeFocus())
            if ready { typeUntilThere(s, after: before) }
        }) {
            guard ready else { return false }
            if changed(from: before, by: s) { lastMethod = "typed in background"; prefersTyping = true; retries = 0; return true }
            missed = Date(); home = place; unsure = (before, arrived + s.drop { arrived.isEmpty && $0 == " " })
        }
        backgroundBlocked = true
        return false
    }

    // MARK: Words that may still change

    enum Correction { case done, later, no }
    /// Unfinished words are only shown where they can be read back, in the field with the cursor, while the user's hands are still.
    var takesGuesses: Bool { !isPage && !backgroundBlocked && isFrontmost && Self.handsAreStill && isFocusedInItsApp }
    /// A click takes a moment to arrive in the other app, and marking text takes as long as the button is down. Whatever is written
    /// or corrected meanwhile may hit the marked text.
    static var mouseIsStill: Bool {
        func since(_ t: CGEventType) -> Double { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: t) }
        return testFront != nil || !CGEventSource.buttonState(.hidSystemState, button: .left) && since(.leftMouseDown) > 0.5 && since(.leftMouseUp) > 0.3
    }
    private static var handsAreStill: Bool {
        testFront != nil || CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) > 0.8 && CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDown) > 0.5
    }
    /// Exactly these words stand right before the cursor, and nothing is selected.
    func ends(with s: String, within seconds: Double = 0.4) -> Bool {
        let n = s.utf16.count, until = Date().addingTimeInterval(seconds)
        repeat {
            if let c = cursor, c.length == 0 || isCompletion(c), c.location >= n {
                var r = CFRange(location: c.location - n, length: n), v: CFTypeRef?
                if AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, AXValueCreate(.cfRange, &r)!, &v) == .success,
                   let now = v as? String, Self.alike(now) == Self.alike(s) { return true }
            }
            usleep(10_000)
        } while Date() < until
        return false
    }
    /// Address bars propose the rest of what is typed, and select it. It goes away with the next key.
    private func isCompletion(_ c: CFRange) -> Bool {
        c.length > 0 && c.location > 0 && Self.value(element, kAXRoleAttribute) as? String != kAXTextAreaRole && c.location + c.length == text?.utf16.count
    }
    /// The user has marked text, which the next word will replace: what stays in the field then.
    var besidesMarked: String? {
        guard let c = cursor, c.length > 0, !isCompletion(c), let all = text as NSString?, c.location >= 0, c.location + c.length <= all.length else { return nil }
        return all.replacingCharacters(in: NSRange(location: c.location, length: c.length), with: "")
    }
    /// A click went into the middle of these words while they were being written. They go on at their end.
    /// `alone`: nothing else is in the field.
    func goBehind(_ words: String, alone: Bool) -> Bool {
        guard !isPage, let c = cursor, c.length == 0, let all = text else { return false }
        let now = Self.alike(all) as NSString, mine = Self.alike(words).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !mine.isEmpty, !alone || (now as String).trimmingCharacters(in: .whitespacesAndNewlines) == mine, !ends(with: mine, within: 0) else { return false }
        let r = now.range(of: mine, options: .backwards)
        guard r.location != NSNotFound else { return false }
        let start = r.location - (countsBreaks(now, at: c) ? 0 : Self.breaks(now, before: r.location)), end = start + r.length
        guard c.location >= start, c.location < end else { return false }
        if setCursor(CFRange(location: end, length: 0)), ends(with: mine, within: 0.2) { return true }
        _ = setCursor(c); return false
    }
    /// Chrome shows a line break between two paragraphs, but does not count it when it says where the cursor is.
    private static func breaks(_ s: NSString, before end: Int) -> Int { s.substring(to: min(end, s.length)).utf16.count { $0 == 10 } }
    private func countsBreaks(_ all: NSString, at c: CFRange) -> Bool {
        let n = min(12, c.location)
        var r = CFRange(location: c.location - n, length: n), v: CFTypeRef?
        guard n > 0, c.location <= all.length, AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, AXValueCreate(.cfRange, &r)!, &v) == .success, let there = v as? String else { return true }
        func bare(_ s: String) -> String { Self.alike(s).filter { !$0.isNewline } }
        return bare(all.substring(with: NSRange(location: r.location, length: n))) == bare(there)
    }
    /// Takes dictated words out again, after the dictation has moved elsewhere. Only if they stand there exactly as they were written,
    /// and only if that disturbs nobody. `space`: one was put before them. Nil: done, otherwise why they stay.
    func takeOut(_ words: String, space: Bool) -> String? {
        guard !isPage, stillExists, let all = text as NSString? else { return "the field is gone or shows no text" }
        // The app or the user may have put new lines between them.
        let parts = Self.alike(words).split(whereSeparator: \.isWhitespace).map { NSRegularExpression.escapedPattern(for: String($0)) }
        guard !parts.isEmpty, let look = try? NSRegularExpression(pattern: (space ? "\\s?" : "") + parts.joined(separator: "\\s+")) else { return "no words" }
        let found = look.matches(in: Self.alike(all as String), range: NSRange(location: 0, length: all.length)).map(\.range)
        let here = cursor, r = found.count == 1 ? found.first : found.first { $0.location + $0.length == here?.location }
        guard let r else { return found.isEmpty ? "the words have been changed" : "the words are there more than once" }
        let rest = Self.squeezed(all.replacingCharacters(in: r, with: ""))
        // What really got marked decides, as web fields count places in their own way.
        func select(_ r: NSRange) -> Bool {
            let ours = all.substring(with: r), n = Self.breaks(all, before: r.location), inside = Self.breaks(all, before: r.location + r.length) - n
            var tries = [CFRange(location: r.location, length: r.length)], k = 0
            if n + inside > 0 { tries.append(CFRange(location: r.location - n, length: r.length - inside)) }
            while k < tries.count, k < 4 {
                var want = tries[k], marked = ""; k += 1
                guard let v = AXValueCreate(.cfRange, &want), AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, v) == .success else { return false }
                for _ in 0..<12 {
                    marked = Self.value(element, kAXSelectedTextAttribute) as? String ?? ""
                    if Self.squeezed(marked) == Self.squeezed(ours) { return true }
                    usleep(25_000)
                }
                let part = (Self.alike(all as String) as NSString).range(of: Self.alike(marked))
                if k == tries.count, !marked.isEmpty, part.location != NSNotFound, part.location != r.location { tries.append(CFRange(location: want.location + r.location - part.location, length: want.length)) }
            }
            return false
        }
        func isOut(_ tries: Int) -> Bool { for _ in 0..<tries { if let now = text, Self.squeezed(now) == rest { return true }; usleep(25_000) }; return false }
        func giveUp(_ why: String) -> String { if let here { _ = setCursor(here) }; return why }
        // Browsers and Electron apps only take keys, and marking text there moves the cursor of the whole window.
        guard placeNow != nil else {
            guard select(r), AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, "" as CFString) == .success, isOut(16) else { return giveUp("the app does not allow it") }
            return nil
        }
        guard !isFrontmost else { return "the cursor is elsewhere in this app" }
        guard isFocusedInItsApp || isIdleInItsApp else { return "another field has the cursor there" }
        var out = false, why = "the window does not answer"
        guard BackgroundFocus.with(element, pid: pid, {
            guard isFocusedInItsApp || (isIdleInItsApp && takeFocus()) else { return }
            // Asked again right before the key: the user may just have come back.
            // For Chrome, the end of a paragraph is the beginning of the next. Marked up to there, the break between them would go, too.
            // So the last letter stays out and is deleted from its front.
            let end = r.location + r.length, last = end < all.length && all.character(at: end) == 10 ? all.rangeOfComposedCharacterSequence(at: end - 1).length : 0
            guard r.length > last, select(NSRange(location: r.location, length: r.length - last)), !isFrontmost, isFocusedInItsApp else { why = giveUp(why); return }
            press(51); if last > 0 { press(117) }
            out = isOut(40)
            if !out { why = giveUp("the key did not arrive") }
        }) else { return why }
        return out ? nil : why
    }
    /// Empty fields often keep a line break.
    private static func squeezed(_ s: String) -> String { alike(s).split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    /// Many fields turn straight quotes into curly ones, or spaces into fixed ones.
    static func alike(_ s: String) -> String {
        String(s.map { "’‘".contains($0) ? "'" : "“”„«»".contains($0) ? "\"" : $0 == "\u{a0}" ? " " : $0 })
    }
    /// The last few characters before the cursor, nil where that cannot be read.
    var beforeCursor: String? {
        guard let c = cursor, c.length == 0 else { return nil }
        let n = min(3, c.location)
        guard n > 0 else { return "" }
        var r = CFRange(location: c.location - n, length: n), v: CFTypeRef?
        return AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, AXValueCreate(.cfRange, &r)!, &v) == .success ? v as? String : nil
    }
    /// Takes back the end of `old`, which stands before the cursor, and writes the end of `new`. `no`: someone else changed the text, so it is left alone.
    func correct(_ old: String, to new: String) -> Correction {
        let same = old.commonPrefix(with: new, options: .literal), back = old.count - same.count, add = String(new.dropFirst(same.count))
        if back == 0, add.isEmpty { return .done }
        let front = isFrontmost
        // While suggestions are being replaced, a browser reports no focus at all for a moment.
        for _ in 0..<10 where front && !isFocusedInItsApp { usleep(30_000) }
        guard isFocusedInItsApp else { return front ? .no : .later }
        guard ends(with: old) else { return front ? .no : .later }
        // With a proposal behind the cursor, the first backspace only removes that.
        let extra = back > 0 && (cursor?.length ?? 0) > 0 ? 1 : 0
        func go() { for _ in 0..<(back + extra) { press(51) }; type(add) }
        if front { go(); lastMethod = "corrected"; return .done }
        guard let before = text else { return .no }
        guard BackgroundFocus.with(element, pid: pid, { if isFocusedInItsApp { go() } }), changed(from: before, by: add) else { return .later }
        lastMethod = "corrected in background"; return .done
    }
    private func press(_ key: CGKeyCode) {
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] { if let e = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down) { e.flags = []; e.postToPid(pid) } }
    }

    /// Return, typed after everything written before it.
    func pressReturn(_ flags: CGEventFlags = []) {
        let press = { [self] in
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .privateState), virtualKey: 36, keyDown: down) else { continue }
                e.flags = flags; e.setIntegerValueField(.eventSourceUserData, value: ReturnKey.ownEvent); e.postToPid(pid)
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

    /// A background window loses what it has not taken in by the time we let go of it, so long text goes in piece by piece.
    private func typeUntilThere(_ s: String, after before: String) {
        var rest = s[...], expected = before.utf16.count
        while !rest.isEmpty {
            let piece = rest.prefix(80); rest = rest.dropFirst(piece.count)
            type(String(piece)); expected += piece.utf16.count
            guard s.utf16.count > 20 else { return }
            for _ in 0..<40 {
                if let now = text, now.utf16.count >= expected { break }
                usleep(25_000)
            }
        }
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
