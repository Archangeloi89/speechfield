import AppKit
import Security

/// Lets another app listen through Speechfield instead of loading a speech model of its own. Only apps the user has
/// allowed, recognised by their Apple signature, and only over a socket on this Mac. They receive words, never sound.
/// The protocol is described in docs/app-access.md.
@MainActor final class AppAccess: ObservableObject {
    static let shared = AppAccess()

    struct App: Codable, Equatable, Identifiable { var id: String, name: String, allowed: Bool }
    /// Every app that has asked, with the user's answer.
    @Published private(set) var apps: [App] = UserDefaults.standard.data(forKey: "listeningApps").flatMap { try? JSONDecoder().decode([App].self, from: $0) } ?? [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(apps), forKey: "listeningApps") }
    }
    func set(_ id: String, allowed: Bool) {
        guard let i = apps.firstIndex(where: { $0.id == id }) else { return }
        apps[i].allowed = allowed
        if !allowed, let g = controller?.guest, g.app == id { controller?.endGuest("denied") }
        if !allowed, let w = waiting, w.app == id { waiting = nil; w.line.send(["state": "ended", "reason": "denied"]) }
    }

    private weak var controller: Controller?
    private var asking = false
    private weak var current: Line?          // the connection that is listening
    /// Tests answer here instead of in a window.
    static var testAnswer: Bool?

    nonisolated static var path: String {
        ProcessInfo.processInfo.environment["SPRECHFELD_SOCKET"]
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Speechfield/listen.socket").path
    }

    func start(_ c: Controller) {
        controller = c
        guard let door = Self.open() else { return }
        Thread.detachNewThread {
            let places = DispatchSemaphore(value: 8)
            while true {
                let fd = accept(door, nil, nil)
                guard fd >= 0 else { if errno == EINTR || errno == ECONNABORTED { continue }; usleep(200_000); continue }
                guard places.wait(timeout: .now()) == .success else { close(fd); continue }
                Thread.detachNewThread { Line(fd).serve(); places.signal() }
            }
        }
    }

    private nonisolated static func open() -> Int32? {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
        let room = MemoryLayout.size(ofValue: a.sun_path)
        guard path.utf8.count < room else { return nil }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: path.utf8) }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        unlink(path)
        // Readable for this user only, from the first moment on.
        let old = umask(0o177); defer { umask(old) }
        let ok = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard ok == 0, Darwin.listen(fd, 8) == 0 else { close(fd); return nil }
        return fd
    }

    /// Nil: it listens now. Otherwise the reason why not.
    fileprivate func listen(_ who: Caller, _ line: Line) -> String? {
        guard let controller else { return "busy" }
        guard controller.session == nil, controller.guest == nil, !asking else { return "busy" }
        if apps.first(where: { $0.id == who.id }) == nil {
            line.send(["state": "asking"])
            asking = true; let yes = Self.testAnswer ?? ask(who); asking = false
            apps.append(App(id: who.id, name: who.name, allowed: yes))
        }
        guard isAllowed(who.id) else { return "denied" }
        // The user may have begun to dictate, or the app may have gone, while the question was open.
        guard controller.session == nil, !line.isClosed else { return "busy" }
        let no = controller.beginGuest(app: who.id, name: who.name) { [weak line] in line?.send($0) }
        if no == nil { current = line }
        return no
    }

    // MARK: Waiting to be called

    private var waiting: (line: Line, app: String, name: String)?
    /// Whether holding the shortcut calls an app.
    var isAwaited: Bool { waiting.map { w in !w.line.isClosed && isAllowed(w.app) } ?? false }
    private func isAllowed(_ id: String) -> Bool { apps.first { $0.id == id }?.allowed == true }
    /// Never asks the user: that belongs to listening.
    fileprivate func wait(_ who: Caller, _ line: Line) {
        guard !line.isClosed else { return }
        guard isAllowed(who.id) else { return line.send(["state": "ended", "reason": "denied"]) }
        if let w = waiting, w.line !== line { w.line.send(["state": "replaced"]) }
        waiting = (line, who.id, who.name); line.send(["state": "waiting"])
    }
    fileprivate func rest(_ line: Line) { if waiting?.line === line { waiting = nil } }
    /// The shortcut is held. `sound`: everything since it went down.
    func call(sound: AudioBuffer16k, key: UInt32, since: Date) {
        guard let controller, let (line, app, name) = waiting else { return }
        line.send(["state": "called"])
        if let no = controller.beginGuest(app: app, name: name, after: sound, send: { [weak line] in line?.send($0) }) {
            controller.stopMicrophone(); controller.overlay.close()
            return line.send(["state": "ended", "reason": no])
        }
        current = line
        // Letting go after speaking means: finished.
        let g = controller.guest
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { t in MainActor.assumeIsolated {
            guard let g, g.isListening else { return t.invalidate() }
            guard !HotKeys.isDown(key) else { return }
            t.invalidate()
            if g.hasSpoken, Date().timeIntervalSince(since) > 1.5 { g.send(["released": true]) }
        } }
    }

    fileprivate func stop(_ line: Line, _ reason: String) { if current === line { controller?.endGuest(reason) } }

    static func question(_ who: Caller) -> NSAlert {
        let a = NSAlert()
        a.messageText = "Allow “\(who.name)” to listen through Speechfield?"
        a.informativeText = "It receives the words you speak while it is listening, never the sound. The pill shows whenever it listens, and your own dictation always comes first.\n\nYou can change this in the gear menu.\n\n\(who.signer)\n\(who.identifier)"
        // No answer by accident: Return belongs to whatever the user is typing.
        a.addButton(withTitle: "Allow").keyEquivalent = ""
        a.addButton(withTitle: "Don’t Allow").keyEquivalent = "\u{1b}"
        return a
    }
    private func ask(_ who: Caller) -> Bool {
        Controller.comeForward()
        return Self.question(who).runModal() == .alertFirstButtonReturn
    }

    /// The app at the other end, as its signature says.
    struct Caller: Sendable {
        var identifier: String, team: String, name: String, signer: String
        var id: String { team + "/" + identifier }

        /// Nil for anything that is not a signed app or into which another program could load its own code.
        init?(_ fd: Int32) {
            var token = audit_token_t(), n = socklen_t(MemoryLayout<audit_token_t>.size)
            guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &n) == 0 else { return nil }
            let data = withUnsafeBytes(of: token) { Data($0) }
            var code: SecCode?, fixed: SecStaticCode?, info: CFDictionary?
            guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit: data] as CFDictionary, [], &code) == errSecSuccess, let code,
                  SecCodeCopyStaticCode(code, [], &fixed) == errSecSuccess, let fixed,
                  SecCodeCopySigningInformation(fixed, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
                  let i = info as? [CFString: Any],
                  let identifier = i[kSecCodeInfoIdentifier] as? String, let team = i[kSecCodeInfoTeamIdentifier] as? String,
                  let flags = i[kSecCodeInfoFlags] as? UInt32, flags & 0x10000 != 0,       // hardened runtime
                  identifier.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".-_".contains($0)) }),
                  team.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
            // The running program itself has to match, not only the file it came from.
            var rule: SecRequirement?
            let text = "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"
            guard SecRequirementCreateWithString(text as CFString, [], &rule) == errSecSuccess, let rule,
                  SecCodeCheckValidity(code, [], rule) == errSecSuccess,
                  SecStaticCodeCheckValidity(fixed, SecCSFlags(rawValue: kSecCSCheckAllArchitectures), rule) == errSecSuccess else { return nil }
            let rights = i[kSecCodeInfoEntitlementsDict] as? [String: Any] ?? [:]
            for r in ["get-task-allow", "cs.allow-dyld-environment-variables", "cs.disable-library-validation", "cs.disable-executable-page-protection"]
            where rights["com.apple.security." + r] as? Bool == true { return nil }
            guard let file = i[kSecCodeInfoMainExecutable] as? URL else { return nil }
            let app = file.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            guard app.pathExtension == "app", let b = Bundle(url: app), b.bundleIdentifier == identifier else { return nil }
            self.identifier = identifier; self.team = team
            name = String(FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "").prefix(40))
            let leaf = (i[kSecCodeInfoCertificates] as? [SecCertificate])?.first
            signer = (leaf.flatMap { SecCertificateCopySubjectSummary($0) as String? } ?? team).replacingOccurrences(of: "Developer ID Application: ", with: "")
        }
    }

    /// One connection: a line of JSON for every message, in both directions.
    final class Line: @unchecked Sendable {
        private let fd: Int32, lock = NSLock()
        private var closed = false
        var isClosed: Bool { lock.withLock { closed } }
        init(_ fd: Int32) {
            self.fd = fd
            var on: Int32 = 1, wait = timeval(tv_sec: 1, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        }
        private let out = DispatchQueue(label: "sprechfeld.access")
        /// Never holds up the caller. An app that does not read is let go.
        func send(_ m: [String: Any]) {
            guard var d = try? JSONSerialization.data(withJSONObject: m, options: [.sortedKeys]) else { return }
            d.append(10)
            out.async { [self] in
                guard !isClosed else { return }
                var left = d[...]
                while !left.isEmpty {
                    let n = left.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
                    guard n > 0 else { shutdown(fd, SHUT_RDWR); return }
                    left = left.dropFirst(n)
                }
            }
        }
        func serve() {
            defer { out.sync { lock.withLock { closed = true }; close(fd) } }
            guard let who = Caller(fd) else { send(["error": "not allowed: needs an app with a Developer ID signature and the hardened runtime"]); return }
            var rest = Data(), part = [UInt8](repeating: 0, count: 1024)
            func act(_ f: @escaping @MainActor () -> Void) { DispatchQueue.main.async { MainActor.assumeIsolated(f) } }
            while rest.count < 4096 {
                let n = read(fd, &part, part.count)
                guard n > 0 else { break }
                rest += part[0..<n]
                while let end = rest.firstIndex(of: 10) {
                    let m = (try? JSONSerialization.jsonObject(with: rest[rest.startIndex..<end])) as? [String: Any]
                    rest = Data(rest[(end + 1)...])
                    switch m?["do"] as? String {
                    case "listen": act { if let no = AppAccess.shared.listen(who, self) { self.send(["state": "ended", "reason": no]) } }
                    case "stop": act { AppAccess.shared.stop(self, "stopped") }
                    case "wait": act { AppAccess.shared.wait(who, self) }
                    case "rest": act { AppAccess.shared.rest(self) }
                    default: send(["error": "unknown message"])
                    }
                }
            }
            lock.withLock { closed = true }
            act { AppAccess.shared.rest(self); AppAccess.shared.stop(self, "gone") }
        }
    }
}

