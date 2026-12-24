import AppKit
import CryptoKit
import Security
import SwiftUI

/// Keeps the app up to date from its GitHub releases. Nothing is replaced unless the checksum, the author's
/// signature and Apple's notarization all pass. The speech models rarely change, so an update leaves them out
/// and takes them from the running copy.
@MainActor final class Updater: ObservableObject {
    static let shared = Updater()
    struct Release: Equatable { var version: String, build: String, page: URL, zip: URL, zipName: String, sums: URL, info: URL?, assets: [String: URL] }
    struct Failure: LocalizedError { var errorDescription: String?; init(_ s: String) { errorDescription = s } }

    @Published private(set) var available: Release?
    @Published private(set) var status: String?            // while checking or installing
    @Published private(set) var waiting = false            // installs once the dictation is over
    @Published var automatic = UserDefaults.standard.object(forKey: "updatesAutomatically") as? Bool ?? true {
        didSet { UserDefaults.standard.set(automatic, forKey: "updatesAutomatically"); if automatic { hourly() } }
    }
    /// True while a dictation, a transcription or a voice recording must not be interrupted.
    var isBusy: () -> Bool = { false }
    var notify: (String) -> Void = { _ in }

    nonisolated static let repository = "Archangeloi89/speechfield"
    nonisolated private static let folder = "https://github.com/\(repository)/"
    nonisolated static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0" }
    nonisolated static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "" }
    var isWorking: Bool { status != nil }
    private var staged: (app: URL, work: URL, build: String)?
    private var failedBuild: String?
    private var timers: [Timer] = []

    func start() {
        let check = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in MainActor.assumeIsolated { Updater.shared.hourly() } }
        let quiet = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in MainActor.assumeIsolated { Updater.shared.installIfQuiet() } }
        check.tolerance = 600; quiet.tolerance = 30; timers = [check, quiet]
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { self.hourly() }
    }

    private func hourly() {
        guard automatic, !isWorking, staged == nil else { return }
        if let last = UserDefaults.standard.object(forKey: "lastUpdateCheck") as? Date, Date().timeIntervalSince(last) < 86_400, last < Date() { return }
        Task { await check(manual: false) }
    }

    // MARK: Checking

    func check(manual: Bool) async {
        guard !isWorking else { return }
        status = "Checking for updates…"; defer { status = nil }
        do {
            let (data, response) = try await Self.session.data(from: URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard code == 200 else { throw Failure(code == 404 ? "No release has been published yet." : "GitHub could not be reached. Try again later.") }
            UserDefaults.standard.set(Date(), forKey: "lastUpdateCheck")
            var found = Self.release(from: data, newerThan: Self.build)
            if let url = found?.info {
                let info = try JSONSerialization.jsonObject(with: try await Self.fetch(url)) as? [String: Any]
                if !Self.fits(info, ProcessInfo.processInfo.operatingSystemVersion) { found = nil }
            }
            available = found
        } catch {
            if manual { notify((error as? Failure)?.localizedDescription ?? "GitHub could not be reached. Try again later.") }
            return
        }
        guard let r = available else { if manual { notify("Speechfield is up to date") }; return }
        if manual { notify("Build \(r.build) is ready to install") }
        else if automatic, failedBuild != r.build {
            // Fetched and verified now, installed in a quiet moment.
            status = "Downloading the update…"
            do { staged = try await Self.prepare(r) { s in Updater.shared.status = s } } catch { failedBuild = r.build; Self.log("build \(r.build): \(error.localizedDescription)") }
        }
    }

    nonisolated static func release(from data: Data, newerThan current: String) -> Release? {
        guard let r = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              r["draft"] as? Bool != true, r["prerelease"] as? Bool != true,
              let tag = r["tag_name"] as? String, tag.hasPrefix("v"), let dash = tag.lastIndex(of: "-") else { return nil }
        let version = String(tag[tag.index(after: tag.startIndex)..<dash]), build = String(tag[tag.index(after: dash)...])
        guard !build.isEmpty, build.allSatisfy({ $0.isASCII && $0.isNumber || $0 == "." }), isNewer(build, than: current) else { return nil }
        var assets: [String: URL] = [:]
        for a in r["assets"] as? [[String: Any]] ?? [] {
            // Only files from this repository.
            if let n = a["name"] as? String, !n.contains("/"), let l = a["browser_download_url"] as? String, l.hasPrefix(folder), let u = URL(string: l) { assets[n] = u }
        }
        let zipName = "Speechfield-\(version)-\(build).zip"
        guard let zip = assets[zipName], let sums = assets["SHA256SUMS.txt"] else { return nil }
        return Release(version: version, build: build, page: URL(string: folder + "releases/tag/\(tag)") ?? URL(string: folder)!, zip: zip, zipName: zipName,
                       sums: sums, info: assets["speechfield-update.json"], assets: assets)
    }
    /// 2 < 2.1 < 3 < 10
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) { let p = i < x.count ? x[i] : 0, q = i < y.count ? y[i] : 0; if p != q { return p > q } }
        return false
    }
    nonisolated static func fits(_ info: [String: Any]?, _ os: OperatingSystemVersion) -> Bool {
        guard let least = info?["minimumSystemVersion"] as? String else { return true }
        return !isNewer(least, than: "\(os.majorVersion).\(os.minorVersion).\(os.patchVersion)")
    }

    // MARK: Installing

    /// The menu's button. During a dictation it waits for its end.
    func install() {
        guard available != nil || staged != nil, !isWorking else { return }
        if isBusy() { waiting = true; notify("The update installs after this dictation"); return }
        waiting = false
        status = "Downloading the update…"
        Task {
            do {
                if staged == nil, let r = available { staged = try await Self.prepare(r) { s in Updater.shared.status = s } }
                status = nil
                // A dictation may have begun during the download.
                if isBusy() { waiting = true } else { try swap(asking: true) }
            } catch {
                status = nil; Self.log("failed: \(error.localizedDescription)"); notify("The update could not be installed: \(error.localizedDescription)")
            }
        }
    }

    private func installIfQuiet() {
        guard !isWorking, !isBusy() else { return }
        if waiting { return install() }
        // Unasked only while nobody is at the keyboard and no window of ours is open.
        let anything = CGEventType(rawValue: ~0)!
        guard automatic, staged != nil, CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anything) > 120,
              !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) else { return }
        do { try swap(asking: false) } catch { Self.log("failed: \(error.localizedDescription)"); discard() }
    }

    func discard() { if let s = staged { try? FileManager.default.removeItem(at: s.work); staged = nil } }

    private func swap(asking: Bool) throws {
        guard let s = staged else { return }
        try Self.replace(Bundle.main.bundleURL, with: s.app, keeping: s.work, asking: asking)
        Self.log("build \(Self.build) → \(s.build)")
        staged = nil
        Self.reopen(Bundle.main.bundleURL, removing: s.work)
        NSApp.terminate(nil)
    }

    nonisolated static func canReplace(_ app: URL) -> Bool { app.pathExtension == "app" && !app.path.contains("/AppTranslocation/") && !app.path.hasPrefix("/Volumes/Speechfield") }

    nonisolated static func prepare(_ r: Release, into app: URL = Bundle.main.bundleURL, current: String = build, needsNotarization: Bool = true,
                                    _ say: @escaping @MainActor (String) -> Void) async throws -> (app: URL, work: URL, build: String) {
        guard canReplace(app) else { throw Failure("Move Speechfield to the Applications folder first.") }
        let fm = FileManager.default
        // On the same disk as the app, so that nothing large has to be copied.
        let work = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        do {
            let sums = String(decoding: try await fetch(r.sums), as: UTF8.self)
            let new = work.appendingPathComponent("new"); try fm.createDirectory(at: new, withIntermediateDirectories: true)
            try unpack(try await download(r.zip, r.zipName, sums, into: work), into: new)
            guard let fresh = try fm.contentsOfDirectory(at: new, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" }),
                  let bundle = Bundle(url: fresh) else { throw Failure("The download does not contain the app.") }
            guard bundle.bundleIdentifier == Bundle(url: app)?.bundleIdentifier else { throw Failure("The download is a different app.") }
            guard let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String, isNewer(build, than: current) else { throw Failure("The download is not newer than this copy.") }
            // The models: from this copy, or as a second download if they have changed.
            let id = bundle.object(forInfoDictionaryKey: "SFModels") as? String ?? ""
            var models = app.appendingPathComponent("Contents/Resources")
            if id != Bundle(url: app)?.object(forInfoDictionaryKey: "SFModels") as? String {
                let name = "Speechfield-models-\(id).zip"
                guard let url = r.assets[name] else { throw Failure("The new speech models are missing.") }
                await say("Downloading the new speech models…")
                models = work.appendingPathComponent("models"); try fm.createDirectory(at: models, withIntermediateDirectories: true)
                try unpack(try await download(url, name, sums, into: work), into: models)
            }
            await say("Verifying the update…")
            for m in modelNames { try fm.copyItem(at: models.appendingPathComponent(m), to: fresh.appendingPathComponent("Contents/Resources/\(m)")) }
            try verify(fresh, needsNotarization: needsNotarization)
            return (fresh, work, build)
        } catch { try? fm.removeItem(at: work); throw error }
    }
    nonisolated static let modelNames = ["cohere-transcribe-2.0-Q4_K_M.gguf", "nano", "voices"]

    /// The author's Developer ID, an unbroken seal over every file including the models, and Apple's notarization.
    nonisolated static func verify(_ app: URL, needsNotarization: Bool = true) throws {
        var code: SecStaticCode?, rule: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple generic and certificate leaf[subject.OU] = \"CT4CF9Z423\"" as CFString, [], &rule) == errSecSuccess, let rule
        else { throw Failure("The download is not a signed app.") }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(code, flags, rule) == errSecSuccess else { throw Failure("The signature of the download is not valid.") }
        if needsNotarization, run("/usr/sbin/spctl", ["--assess", "--type", "execute", app.path]) != 0 { throw Failure("Apple’s notarization check did not pass.") }
    }

    nonisolated static func replace(_ app: URL, with new: URL, keeping work: URL, asking: Bool) throws {
        let fm = FileManager.default, old = work.appendingPathComponent("previous.app")
        if fm.isWritableFile(atPath: app.deletingLastPathComponent().path) {
            try fm.moveItem(at: app, to: old)
            do { try fm.moveItem(at: new, to: app) } catch { try? fm.moveItem(at: old, to: app); throw error }
            return
        }
        guard asking else { throw Failure("The app’s folder needs an administrator.") }
        let q = { (u: URL) in quoted(u.path) }
        let command = "mv \(q(app)) \(q(old)) && { mv \(q(new)) \(q(app)) || { mv \(q(old)) \(q(app)); false; }; }"
        let script = "do shell script \"" + command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\" with administrator privileges"
        guard run("/usr/bin/osascript", ["-e", script]) == 0 else { throw Failure("The app could not be replaced.") }
    }

    /// A small shell waits for this process to end, opens the new copy and clears up.
    nonisolated static func reopen(_ app: URL, removing work: URL) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done; open -g \(quoted(app.path)); sleep 5; rm -rf \(quoted(work.path))"]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try? p.run()
    }

    // MARK: Helpers

    nonisolated private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30; c.httpAdditionalHeaders = ["User-Agent": "Speechfield"]
        return URLSession(configuration: c)
    }()
    nonisolated private static func isFine(_ r: URLResponse) -> Bool { r.url?.isFileURL == true || (r as? HTTPURLResponse)?.statusCode == 200 }
    nonisolated private static func fetch(_ u: URL) async throws -> Data {
        let (d, r) = try await session.data(from: u)
        guard isFine(r) else { throw Failure("The download did not complete.") }
        return d
    }
    nonisolated private static func download(_ u: URL, _ name: String, _ sums: String, into work: URL) async throws -> URL {
        let (temporary, r) = try await session.download(from: u)
        guard isFine(r) else { throw Failure("The download did not complete.") }
        let file = work.appendingPathComponent(name)
        try FileManager.default.moveItem(at: temporary, to: file)
        let line = sums.split(whereSeparator: \.isNewline).map { $0.components(separatedBy: "  ") }.first { $0.count == 2 && $0[1] == name }
        guard let wanted = line?[0], try sha256(file) == wanted else { throw Failure("The download does not match its checksum.") }
        return file
    }
    nonisolated static func sha256(_ file: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: file); defer { try? h.close() }
        var s = SHA256()
        while let d = try h.read(upToCount: 1 << 22), !d.isEmpty { s.update(data: d) }
        return s.finalize().map { String(format: "%02x", $0) }.joined()
    }
    nonisolated private static func unpack(_ zip: URL, into folder: URL) throws {
        guard run("/usr/bin/ditto", ["-x", "-k", zip.path, folder.path]) == 0 else { throw Failure("The download could not be opened.") }
        try? FileManager.default.removeItem(at: zip)
    }
    @discardableResult nonisolated private static func run(_ tool: String, _ arguments: [String]) -> Int32 {
        let p = Process(); p.executableURL = URL(fileURLWithPath: tool); p.arguments = arguments
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit(); return p.terminationStatus
    }
    nonisolated private static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    nonisolated static func log(_ s: String) {
        let d = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Speechfield"), f = d.appendingPathComponent("update.log")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let line = Data("\(Date().formatted(.iso8601)) \(s)\n".utf8)
        if let h = try? FileHandle(forWritingTo: f) { _ = try? h.seekToEnd(); try? h.write(contentsOf: line); try? h.close() } else { try? line.write(to: f) }
    }
}
