import AppKit
import ApplicationServices

/// A quiet frame around the text field that receives the dictation. It lies directly on that field's window,
/// so other windows cover it, and it lets every click through.
@MainActor final class FieldOutline {
    private struct Place: Equatable { var rect: CGRect, window: UInt32, level: Int }
    let panel: NSPanel
    private let queue = DispatchQueue(label: "sprechfeld.outline")
    private var field: FieldTarget?
    private var clips: [AXUIElement] = []       // queue
    private var timer: Timer?
    private var busy = false
    private let aside = WindowsAside()
    private var switched: NSObjectProtocol?
    static var shownInTests = false
    private var last: Place?, calm = 0, tick = 0
    private let glow = Glow()
    /// The words in the field that may still change.
    var guess = "" { didSet { if guess != oldValue { look(again: 4) } } }

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = false
        panel.ignoresMouseEvents = true; panel.hidesOnDeactivate = false; panel.animationBehavior = .none
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        let v = NSView(); v.wantsLayer = true; v.layer?.borderWidth = 1.5; v.layer?.borderColor = NSColor(srgbRed: 0.27, green: 0.62, blue: 0.62, alpha: 0.65).cgColor
        v.layer?.addSublayer(glow.layer); v.setAccessibilityHidden(true); panel.contentView = v
        aside.onChange = { [weak self] in guard let self else { return }; self.calm = 0; if self.aside.active { self.panel.orderOut(nil) } else { self.look() } }
        switched = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { if app?.bundleIdentifier != "com.apple.finder" { self?.aside.clear() }; self?.calm = 0; self?.look() }
        }
    }

    func follow(_ f: FieldTarget?) {
        if f == nil && field == nil || FieldTarget.testFront != nil && !Self.shownInTests { return }
        if let f, let field, CFEqual(f.element, field.element) { return }
        glow.clear(); guess = ""; field = f; timer?.invalidate(); timer = nil; panel.orderOut(nil)
        guard let f else { return aside.stop() }
        aside.start()
        queue.async { self.clips = Self.clips(of: f.element) }
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.look() } }
        RunLoop.main.add(t, forMode: .common); timer = t; look()
    }

    private func look(again: Int = 0) {
        // A field that stays where it is needs fewer looks.
        tick += 1
        guard let f = field, calm < 10 || tick % 4 == 0 || !guess.isEmpty || again > 0 else { return }
        guard !busy else { if again > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { self.look(again: again) } }; return }
        busy = true
        let own = panel.windowNumber, words = guess, front = NSWorkspace.shared.frontmostApplication
        queue.async {
            let place = WindowsAside.desktopIsInFront(front) ? nil : Self.place(f.element, self.clips), onTop = place.map { Self.isDirectlyAbove(own, $0.window) } ?? false
            let spots = place == nil ? [] : f.places(of: words)
            DispatchQueue.main.async { MainActor.assumeIsolated { self.busy = false; guard self.field === f else { return }
                self.show(place, onTop)
                guard let place, words == self.guess else { return }
                // The app needs a moment to take in new words.
                if spots.isEmpty, !words.isEmpty, again > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { self.look(again: again - 1) }; return }
                self.glow.show(spots.map { CGRect(x: $0.minX - place.rect.minX, y: place.rect.maxY - $0.maxY, width: $0.width, height: $0.height) }, in: place.rect.size) } }
        }
    }

    private func show(_ p: Place?, _ onTop: Bool) {
        calm = p == last && onTop ? calm + 1 : 0; last = p
        guard !aside.active, let p, let top = NSScreen.screens.first?.frame.maxY else { glow.clear(); return panel.orderOut(nil) }
        let r = NSRect(x: p.rect.minX, y: top - p.rect.maxY, width: p.rect.width, height: p.rect.height)
        if panel.frame != r { panel.setFrame(r, display: true); panel.contentView?.layer?.cornerRadius = min(8, r.height / 2) }
        if panel.level.rawValue != p.level { panel.level = .init(rawValue: p.level) }
        if !panel.isVisible || !onTop { panel.order(.above, relativeTo: Int(p.window)) }
    }

    // MARK: Where the field is (off the main thread, since a busy app answers slowly)

    private nonisolated static func frame(_ e: AXUIElement) -> CGRect? {
        var p = CGPoint.zero, s = CGSize.zero
        guard let a = FieldTarget.value(e, kAXPositionAttribute), let b = FieldTarget.value(e, kAXSizeAttribute),
              CFGetTypeID(a) == AXValueGetTypeID(), CFGetTypeID(b) == AXValueGetTypeID(),
              AXValueGetValue(a as! AXValue, .cgPoint, &p), AXValueGetValue(b as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }

    /// Scroll areas and the window cut off what lies outside them.
    private nonisolated static func clips(of e: AXUIElement) -> [AXUIElement] {
        var found: [AXUIElement] = [], at = e
        for _ in 0..<60 {
            guard let v = FieldTarget.value(at, kAXParentAttribute), CFGetTypeID(v) == AXUIElementGetTypeID() else { break }
            at = v as! AXUIElement
            let role = FieldTarget.value(at, kAXRoleAttribute) as? String
            if role == kAXScrollAreaRole || role == kAXWindowRole { found.append(at) }
            if role == kAXWindowRole { break }
        }
        return found
    }

    private nonisolated static func place(_ e: AXUIElement, _ clips: [AXUIElement]) -> Place? {
        guard var r = frame(e), let n = BackgroundFocus.windowNumber(e) else { return nil }
        r = r.insetBy(dx: -4, dy: -4)
        for c in clips { if let f = frame(c) { r = r.intersection(f) } }
        // Minimized, or drawn elsewhere than the app believes, as in Stage Manager's strip.
        if let c = clips.last, FieldTarget.value(c, kAXRoleAttribute) as? String == kAXWindowRole {
            if FieldTarget.value(c, kAXMinimizedAttribute) as? Bool == true { return nil }
            if let f = frame(c), let b = window(n)?[kCGWindowBounds as String] as? [String: CGFloat], abs((b["Width"] ?? f.width) - f.width) > 40 { return nil }
        }
        guard !r.isNull, r.width > 20, r.height > 10, let w = window(n), w[kCGWindowIsOnscreen as String] as? Bool == true else { return nil }
        return Place(rect: r.integral, window: n, level: w[kCGWindowLayer as String] as? Int ?? 0)
    }
    private nonisolated static func window(_ n: UInt32) -> [String: Any]? {
        var id = UnsafeRawPointer(bitPattern: UInt(n))
        guard let ids = CFArrayCreate(nil, &id, 1, nil) else { return nil }
        return (CGWindowListCreateDescriptionFromArray(ids) as? [[String: Any]])?.first
    }
    private nonisolated static func isDirectlyAbove(_ own: Int, _ n: UInt32) -> Bool {
        let above = CGWindowListCopyWindowInfo(.optionOnScreenAboveWindow, n) as? [[String: Any]]
        return above?.last?[kCGWindowNumber as String] as? Int == own
    }
}