/// Another app is listening. Its words go to that app only: no text field, no history, no learning.
@MainActor final class Guest {
    let app: String, name: String
    fileprivate(set) var audio = AudioBuffer16k()
    /// The user dictates meanwhile. Nothing is heard until that is over.
    fileprivate(set) var paused = false
    fileprivate var run = 0
    private var wasPaused = false
    fileprivate let send: ([String: Any]) -> Void
    fileprivate var text = "", provisional = "", task: Task<Void, Never>?, over = false, finishing = false
    /// False while only the last words are still on their way.
    var isListening: Bool { !over && !finishing && !paused }
    fileprivate private(set) var hasSpoken = false
    private var told = 0.0
    init(app: String, name: String, send: @escaping ([String: Any]) -> Void) { self.app = app; self.name = name; self.send = send }

    func heard(_ u: LiveTranscriber.Update) {
        guard !over else { return }
        guard !u.commit.isEmpty || u.tentative != provisional else { return }
        // After a pause the words begin anew, without the space before them.
        let gap = !u.commit.isEmpty && wasPaused && !text.isEmpty && u.commit.first?.isWhitespace == false && !WordCommitter.isMark(u.commit.first!)
        if !u.commit.isEmpty { wasPaused = false }
        let words = (gap ? " " : "") + u.commit
        text += words; provisional = u.tentative
        send(["words": words, "provisional": u.tentative])
    }
    /// How long nobody has spoken: about every fifth of a second, later every second, and 0 once somebody speaks again.
    func quiet(_ seconds: Double, mark: String) {
        guard !over else { return }
        hasSpoken = true
        if seconds < 0.4 { if told > 0 { told = 0; send(["quiet": 0]) }; return }
        guard seconds >= told + (told < 5 ? 0.2 : 1) || told == 0 else { return }
        told = seconds; send(["quiet": NSDecimalNumber(string: String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), seconds)), "mark": mark])
    }
    /// What was still open counts as said, so that nothing is lost.
    fileprivate func pause() {
        if !provisional.isEmpty { heard(.init(commit: (text.isEmpty || provisional.first.map(WordCommitter.isMark) == true ? "" : " ") + provisional, tentative: "")) }
        paused = true; wasPaused = true; run += 1; task?.cancel(); audio.finish(); told = 0; send(["state": "paused"])
    }
    func end(_ reason: String) {
        guard !over else { return }
        over = true; send(["state": "ended", "reason": reason, "text": text.trimmingCharacters(in: .whitespacesAndNewlines)])
    }
}

