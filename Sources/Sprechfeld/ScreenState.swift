import AppKit
import ApplicationServices

/// Closes the panel as soon as the user clicks anywhere else or switches apps. macOS does this by itself only
/// some of the time, because Speechfield is never the app in front.
@MainActor final class ClickAway {
    private var monitor: Any?, watches: [NSObjectProtocol] = []
    /// `icon`: where the menu bar icon is. A click there is left to the icon, which closes the panel itself.
    func start(icon: @escaping () -> NSRect?, close: @escaping () -> Void) {
        stop()
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { _ in
            MainActor.assumeIsolated { if icon()?.contains(NSEvent.mouseLocation) != true { close() } }
        }
        let c = NSWorkspace.shared.notificationCenter
        watches = [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification].map { name in
            c.addObserver(forName: name, object: nil, queue: .main) { n in
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated { if app?.processIdentifier != getpid() { close() } }
            }
        }
    }
    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        watches.forEach(NSWorkspace.shared.notificationCenter.removeObserver); watches = []
    }
}

/// Whether macOS has pushed the windows aside: Show Desktop, also by a click on the wallpaper, or Mission Control.
/// The windows still count as visible then, so the Dock, which does the pushing, is asked.
@MainActor final class WindowsAside {
    private(set) var active = false
    /// An app coming to the front brings the windows back, even if the Dock says nothing.
    func clear() { active = false }
    var onChange: () -> Void = {}
    private(set) var results: [AXError] = []
    private var observer: AXObserver?, dock: pid_t = 0

    func start() {
        guard let d = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier, observer == nil || d != dock else { return }
        stop(); dock = d
        let heard: AXObserverCallback = { _, _, name, me in
            let w = Unmanaged<WindowsAside>.fromOpaque(me!).takeUnretainedValue(), aside = name as String != "AXExposeExit"
            MainActor.assumeIsolated { w.active = aside; w.onChange() }
        }
        var o: AXObserver?
        guard AXObserverCreate(d, heard, &o) == .success, let o else { return }
        let app = AXUIElementCreateApplication(d), me = Unmanaged.passUnretained(self).toOpaque()
        for n in ["AXExposeShowAllWindows", "AXExposeShowFrontWindows", "AXExposeShowDesktop", "AXExposeExit"] { results.append(AXObserverAddNotification(o, app, n as CFString, me)) }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
        observer = o
    }
    func stop() {
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes) }
        observer = nil; active = false
    }

    /// The desktop itself is in front: Finder is active, but none of its windows is.
    nonisolated static func desktopIsInFront(_ front: NSRunningApplication?) -> Bool {
        guard let front, front.bundleIdentifier == "com.apple.finder" else { return false }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var v: CFTypeRef?
        let r = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &v)
        if r == .noValue { return true }
        guard r == .success, let v, CFGetTypeID(v) == AXUIElementGetTypeID() else { return false }
        return FieldTarget.value(v as! AXUIElement, kAXRoleAttribute) as? String != kAXWindowRole
    }
}
