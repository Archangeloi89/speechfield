import AppKit
import Carbon.HIToolbox

/// "Report a problem…" opens a new report on GitHub with the technical details filled in. The user reads it there,
/// adds to it and sends it. It never contains anything that was dictated.
@MainActor enum Report {
    static func open(useFull: Bool) { NSWorkspace.shared.open(page(useFull: useFull)) }

    static func page(useFull: Bool) -> URL {
        var c = URLComponents(string: "https://github.com/\(Updater.repository)/issues/new")!
        c.queryItems = [.init(name: "body", value: text(useFull: useFull))]
        // A plus sign would arrive as a space.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return c.url!
    }

    static func text(useFull: Bool) -> String {
        let os = ProcessInfo.processInfo.operatingSystemVersion
        return """
            **What happened?**


            **What did you expect instead?**


            ---
            This report is public. Please leave out anything private.

            - Speechfield \(Updater.version), build \(Updater.build)
            - macOS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion)
            - Mac: \(system("hw.model")), \(system("machdep.cpu.brand_string"))
            - Keyboard layout: \(layout)
            - Speech model: \(useFull ? "GPU" : "Neural Engine")
            """
    }

    private static func system(_ name: String) -> String {
        var n = 0
        guard sysctlbyname(name, nil, &n, nil, 0) == 0, n > 0 else { return "unknown" }
        var b = [CChar](repeating: 0, count: n)
        return sysctlbyname(name, &b, &n, nil, 0) == 0 ? String(cString: b) : "unknown"
    }
    private static var layout: String {
        guard let s = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(), let p = TISGetInputSourceProperty(s, kTISPropertyInputSourceID) else { return "unknown" }
        return (Unmanaged<CFString>.fromOpaque(p).takeUnretainedValue() as String).components(separatedBy: ".").last ?? "unknown"
    }
}