extension Controller {
    /// Nil: listening. Otherwise the reason why not.
    /// `after`: a buffer with sound from before, whose microphone passes on without a gap.
    func beginGuest(app: String, name: String, after: AudioBuffer16k? = nil, send: @escaping ([String: Any]) -> Void) -> String? {
        guard session == nil, guest == nil else { return "busy" }
        guard Microphone.isAllowed else { return "microphone" }
        guard LiveTranscriber.isInstalled else { return "not ready" }
        let g = Guest(app: app, name: name, send: send)
        guard startMicrophone(into: g.audio) else { return "microphone" }
        if let after { g.audio.begin(with: after.forget()) }
        guest = g; g.send(["state": "listening"])
        show(g); overlay.show(); overlay.guest?()
        listen(for: g)
        return nil
    }
    private func show(_ g: Guest) {
        overlay.guest = { [weak self, weak g] in guard let self, let g else { return }; self.overlay.model.guest = g.name; self.overlay.model.state = .init() }
    }
    private func listen(for g: Guest) {
        watchLevel(of: g.audio)
        let run = g.run, audio = g.audio
        /// Only while this is still the same stretch of listening.
        @Sendable func now(_ act: @escaping @MainActor () -> Void) { DispatchQueue.main.async { MainActor.assumeIsolated { if g.run == run { act() } } } }
        g.task = Task { [weak self] in
            do {
                try await self?.transcribe(audio, onPause: { s, m in now { g.quiet(s, mark: m) } }) { u in now { g.heard(u) } }
                now { g.end("stopped"); self?.leave(g) }
            } catch { now { g.end("failed"); self?.leave(g) } }
        }
    }
    /// A tap: the user dictates, and the app waits. The microphone keeps running for the dictation.
    func pauseGuest() {
        guard let g = guest, !g.paused else { return }
        guard g.isListening else { return endGuest("dictation") }
        g.pause(); levelTimer?.invalidate(); overlay.guest = nil; overlay.model.guest = nil
    }
    /// The dictation is over, so the app hears the user again.
    func resumeGuest() {
        guard let g = guest, g.paused, session == nil, !holdIsOpen else { return }
        let a = AudioBuffer16k()
        guard startMicrophone(into: a) else { return endGuest("microphone") }
        g.audio = a; g.paused = false; g.send(["state": "resumed"])
        show(g)
        // A notice about the dictation is read first.
        if overlay.model.notice == nil { overlay.show(); overlay.guest?() }
        listen(for: g)
    }
    /// `stopped`: the last words are still delivered. Any other reason ends it at once.
    func endGuest(_ reason: String) {
        guard let g = guest else { return }
        // The microphone and the pill belong to the dictation now.
        if g.paused { g.end(reason); guest = nil; return }
        if reason == "stopped" { g.finishing = true; stopMicrophone(); g.audio.finish(); overlay.model.state.listening = false; return }
        g.end(reason); g.task?.cancel(); g.audio.finish()
        // The user's dictation takes over the running microphone.
        leave(g, microphoneStays: reason == "dictation")
    }
    private func leave(_ g: Guest, microphoneStays: Bool = false) {
        guard guest === g else { return }
        if !microphoneStays { stopMicrophone() }
        guest = nil
        overlay.guest = nil; overlay.model.guest = nil; overlay.close()
    }
}
