import AppKit

/// Where this copy runs from. macOS starts a downloaded app that was not moved in the Finder from a temporary,
/// read-only place. There it cannot update itself, and its permissions break as soon as the app is replaced.
@MainActor enum Installation {
    nonisolated static let applications = URL(fileURLWithPath: "/Applications/Speechfield.app")
    nonisolated static func isTemporary(_ app: URL) -> Bool { app.path.contains("/AppTranslocation/") }

    private static func fileNumber() -> UInt64? {
        guard let p = Bundle.main.executablePath else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: p)[.systemFileNumber] as? NSNumber)?.uint64Value
    }
    private static let atLaunch = fileNumber()
    /// True when the app was replaced or moved while it was running. macOS then refuses it the microphone, whatever the settings say.
    static var wasReplaced: Bool { fileNumber() != atLaunch }

    /// Called first thing. True when another copy takes over and this one ends.
    static func settle() -> Bool {
        _ = atLaunch
        let here = Bundle.main.bundleURL
        guard isTemporary(here) || here.path.hasPrefix("/Volumes/Speechfield") else { return false }
        let real = isTemporary(here) ? original(of: here) ?? here : here
        do {
            if !isTemporary(real), !real.path.hasPrefix("/Volumes/"), FileManager.default.isWritableFile(atPath: real.deletingLastPathComponent().path), isApplications(real) {
                try release(real); restart(real); return true
            }
            // An installed copy that is at least as new takes over.
            if let b = Bundle(url: applications)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String, !Updater.isNewer(Updater.build, than: b) { restart(applications); return true }
            let a = NSAlert()
            a.messageText = "Move Speechfield to Applications?"
            a.informativeText = "From there it can keep its permissions and update itself."
            a.addButton(withTitle: "Move"); a.addButton(withTitle: "Not now")
            NSApp.activate(ignoringOtherApps: true)
            guard a.runModal() == .alertFirstButtonReturn else { return false }
            try install(real, at: applications); restart(applications); return true
        } catch {
            Updater.log("moving: \(error.localizedDescription)")
            let a = NSAlert(); a.messageText = "Speechfield could not be moved"; a.informativeText = "Please drag it onto Applications in the Finder."; a.runModal()
            return false
        }
    }
    nonisolated static func isApplications(_ app: URL) -> Bool {
        ["/Applications", NSHomeDirectory() + "/Applications"].contains(app.deletingLastPathComponent().path)
    }

    /// The user has already agreed to open this app. Its signature and Apple's notarization are checked once more
    /// before the download mark goes, which is what makes macOS use the temporary place.
    nonisolated static func release(_ app: URL) throws {
        try Updater.verify(app)
        Updater.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path])
    }
    nonisolated static func install(_ app: URL, at place: URL) throws {
        let fm = FileManager.default, new = place.deletingLastPathComponent().appendingPathComponent(".Speechfield-\(getpid()).app")
        defer { try? fm.removeItem(at: new) }
        guard Updater.run("/usr/bin/ditto", [app.path, new.path]) == 0 else { throw Updater.Failure("The app could not be copied.") }
        try release(new)
        if fm.fileExists(atPath: place.path) { try fm.trashItem(at: place, resultingItemURL: nil) }
        try fm.moveItem(at: new, to: place)
    }

    static func restart(_ app: URL? = nil) {
        let here = Bundle.main.bundleURL
        Updater.reopen(app ?? (isTemporary(here) || !FileManager.default.fileExists(atPath: here.path) ? applications : here), removing: nil)
        NSApp.terminate(nil)
    }

    /// The place on disk behind the temporary one.
    nonisolated static func original(of app: URL) -> URL? {
        typealias Find = @convention(c) (CFURL, UnsafeMutablePointer<Unmanaged<CFError>?>?) -> Unmanaged<CFURL>?
        guard let h = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_LAZY), let f = dlsym(h, "SecTranslocateCreateOriginalPathForURL") else { return nil }
        return unsafeBitCast(f, to: Find.self)(app as CFURL, nil)?.takeRetainedValue() as URL?
    }
}
