import AppKit
import SwiftUI
import AVFoundation
import FluidAudio

// Test mode: plays a recording into the real pipeline at real speed.
//   Speechfield --simulate file.wav [--pid N]
if let i = CommandLine.arguments.firstIndex(of: "--simulate") {
    setvbuf(stdout, nil, _IOLBF, 0)
    let args = CommandLine.arguments
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: args[i + 1]), commonFormat: .pcmFormatFloat32, interleaved: false)
    let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: pcm)
    let samples = Array(UnsafeBufferPointer(start: pcm.floatChannelData![0], count: Int(pcm.frameLength)))
    var target: FieldTarget?
    if let p = args.firstIndex(of: "--pid"), let pid = pid_t(args[p + 1]) {
        for _ in 0..<20 { if case .none = FieldTarget.current(pid: pid) { usleep(150_000) } else { break } }
        if args.contains("--back") { print("switch now"); sleep(3) }
        switch FieldTarget.current(pid: pid) {
        case .field(let f): target = f; print("target: \(f.appName)")
        case .password: print("password field, refused"); exit(2)
        case .none: print("no text field found"); exit(3)
        }
    }
    _ = Learner.shared
    if args.contains("--front"), let target { FieldTarget.testFront = target.pid }
    if let f = args.firstIndex(of: "--front-until") { FieldTarget.testFront = target?.pid; DispatchQueue.main.asyncAfter(deadline: .now() + Double(args[f + 1])!) { print("left the app"); FieldTarget.testFront = 1 } }
    // A browser behind the other windows believes it is in front for the whole test.
    if args.contains("--awake"), let target { FieldTarget.testFront = target.pid; Thread.detachNewThread { _ = BackgroundFocus.with(target.element, pid: target.pid, again: 120) {} }; usleep(300_000) }
    let session = DictationSession(target: target)
    // The run loop below must own the main thread, so nothing here may be awaited.
    let myVoice = args.contains("--only-me") ? Voices.shared.allowed.flatMap(\.prints) : []
    let t0 = Date()
    session.log = { print(String(format: "%5.1fs ", Date().timeIntervalSince(t0)) + $0) }
    session.onEnd = { text, error in print("RESULT: \(text)"); if let error { print("ERROR: \(error)") }
        if args.contains("--learn"), error == nil, session.field != nil {
            Learner.shared.log = { print($0) }
            Learner.shared.onDone = { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { Vocabulary.shared.terms.forEach { print("TERM " + $0.line) }; History.shared.flush(); FullModel.shared.shutDown(); exit(0) } }
            print("watching"); return
        }
        History.shared.flush(); FullModel.shared.shutDown(); exit(error == nil ? 0 : 1) }
    if let v = ProcessInfo.processInfo.environment["SPRECHFELD_VOCABULARY"] { Vocabulary.shared.apply(Vocabulary.parse(try String(contentsOfFile: v, encoding: .utf8))) }
    if target == nil { session.discardOutput() }
    if let l = args.firstIndex(of: "--loudness"), let v = Float(args[l + 1]) { Remnants.remember(v, "test") }
    session.run(LiveTranscriber(), clean: true, useFull: !args.contains("--nano"),
                allowed: myVoice, others: Voices.shared.others.flatMap(\.prints),
                languages: Set(args.firstIndex(of: "--language").map { args[$0 + 1].components(separatedBy: "+") } ?? []), playing: args.contains("--playing"), microphone: args.contains("--loudness") ? "test" : "")
    if let p = args.firstIndex(of: "--phantom"), let at = Double(args[p + 1]) {
        DispatchQueue.global().asyncAfter(deadline: .now() + at) { session.testGuess("Okay") }
        DispatchQueue.global().asyncAfter(deadline: .now() + at + 0.4) { session.testGuess("") }
    }
    if let m = args.firstIndex(of: "--move"), let pid = pid_t(args[m + 1]) {
        DispatchQueue.global().asyncAfter(deadline: .now() + (args.firstIndex(of: "--at").flatMap { Double(args[$0 + 1]) } ?? 7)) {
            if FieldTarget.testFront != nil || args.contains("--moved-front") { FieldTarget.testFront = pid }
            if case .field(let f) = FieldTarget.current(pid: pid) { print("move: \(session.move(to: f)), again: \(session.move(to: f))") } else { print("move: no field") }
        }
    }
    for c in args.indices where args[c] == "--click" || args[c] == "--leave" {
        DispatchQueue.global().asyncAfter(deadline: .now() + Double(args[c + 1])!) { print(args[c]); args[c] == "--click" ? session.clicked() : session.stopForGood() }
    }
    // The user types, deletes or pastes something at that moment.
    if let k = args.firstIndex(of: "--typed"), let at = Double(args[k + 1]) { DispatchQueue.global().asyncAfter(deadline: .now() + at) { ReturnKey.typed = Date() } }
    if let r = args.firstIndex(of: "--return"), let at = Double(args[r + 1]) {
        DispatchQueue.global().asyncAfter(deadline: .now() + at) { print("Return pressed"); session.returnPressed(held: true, args.contains("--shift") ? .maskShift : []) }
    }
    Thread.detachNewThread {
        for s in stride(from: 0, to: samples.count, by: 800) {
            session.audio.append(Array(samples[s..<min(s + 800, samples.count)])); usleep(50_000)
        }
        session.stopListening()
        sleep(12); print("text still waiting after 8 s"); session.abandon()
    }
    RunLoop.main.run()
}

// Test mode: the frame and the shimmer over the last words of a field.  --glow <pid> <seconds> <words> [<words>…], half a second each
if let i = CommandLine.arguments.firstIndex(of: "--glow"), let pid = pid_t(CommandLine.arguments[i + 1]) {
    setvbuf(stdout, nil, _IOLBF, 0); let a = CommandLine.arguments
    NSApplication.shared.setActivationPolicy(.prohibited); FieldOutline.shownInTests = true
    guard case .field(let f) = FieldTarget.current(pid: pid) else { print("no field"); exit(3) }
    let o = FieldOutline(); o.follow(f)
    for (k, w) in a[(i + 3)...].enumerated() { DispatchQueue.main.asyncAfter(deadline: .now() + 1 + Double(k) * 0.5) { let t = Date(); print(w, f.places(of: w), "in", Int(Date().timeIntervalSince(t) * 1000), "ms"); o.guess = w } }
    DispatchQueue.main.asyncAfter(deadline: .now() + Double(a[i + 2])!) { exit(0) }
    print("panel", o.panel.windowNumber); NSApp.run()
}

// Test mode: the real shortcut, with a file in place of the microphone and a named app in front.
//   Speechfield --presses <file.wav> <pid> <seconds,seconds,…> [--x seconds] [--other pid --from seconds]
if let i = CommandLine.arguments.firstIndex(of: "--presses") {
    setvbuf(stdout, nil, _IOLBF, 0)
    let a = CommandLine.arguments, file = try AVAudioFile(forReading: URL(fileURLWithPath: a[i + 1]), commonFormat: .pcmFormatFloat32, interleaved: false)
    let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: pcm)
    Microphone.testSound = Array(UnsafeBufferPointer(start: pcm.floatChannelData![0], count: Int(pcm.frameLength)))
    FieldTarget.testFront = pid_t(a[i + 2])
    let c = Controller(), times = a[i + 3].components(separatedBy: ",").compactMap(Double.init), t0 = Date()
    func at(_ t: Double, _ what: String, _ act: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + t) { MainActor.assumeIsolated {
            act(); let m = c.overlay.model
            print(String(format: "%5.1fs %@: listening %@, pill %@, lost %@, waiting %d, notice %@", Date().timeIntervalSince(t0), what, "\(c.dictating)", "\(c.overlay.panel.isVisible)", "\(m.state.lost)", m.state.waiting, m.notice ?? "-"))
        } }
    }
    for t in times { at(t, "PRESS") { c.press() } }
    if let x = a.firstIndex(of: "--x") { at(Double(a[x + 1])!, "X") { c.overlayButton() } }
    if let o = a.firstIndex(of: "--other"), let f = a.firstIndex(of: "--from") { at(Double(a[f + 1])!, "other app in front") { FieldTarget.testFront = pid_t(a[o + 1]) } }
    let end = a.firstIndex(of: "--until").map { Double(a[$0 + 1])! } ?? times.last! + 4
    for t in stride(from: 1.5, to: end, by: 3) { at(t, "state") {} }
    at(end, "end") { History.shared.flush(); FullModel.shared.shutDown(); exit(0) }
    RunLoop.main.run()
}

// Test mode: another app listens, with a file in place of the microphone. The socket comes from SPRECHFELD_SOCKET.
//   Speechfield --guest <file.wav> <pid of a field> <seconds> [--yes | --no] [--press s] [--toggle s] [--x s] [--notice s] [--revoke s]
//     [--key from-to] a real key, F20, with key repeat; [--opt] as ⌥F20, whose ⌥ is let go first
if let i = CommandLine.arguments.firstIndex(of: "--guest") {
    setvbuf(stdout, nil, _IOLBF, 0)
    guard ProcessInfo.processInfo.environment["SPRECHFELD_SOCKET"] != nil else { print("SPRECHFELD_SOCKET is missing"); exit(2) }
    let a = CommandLine.arguments, file = try AVAudioFile(forReading: URL(fileURLWithPath: a[i + 1]), commonFormat: .pcmFormatFloat32, interleaved: false)
    let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: pcm)
    Microphone.testSound = Array(UnsafeBufferPointer(start: pcm.floatChannelData![0], count: Int(pcm.frameLength)))
    FieldTarget.testFront = pid_t(a[i + 2])
    AppAccess.testAnswer = a.contains("--yes")
    let c = Controller(), t0 = Date(); AppAccess.shared.start(c)
    func at(_ o: String, _ act: @escaping @MainActor () -> Void) {
        for k in a.indices where a[k] == o { DispatchQueue.main.asyncAfter(deadline: .now() + Double(a[k + 1])!) { MainActor.assumeIsolated { act(); print(String(format: "%5.2fs %@", Date().timeIntervalSince(t0), o)) } } }
    }
    at("--press") { c.press() }; at("--toggle") { c.toggle() }; at("--x") { c.overlayButton() }; at("--notice") { c.overlay.notice("Something else", seconds: 1) }
    at("--revoke") { AppAccess.shared.apps.forEach { AppAccess.shared.set($0.id, allowed: false) } }
    Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in MainActor.assumeIsolated {
        let m = c.overlay.model
        print(String(format: "%5.2fs state: guest %@, dictating %@, pill %@ '%@', in history %d", Date().timeIntervalSince(t0), c.guest?.name ?? "-", "\(c.dictating)", "\(c.overlay.panel.isVisible)", m.notice ?? m.guest.map { "Listening for " + $0 } ?? m.state.target ?? "-", History.shared.entries.count))
    } }
    if a.contains("--key") {
        let opt = a.contains("--opt"), f20 = Shortcut(keyCode: 90, modifiers: opt ? UInt32(2048) : 0, name: "F20")
        print("refused:", HotKeys.shared.register([Shortcut(keyCode: 80, modifiers: 0, name: "F19"), f20]).map(\.name))
        HotKeys.shared.onPress = { k in let t = Date(); c.press(key: k); print(String(format: "%5.2fs pressed %d, took %.0f ms", Date().timeIntervalSince(t0), k, Date().timeIntervalSince(t) * 1000)) }
        HotKeys.shared.onRelease = { print(String(format: "%5.2fs released", Date().timeIntervalSince(t0))); c.notHeld() }
        var keys: [(at: Double, send: () -> Void)] = []
        func post(_ k: CGKeyCode, _ down: Bool, _ t: Double, again: Bool = false) {
            keys.append((t, {
                let e = CGEvent(keyboardEventSource: CGEventSource(stateID: .hidSystemState), virtualKey: k, keyDown: down)
                e?.flags = opt && (k == 90 || down) ? .maskAlternate : []; if again { e?.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
                e?.post(tap: .cghidEventTap)
                if !again { print(String(format: "%5.2fs key %d %@", Date().timeIntervalSince(t0), k, down ? "down" : "up")) }
            }))
        }
        for k in a.indices where a[k] == "--key" {
            let p = a[k + 1].components(separatedBy: "-").compactMap(Double.init)
            if opt { post(58, true, p[0] - 0.05); post(58, false, p[1] - 0.05) }
            post(90, true, p[0]); post(90, false, p[1])
            for r in stride(from: p[0] + 0.4, to: p[1] - 0.1, by: 0.1) { post(90, true, r, again: true) }
        }
        // One after the other: timers may come late and in another order.
        let list = keys.sorted { $0.at < $1.at }
        Thread.detachNewThread { for k in list { usleep(UInt32(max(0, k.at - Date().timeIntervalSince(t0)) * 1e6)); k.send() } }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + Double(a[i + 3])!) { print("apps", AppAccess.shared.apps.map { "\($0.id) \($0.name) \($0.allowed)" }); History.shared.flush(); FullModel.shared.shutDown(); exit(0) }
    if a.contains("--key") { NSApplication.shared.setActivationPolicy(.prohibited); NSApp.run() }
    RunLoop.main.run()
}

// Test mode: Return at many moments around the end of a sentence, in the field app of the test folder.
//   Speechfield --enters <file.wav> <pid> <ends of the sentences,…> <seconds after the end,…>
if let i = CommandLine.arguments.firstIndex(of: "--enters") {
    setvbuf(stdout, nil, _IOLBF, 0)
    let a = CommandLine.arguments, file = try AVAudioFile(forReading: URL(fileURLWithPath: a[i + 1]), commonFormat: .pcmFormatFloat32, interleaved: false)
    let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: pcm)
    let all = Array(UnsafeBufferPointer(start: pcm.floatChannelData![0], count: Int(pcm.frameLength)))
    func numbers(_ s: String) -> [Double] { s.components(separatedBy: ",").compactMap(Double.init) }
    let ends = numbers(a[i + 3]), after = numbers(a[i + 4]), delay = 0.1      // a microphone hands its sound over a little late
    FieldTarget.testFront = pid_t(a[i + 2]); Microphone.testSound = []
    let c = Controller()
    Task { @MainActor in
        for d in after { for (k, end) in ends.enumerated() {
            let from = k == 0 ? 0 : Int((ends[k - 1] + 0.12) * 16000), to = min(all.count, Int((end + 0.1) * 16000))
            Microphone.testSound = [Float](repeating: 0.0003, count: Int(delay * 16000)) + all[from..<to] + (0..<64000).map { _ in Float.random(in: -0.0006...0.0006) }
            c.press()
            try? await Task.sleep(for: .seconds(Double(to - from) / 16000 - 0.1 + d))
            guard c.session != nil else { print("no session"); continue }
            let t = Date(); c.session?.returnPressed(held: true)
            while c.session != nil, Date().timeIntervalSince(t) < 5 { try? await Task.sleep(for: .milliseconds(20)) }
            print(String(format: "  after %.1f s, sentence %d, ended %.2f s later, notice %@", d, k, Date().timeIntervalSince(t), c.overlay.model.notice ?? "-"))
            if c.session != nil { print("  STILL RUNNING"); c.toggle(); try? await Task.sleep(for: .seconds(1)) }
            try? await Task.sleep(for: .milliseconds(300))
        } }
        FullModel.shared.shutDown(); exit(0)
    }
    RunLoop.main.run()
}

// Test mode: Speechfield --learn-from <transcript> <corrected field text> [...more pairs]
if let i = CommandLine.arguments.firstIndex(of: "--learn-from") {
    let a = Array(CommandLine.arguments[(i + 1)...])
    Learner.shared.log = { print("  " + $0) }
    Vocabulary.shared.reload(); RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    for k in stride(from: 0, to: a.count - 1, by: 2) {
        // "before | dictated": what the field already held.
        let p = a[k].components(separatedBy: " | "), said = p.last!
        print(a[k], "=>", a[k + 1], Learner.fixes(from: said, to: a[k + 1]).map { "\($0.heard)→\($0.word)" })
        Learner.shared.learn(transcript: said, before: p.count > 1 ? p[0] : "", after: a[k + 1]); RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }
    Vocabulary.shared.terms.forEach { print("TERM " + $0.line) }
    exit(0)
}

// Test mode: the prompt for the user's own AI.
if CommandLine.arguments.contains("--prompt") { print(WordList.prompt()); exit(0) }
// Test mode: a stretch that is read a second time must not write its first words again.
if CommandLine.arguments.contains("--test-again") {
    func check(_ written: String, _ text: String, _ want: String) {
        let got = WordCommitter.dropping(WordCommitter.words(written).map(WordCommitter.norm), from: text)
        print(got == want ? "ok   " : "FAIL ", "…\(written) + \(text) =>", got)
    }
    check("that triggered the process", "Process.", ""); check("that triggered the process", "the process. At that moment", "At that moment")
    check("that triggered the process", "Good the process. At that", "At that"); check("for other applications", "Application.", "")
    check("for other applications", "applications. The next one", "The next one"); check("we go home", "Then we stay.", "Then we stay.")
    check("it is", "It was fine.", "It was fine."); check("no proper dugout at all", "At all. He walked up", "He walked up")
    check("", "Hello there.", "Hello there."); check("das ist gut", "Gut. Gut, dann weiter", "Gut, dann weiter")
    exit(0)
}
// Test mode: editing words in the vocabulary.
if CommandLine.arguments.contains("--test-edit") {
    func check(_ name: String, _ t: Term, _ old: String?, _ want: [String]) {
        var l = Vocabulary.parse("Vorsaint = for saint\nTAIS = tice\n! Foo\nUlanzi"); Vocabulary.put(t, in: &l, replacing: old)
        print(l.map(\.line) == want ? "ok   " : "FAIL ", name, l.map(\.line))
    }
    check("new spelling", Term(word: "Vorssaint", heardAs: ["for saint"]), "Vorsaint", ["Vorssaint = for saint", "TAIS = tice", "! Foo", "Ulanzi"])
    check("only heard as", Term(word: "Vorsaint", heardAs: ["four"]), "Vorsaint", ["Vorsaint = four", "TAIS = tice", "! Foo", "Ulanzi"])
    check("capital letter", Term(word: "Tais", heardAs: ["tice"]), "TAIS", ["Vorsaint = for saint", "Tais = tice", "! Foo", "Ulanzi"])
    check("into an existing one", Term(word: "TAIS", heardAs: ["thais"]), "Ulanzi", ["Vorsaint = for saint", "! Foo", "TAIS = thais, tice"])
    check("into a removed one", Term(word: "Foo", heardAs: []), "Ulanzi", ["Vorsaint = for saint", "TAIS = tice", "Foo"])
    check("a removed one again", Term(word: "Foo", heardAs: []), nil, ["Vorsaint = for saint", "TAIS = tice", "Foo", "Ulanzi"])
    check("a new one", Term(word: "Bar", heardAs: []), nil, ["Vorsaint = for saint", "TAIS = tice", "! Foo", "Ulanzi", "Bar"])
    exit(0)
}

// Test mode: when the question for support comes, day by day.  Speechfield --thanks
if CommandLine.arguments.contains("--thanks") {
    let start = Date(), suite = "sprechfeld-thanks-test"
    func run(_ name: String, uses: Int = 20, quiet: Bool = true, _ answer: (Thanks, Date) -> Void) {
        let p = UserDefaults(suiteName: suite)!; p.removePersistentDomain(forName: suite)
        let t = Thanks(p); var days: [Int] = []
        for _ in 0..<uses { t.dictated(now: start) }
        for d in 0..<1500 { let now = start + Double(d) * 86_400 + 60; t.panelOpens(quiet: quiet, now: now); if t.isShown { days.append(d); answer(t, now) } }
        print(name, days); p.removePersistentDomain(forName: suite)
    }
    run("later:") { $0.later(now: $1) }
    run("unanswered:") { _, _ in }
    run("never:") { t, _ in t.never() }
    run("supported:") { $0.support(now: $1, open: false) }
    run("hardly used:", uses: 19) { _, _ in }
    run("busy panel:", quiet: false) { _, _ in }
    exit(0)
}
// Test mode: Speechfield --read-words <file with an AI's answer>
if let i = CommandLine.arguments.firstIndex(of: "--read-words") {
    Vocabulary.shared.reload(); RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    let found = WordList.read(try String(contentsOfFile: CommandLine.arguments[i + 1], encoding: .utf8), into: Vocabulary.shared)
    found.forEach { print("NEW " + $0.line) }
    Vocabulary.shared.add(found); RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    Vocabulary.shared.terms.forEach { print("TERM " + $0.line) }
    CommandLine.arguments.dropFirst(i + 2).forEach { print($0, "=>", Vocabulary.shared.correct($0)) }
    exit(0)
}

// Test mode: Speechfield --file <recordings or folders> [--name "Speaker 1=Anna"]
if let i = CommandLine.arguments.firstIndex(of: "--file") {
    let t = Date(), rest = Array(CommandLine.arguments[(i + 1)...]), n = rest.firstIndex(of: "--name") ?? rest.count
    // SPRECHFELD_STOP=<seconds>: presses Stop, then transcribes everything again.
    if let s = ProcessInfo.processInfo.environment["SPRECHFELD_STOP"].flatMap(Double.init) {
        var pressed = Date()
        Task { @MainActor in try? await Task.sleep(for: .seconds(s)); print("stop at:", Recordings.shared.progress ?? "-"); pressed = Date(); Recordings.shared.stop() }
        let r = await Recordings.shared.run(rest[..<n].map { URL(fileURLWithPath: $0) }, clean: true)
        print(String(format: "stopped %@ after %.2f s, written %d", "\(r.stopped)", Date().timeIntervalSince(pressed), r.written.count), r.failures)
        if ProcessInfo.processInfo.environment["SPRECHFELD_ONCE"] != nil { FullModel.shared.shutDown(); exit(0) }
    }
    let r = await Recordings.shared.run(rest[..<n].map { URL(fileURLWithPath: $0) }, clean: true)
    print(String(format: "%.1fs, written %d, skipped %d ", Date().timeIntervalSince(t), r.written.count, r.skipped), r.failures)
    if let v = ProcessInfo.processInfo.environment["SPRECHFELD_VOCABULARY"] { Vocabulary.shared.apply(Vocabulary.parse(try String(contentsOfFile: v, encoding: .utf8))) }
    for x in rest.dropFirst(n + 1) {
        let p = x.split(separator: "=").map(String.init)
        if let u = Recordings.shared.unknown.first(where: { $0.label == p[0] }) { Recordings.shared.name(u, p[1]) }
    }
    for u in r.written { print("--- \(u.lastPathComponent)\n" + ((try? String(contentsOf: u, encoding: .utf8)) ?? "")) }
    FullModel.shared.shutDown(); exit(0)
}
// Build step: Speechfield --icon <iconset folder>
if let i = CommandLine.arguments.firstIndex(of: "--icon") {
    for (n, s) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
        let name = "icon_\(n)x\(n)\(s == 2 ? "@2x" : "").png"
        try Mark.appIcon(CGFloat(n * s)).representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]).appendingPathComponent(name))
    }
    exit(0)
}
// Design check: Speechfield --render <folder>
if let i = CommandLine.arguments.firstIndex(of: "--render") { if CommandLine.arguments.contains("--update") { await Updater.shared.check(manual: true) }; try renderViews(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])); exit(0) }

// Build step: downloads the speaker models into <folder>.
if let i = CommandLine.arguments.firstIndex(of: "--fetch-voices") {
    _ = try await OfflineDiarizerModels.load(from: URL(fileURLWithPath: CommandLine.arguments[i + 1])); exit(0)
}
// Test mode: are remote buttons recognisable on this macOS, and are reserved keys refused?
if CommandLine.arguments.contains("--keys") {
    print("device lookup available:", RemoteKeys.isSupported)
    print("⌘C refused:", Shortcut(keyCode: 8, modifiers: 256, name: "⌘ C").isReserved)
    let u = Shortcut(.init(media: false, code: 8, modifiers: 256, device: "Ulanzi Dial")), p = Shortcut(.init(media: true, code: 16, modifiers: 0, device: "Ulanzi Dial"))
    print(u.name, u.isReserved, "|", p.name, p.isReserved, "|", try JSONDecoder().decode(Shortcut.self, from: JSONEncoder().encode(p)) == p); exit(0)
}
// Test mode: fn alone counts, fn with another key does not. Nothing is posted, the events go straight to our own handler.
if CommandLine.arguments.contains("--fn") {
    var count = 0, got: RemoteKeys.Press?
    let k = RemoteKeys.shared, fn: CGEventFlags = .maskSecondaryFn
    func wait(_ t: Double) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
    func send(_ type: CGEventType, _ code: CGKeyCode, _ f: CGEventFlags = []) { let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: type != .keyUp)!; e.type = type; e.flags = f; _ = k.handle(type, e) }
    func say(_ what: String, _ want: Int) { wait(0.05); print(count == want ? "ok   " : "WRONG", what, count); count = 0 }
    var key: UInt32 = 0; k.onFn = { key = $0; _ = $1; count += 1 }; k.listen(for: [Shortcut(keyCode: 63, modifiers: 0, name: "fn").press!])
    func down() { send(.flagsChanged, 63, fn) }; func up() { send(.flagsChanged, 63) }
    down(); wait(0.1); say("nothing while it is down", 0); up(); say("tap", 1)
    down(); wait(0.05); up(); down(); wait(0.05); up(); say("two taps", 2)
    down(); send(.keyDown, 123, fn); up(); say("fn ←", 0)
    down(); wait(0.7); send(.keyDown, 51, fn); up(); say("fn delete after a while", 0)
    down(); send(.flagsChanged, 56, [fn, .maskShift]); send(.flagsChanged, 56, fn); up(); say("fn ⇧", 0)
    send(.flagsChanged, 59, .maskControl); send(.flagsChanged, 63, [fn, .maskControl]); send(.flagsChanged, 63, .maskControl); send(.flagsChanged, 59); say("⌃ fn", 0)
    down(); send(.keyDown, 179); up(); say("🌐 reporting itself", 1)
    send(.keyDown, 123, [fn, .maskNumericPad]); say("an arrow key alone", 0)
    down(); wait(0.7); say("held, nobody waits", 0); wait(0.5); up(); say("let go after a long time", 0)
    k.fnHolds = { true }; down(); wait(0.3); say("held, an app waits: not yet", 0); wait(0.3); say("held, an app waits", 1); up(); say("letting go adds nothing", 0)
    k.listen(for: []); k.record { got = $0 }; down(); up(); wait(0.1); k.record(nil)
    let s = got.map { Shortcut($0) }; print("recorded:", s?.name ?? "nothing", "| reserved:", s?.isReserved ?? true, "| saved and read:", try JSONDecoder().decode(Shortcut.self, from: JSONEncoder().encode(s!)).press == s!.press, "| clash:", Clash.find(s!)?.text ?? "none")
    down(); up(); say("nothing recorded, nothing wanted", 0)
    for code in [CGKeyCode(49), 2, 41, 36] {
        k.record { got = $0 }; down(); send(.keyDown, code, fn); up(); wait(0.1); k.record(nil)
        let s = Shortcut(got!); print("recorded:", s.name, "| reserved:", s.isReserved, "| clash:", Clash.find(s)?.text ?? "none")
        k.listen(for: [s.press!]); down(); send(.keyDown, code, fn); up(); wait(0.05); say("\(s.name), key \(key)", 1)
        send(.keyDown, code); say("the key without fn", 0); down(); up(); say("fn without the key", 0); k.listen(for: [])
    }
    got = nil; k.record { got = $0 }; send(.keyDown, 123, [fn, .maskNumericPad]); send(.keyDown, 49); wait(0.1); k.record(nil); print("arrow and plain space are not recorded:", got == nil)
    for n in [0, 1, 2, 3] { print("fn set to \(n):", Clash.find(Shortcut(keyCode: 63, modifiers: 0, name: "fn"), fn: n)?.text ?? "no message") }
    // The pill shows two lines of 260 points.
    for n in [1, 2, 3, 9] { show(Clash.find(Shortcut(keyCode: 63, modifiers: 0, name: "fn"), fn: n)!.text) }
    func show(_ t: String) { let h = NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .medium)]).boundingRect(with: NSSize(width: 260, height: 900), options: .usesLineFragmentOrigin).height; print(h < 32 ? "fits    " : "TOO LONG", t) }
    for (key, m, name) in [(49, 4096, "⌃ Space"), (49, 6144, "⌃⌥ Space"), (124, 4096, "⌃ →"), (125, 4096, "⌃ ↓"), (49, 4352, "⌃⌘ Space"), (50, 2304, "⌥⌘ <"), (45, Shortcut.fnBit, "fn N"), (14, Shortcut.fnBit, "fn E"), (2, Shortcut.fnBit, "fn D")] {
        show(Clash.find(Shortcut(keyCode: UInt32(key), modifiers: UInt32(m), name: name))?.text ?? "\(name): no message")
    }
    func c(_ key: Int, _ m: Int, _ name: String, _ changed: [String: Any] = [:]) { print(name, "→", (changed.isEmpty ? Clash.find(Shortcut(keyCode: UInt32(key), modifiers: UInt32(m), name: name)) : Clash.find(Shortcut(keyCode: UInt32(key), modifiers: UInt32(m), name: name), changed: changed))?.text ?? "no message") }
    c(49, 2048, "⌥ Space"); c(49, 4096, "⌃ Space"); c(49, 256, "⌘ Space"); c(103, 0, "F11"); c(126, 4096, "⌃ ↑"); c(96, 0, "F5"); c(8, Shortcut.fnBit, "fn C"); c(50, 2304, "⌥⌘ <"); c(1, 4096, "⌃ S")
    c(49, 4096, "⌃ Space, moved to Spotlight", ["60": ["enabled": 1, "value": ["parameters": [32, 49, 786432]]], "64": ["enabled": 1, "value": ["parameters": [32, 49, 262144]]]]); exit(0)
}
// Test mode: the recorder's window at first and after a refused key, as pictures. It never appears.  Speechfield --refused <folder>
if let i = CommandLine.arguments.firstIndex(of: "--refused") {
    NSApplication.shared.setActivationPolicy(.prohibited)
    for (name, code, flags) in [("first", nil, CGEventFlags()), ("space", CGKeyCode(49), []), ("command-c", 8, .maskCommand)] as [(String, CGKeyCode?, CGEventFlags)] {
        let a = Controller.recorder(main: false); a.layout()
        if let code { let e = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!; e.flags = flags; Controller.refuse(a, NSEvent(cgEvent: e)!) }
        let v = a.window.contentView!, b = v.bitmapImageRepForCachingDisplay(in: v.bounds)!; v.cacheDisplay(in: v.bounds, to: b)
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: b); NSGraphicsContext.current!.compositingOperation = .destinationOver
        (a.window.effectiveAppearance.name == .aqua ? NSColor.white : .darkGray).set(); v.bounds.fill(using: .destinationOver)
        try b.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]).appendingPathComponent("\(name).png"))
        print(name, v.bounds.size, a.accessoryView?.toolTip ?? "no hint")
    }
    exit(0)
}
// Test mode: what "Report a problem…" opens. Nothing is opened.
if CommandLine.arguments.contains("--report") {
    let u = Report.page(useFull: true), back = URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "body" }!.value!
    print(u.absoluteString, "\n\n" + back, "\n\narrives unchanged:", back == Report.text(useFull: true), "| length:", u.absoluteString.count); exit(0)
}
// Test mode: how often the panel's menus are drawn again during a download. The window stays invisible.
if CommandLine.arguments.contains("--redraws") {
    NSApplication.shared.setActivationPolicy(.prohibited)
    let c = Controller(), w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 500), styleMask: .borderless, backing: .buffered, defer: false)
    w.alphaValue = 0; w.ignoresMouseEvents = true; w.contentView = NSHostingView(rootView: PanelView(c: c) {}); w.orderBack(nil)
    func wait(_ t: Double) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
    wait(1); print("drawn at first:", StillCount.drawn); StillCount.drawn = 0
    for p in 1...20 { for _ in 0..<3 { Models.shared.progress(Models.part("nano"), p); wait(0.05) } }
    print("drawn again during 20 steps of the speech model:", StillCount.drawn); StillCount.drawn = 0
    for p in 1...20 { for _ in 0..<3 { Models.shared.progress(Models.part("full"), p); wait(0.05) } }
    print("drawn again during 20 steps of the GPU model:", StillCount.drawn); StillCount.drawn = 0
    c.glows.toggle(); wait(0.2); c.glows.toggle(); wait(0.2); print("drawn again after two changed settings:", StillCount.drawn); exit(0)
}
// Test mode: posts a media key with and without us listening for it.  Speechfield --swallow <media key code>
if let i = CommandLine.arguments.firstIndex(of: "--swallow"), let code = Int(CommandLine.arguments[i + 1]) {
    var hits = 0
    RemoteKeys.shared.onPress = { hits += 1 }
    func tapKey() {
        for state in [0x0a, 0x0b] {
            NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(state << 8)), timestamp: 0, windowNumber: 0, context: nil,
                               subtype: 8, data1: code << 16 | state << 8, data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
    }
    if CommandLine.arguments.contains("--record") {      // as in the app: a modal window opened from the main queue
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        DispatchQueue.main.async {
            let a = NSAlert(); a.messageText = "Test"; var got: RemoteKeys.Press?
            RemoteKeys.shared.record { p in got = p; NSApp.stopModal(withCode: .OK) }
            Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { _ in }
            Thread.detachNewThread { sleep(1); for st in [0x0a, 0x0b] { NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: .init(rawValue: UInt(st << 8)), timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: code << 16 | st << 8, data2: -1)?.cgEvent?.post(tap: .cghidEventTap) }; sleep(4); print("no result"); exit(1) }
            a.runModal(); a.window.orderOut(nil); print("recorded:", got.map { Shortcut($0).name } ?? "nothing"); exit(0)
        }
        app.run()
    }
    if CommandLine.arguments.contains("--free") { tapKey(); print("not listening, presses noticed:", hits); exit(0) }
    RemoteKeys.shared.listen(for: [.init(media: true, code: Int64(code), modifiers: 0, device: nil), .init(media: false, code: 12, modifiers: 0, device: nil, mouse: true)]); RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    tapKey(); print("listening, presses noticed:", hits)
    // Button 13 exists on no real mouse, so nothing else reacts to it.
    for t in [CGEventType.otherMouseDown, .otherMouseUp] {
        let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: CGEvent(source: nil)!.location, mouseButton: .center)!
        e.setIntegerValueField(.mouseEventButtonNumber, value: 12); e.post(tap: .cghidEventTap)
    }
    RunLoop.main.run(until: Date().addingTimeInterval(0.4)); print("mouse button too:", hits); exit(0)
}
// Design check: shows the indicator for three seconds.
if CommandLine.arguments.contains("--pill") {
    let app = NSApplication.shared; app.setActivationPolicy(.accessory)
    let o = Overlay {}; o.show(); o.model.state = .init(target: "Brave Browser")
    RunLoop.main.run(until: Date().addingTimeInterval(1)); print("start", o.panel.frame)
    // A drag by (-300, -200) that starts on the text, then a fresh indicator that should reopen there.
    func send(_ t: NSEvent.EventType, _ screen: NSPoint) {
        let p = o.panel.convertPoint(fromScreen: screen)
        o.panel.sendEvent(NSEvent.mouseEvent(with: t, location: p, modifierFlags: [], timestamp: 0, windowNumber: o.panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
    }
    let m = NSPoint(x: o.panel.frame.midX, y: o.panel.frame.midY)
    send(.leftMouseDown, m); send(.leftMouseDragged, NSPoint(x: m.x - 150, y: m.y - 90)); send(.leftMouseDragged, NSPoint(x: m.x - 300, y: m.y - 200)); send(.leftMouseUp, NSPoint(x: m.x - 300, y: m.y - 200))
    print("dragged", o.panel.frame); o.close()
    let again = Overlay {}; again.show(); again.model.state = .init(target: "Notes"); RunLoop.main.run(until: Date().addingTimeInterval(1))
    print("reopened", again.panel.frame, UserDefaults.standard.string(forKey: "pillTopCenter") ?? "not saved")
    UserDefaults.standard.removeObject(forKey: "pillTopCenter"); exit(0)
}
// Test mode: conversations between a known and an unknown voice.  Speechfield --gate <folder with one sub-folder per speaker>
if let i = CommandLine.arguments.firstIndex(of: "--gate") {
    setvbuf(stdout, nil, _IOLBF, 0)
    var seed: UInt64 = 7
    func random(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
    let root = URL(fileURLWithPath: CommandLine.arguments[i + 1]), fm = FileManager.default
    var people: [[Float]] = []
    for d in try fm.contentsOfDirectory(atPath: root.path).sorted() where !d.hasPrefix(".") {
        let files = (fm.enumerator(at: root.appendingPathComponent(d), includingPropertiesForKeys: nil)!.allObjects as! [URL]).filter { $0.pathExtension == "flac" }.sorted { $0.path < $1.path }
        people.append(try files.reduce(into: []) { if $0.count < 16000 * 75 { $0 += try FileTranscriber.samples($1) } })
    }
    struct Talk { var audio: [Float] = [], mine: [Bool?] = [], me: [Float] = [], other: [Float] = [], absent: [Float] = [] }
    var talks: [Talk] = []
    for (k, a) in people.enumerated() {
        var t = Talk(); t.me = VoicePrint.mean(try await VoicePrint.shared.prints(a, (0..<5).map { Double($0) * 3..<Double($0) * 3 + 3 }))
        let o = (k + 1 + random(people.count - 1)) % people.count, other = people[o]
        func voice(_ a: [Float]) async throws -> [Float] { VoicePrint.mean(try await VoicePrint.shared.prints(a, (0..<5).map { Double($0) * 3..<Double($0) * 3 + 3 })) }
        t.other = try await voice(other); t.absent = try await voice(people[(0..<people.count).first { $0 != k && $0 != o }!])
        var at = [16000 * 16, 16000 * 5]
        for turn in 0..<12 {
            let who = turn % 2, n = 16000 + random(16000 * 4), source = who == 0 ? a : other
            guard at[who] + n < source.count else { break }
            t.audio += source[at[who]..<(at[who] + n)]; t.mine += [Bool?](repeating: who == 0, count: n); at[who] += n
            let gap = [0, 3200, 8000, 20000][random(4)]
            t.audio += (0..<gap).map { _ in Float(random(100) - 50) / 50000 }; t.mine += [Bool?](repeating: nil, count: gap)
        }
        talks.append(t)
    }
    print("\(talks.count) conversations")
    typealias T = VoiceGate.Tuning
    let all: [(String, T)] = [("now", T()), ("other known", T()), ("someone else known", T()), ("never early", T(early: 0)), ("half seconds", T(hop: 8000, early: 0)), ("control", T(sure: -1))]
    for (name, tuning) in all where CommandLine.arguments.count < i + 3 || name.hasPrefix(CommandLine.arguments[i + 2]) {
        var kept = [0, 0], total = [0, 0], waited = 0.0, released = 0, prints = 0, early = 0; let clock = Date()
        for t in talks {
            var g = VoiceGate(allowed: [t.me], others: name.hasPrefix("other") ? [t.other] : name.hasPrefix("someone") ? [t.absent] : []); g.tuning = tuning
            var out: [Float] = []
            for s in stride(from: 0, to: t.audio.count, by: 1600) { out += await g.feed(Array(t.audio[s..<min(s + 1600, t.audio.count)]), finished: false) }
            out += await g.feed([], finished: true)
            for n in out.indices where abs(t.audio[n]) > 0.004 { if let m = t.mine[n] { total[m ? 0 : 1] += 1; if out[n] != 0 { kept[m ? 0 : 1] += 1 } } }
            waited += g.waited; released += g.released; prints += g.prints; early += g.early
        }
        print(String(format: "%@: own voice lost %.2f%%, other voice through %.2f%%, delay %.2f s, %d prints in %.0f s", name, 100 - 100 * Double(kept[0]) / Double(total[0]), 100 * Double(kept[1]) / Double(total[1]), waited / Double(released) / 16000, prints, Date().timeIntervalSince(clock)) + " kept \(kept) of \(total), early \(early)")
    }
    exit(0)
}
// Test mode: both models on the same recordings, as tab-separated lines.  Speechfield --compare <file with a path per line, optionally a tab and a language>
if let i = CommandLine.arguments.firstIndex(of: "--compare") {
    setvbuf(stdout, nil, _IOLBF, 0)
    let live = LiveTranscriber(); try await live.load()
    try await FullModel.shared.load()
    for (k, line) in try String(contentsOfFile: CommandLine.arguments[i + 1], encoding: .utf8).split(separator: "\n").map(String.init).enumerated() {
        let parts = line.components(separatedBy: "\t"), path = parts[0], language = parts.count > 1 ? parts[1] : nil, only = Set(language?.components(separatedBy: "+") ?? [])
        let a = try FileTranscriber.samples(URL(fileURLWithPath: path)), length = String(format: "%.2f", Double(a.count) / 16000)
        for full in k % 2 == 0 ? [true, false] : [false, true] {
            let t = Date()
            let text = full ? try await FullModel.shared.transcribe(a, language: only.count == 1 ? language : nil, clean: true, scripts: Scripts(languages: only))
                : try await live.nano(a, language: only.count == 1 ? language : nil, clean: true, scripts: Scripts(languages: only))
            print([full ? "gpu" : "nano", length, String(format: "%.3f", Date().timeIntervalSince(t)), path, language ?? "auto", text.replacingOccurrences(of: "\n", with: " ")].joined(separator: "\t"))
        }
    }
    FullModel.shared.shutDown(); exit(0)
}
// Test mode: a whole update from files instead of GitHub.
//   Speechfield --test-update <app to replace> <folder with zip and SHA256SUMS.txt> <version> <build> [--unnotarized]
if let i = CommandLine.arguments.firstIndex(of: "--test-update") {
    let a = CommandLine.arguments, app = URL(fileURLWithPath: a[i + 1]), folder = URL(fileURLWithPath: a[i + 2]), name = "Speechfield-\(a[i + 3])-\(a[i + 4]).zip"
    let r = Updater.Release(version: a[i + 3], build: a[i + 4], page: folder, zip: folder.appendingPathComponent(name), zipName: name, sums: folder.appendingPathComponent("SHA256SUMS.txt"), info: nil)
    let t = Date(), current = Bundle(url: app)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    do {
        let s = try await Updater.prepare(r, into: app, current: current, needsNotarization: !a.contains("--unnotarized")) { print("  " + $0) }
        try Updater.replace(app, with: s.app, keeping: s.work, asking: false); try FileManager.default.removeItem(at: s.work)
        print(String(format: "UPDATED %@ to %@ in %.1f s", current, s.build, Date().timeIntervalSince(t)))
    } catch { print("REFUSED: \(error.localizedDescription)") }
    exit(0)
}
// Test mode: changing the main shortcut. Leaves the saved one as it was.
if CommandLine.arguments.contains("--main-shortcut") {
    let d = UserDefaults.standard, keep = d.data(forKey: "mainShortcut"), more = d.data(forKey: "extraShortcuts"), c = Controller()
    let f = Shortcut(keyCode: 80, modifiers: 0, name: "F19"), mouse = Shortcut(.init(media: false, code: 3, modifiers: 0, device: nil, mouse: true))
    for s in [f, mouse, .optionSpace] {
        c.setMain(s); let again = Controller()
        print("main:", c.shortcut.name, "| after a restart:", again.shortcut.name, "| refused:", c.refused.map(\.name), "| others:", c.extras.map(\.name))
    }
    d.set(keep, forKey: "mainShortcut"); d.set(more, forKey: "extraShortcuts"); d.synchronize(); exit(0)
}
// Test mode: downloads the models.  SPRECHFELD_MODELS=<folder> Speechfield --fetch-models [part]
if let i = CommandLine.arguments.firstIndex(of: "--fetch-models") {
    let names = CommandLine.arguments.count > i + 1 ? [CommandLine.arguments[i + 1]] : Models.list.map(\.name)
    for n in names {
        let t = Date()
        do { try await Models.fetch(Models.part(n)) { print("  \($0)%") }; print(String(format: "FETCHED %@ in %.0f s", n, Date().timeIntervalSince(t))) }
        catch { print("FAILED \(n): \(error.localizedDescription)"); exit(1) }
    }
    exit(0)
}
// Test mode: the optional GPU model, from a fresh start.  SPRECHFELD_MODELS=<folder> Speechfield --test-full
if CommandLine.arguments.contains("--test-full") {
    let d = UserDefaults.standard, m = Models.shared
    for k in ["useFull", "wantsFull"] { d.removeObject(forKey: k) }
    func files() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: Models.root.path)) ?? []).sorted() }
    func wait(_ what: String, _ max: Double = 400, _ ok: () -> Bool) async { let t = Date(); while !ok(), Date().timeIntervalSince(t) < max { try? await Task.sleep(for: .milliseconds(50)) }; print(ok() ? "ok  " : "FAIL", what, "|", m.percent["full"] ?? -1, "%", files()) }
    if CommandLine.arguments.contains("--installed") { let c = Controller(); print(c.useFull ? "ok   an installed GPU model stays the choice" : "FAIL installed GPU model ignored"); exit(0) }
    let c = Controller()
    print(!c.useFull ? "ok  " : "FAIL", "a fresh start uses the Neural Engine; an update would fetch:", Models.needed(Models.list).map(\.name))
    c.useFull = true
    await wait("choosing GPU starts the download") { (m.percent["full"] ?? 0) >= 3 }
    print(Models.needed(Models.list).map(\.name).contains("full") ? "ok  " : "FAIL", "an update now includes the GPU model")
    c.removeFull(); await wait("cancelled, nothing left behind", 10) { !m.isLoadingFull && !files().contains { $0.hasPrefix("full") } && !c.useFull }
    c.downloadFull(); async let second = m.getFull()
    await wait("two requests, one download") { m.hasFull }
    print(await second && !c.useFull ? "ok  " : "FAIL", "the second request got the same model; the choice is unchanged")
    c.useFull = true; try? await Task.sleep(for: .seconds(4)); print(FullModel.shared.isAvailable ? "ok  " : "FAIL", "loaded on the GPU")
    if !CommandLine.arguments.contains("--keep") { c.removeFull(); await wait("removed", 20) { !m.hasFull && !files().contains { $0.hasPrefix("full") } && !FullModel.shared.isAvailable } }
    FullModel.shared.shutDown(); for k in ["useFull", "wantsFull"] { d.removeObject(forKey: k) }
    exit(0)
}
// Test mode: which releases are offered.  Speechfield --test-release <file with GitHub's answer> <current build>
if let i = CommandLine.arguments.firstIndex(of: "--test-release") {
    let r = Updater.release(from: try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[i + 1])), newerThan: CommandLine.arguments[i + 2])
    print(r.map { "offered: \($0.version) build \($0.build), \($0.zip.absoluteString)" } ?? "nothing offered"); exit(0)
}
// Test mode: the temporary place of downloaded apps, and a replaced app.  Speechfield --test-place <notarized copy, may be changed> <place to install>
if let i = CommandLine.arguments.firstIndex(of: "--test-place") {
    let app = URL(fileURLWithPath: CommandLine.arguments[i + 1]), place = URL(fileURLWithPath: CommandLine.arguments[i + 2])
    func marked(_ u: URL) -> Bool { getxattr(u.path, "com.apple.quarantine", nil, 0, 0, 0) >= 0 }
    // Only macOS itself may create the temporary place, so just the way back is asked here.
    let t = app
    print("marked:", marked(app), "| macOS answers with the path on disk:", Installation.original(of: t)?.path == app.path)
    do { try Installation.install(t, at: place); print("installed, marked:", marked(place)); try Installation.release(app); print("released, marked:", marked(app)) } catch { print("FAIL", error.localizedDescription) }
    let me = Bundle.main.executablePath!, before = Installation.wasReplaced
    try FileManager.default.copyItem(atPath: me, toPath: me + ".new"); rename(me + ".new", me)
    print("replaced before:", before, "| after:", Installation.wasReplaced); exit(0)
}
// Test mode: an update asked for during a dictation starts right after it. Installs nothing: a bare binary refuses.
if CommandLine.arguments.contains("--test-wait") {
    let u = Updater.shared; var busy = true, t = Date()
    u.isBusy = { busy }; u.notify = { s, b, _ in print(String(format: "%.2f s: ", Date().timeIntervalSince(t)) + s, b.map { "[\($0)]" } ?? "") }
    await u.check(manual: true); u.install(); print("waiting:", u.waiting)
    try? await Task.sleep(for: .seconds(2)); print("still waiting:", u.waiting); busy = false; t = Date()
    try? await Task.sleep(for: .seconds(2)); print("waiting:", u.waiting); exit(0)
}
// Test mode: does the panel close when another app comes to the front, and does the Dock answer?  Needs no clicks.
if CommandLine.arguments.contains("--test-away") {
    let a = NSApplication.shared; a.setActivationPolicy(.accessory)
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 60, height: 30), styleMask: .borderless, backing: .buffered, defer: false); w.alphaValue = 0.01; w.orderFrontRegardless()
    let p = NSPopover(), away = ClickAway(); p.animates = false; p.behavior = .transient; p.contentViewController = NSViewController(); p.contentViewController!.view = NSView(frame: NSRect(x: 0, y: 0, width: 80, height: 40))
    func pause(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    func post(_ app: NSRunningApplication?) { NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil, userInfo: app.map { [NSWorkspace.applicationUserInfoKey: $0] }); pause(0.2) }
    p.show(relativeTo: w.contentView!.bounds, of: w.contentView!, preferredEdge: .maxY); pause(0.3); print("open:", p.isShown)
    away.start(icon: { nil }) { p.close() }
    post(.current); print("own app comes to the front, still open:", p.isShown)
    post(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first); print("another app comes to the front, closed:", !p.isShown)
    let d = WindowsAside(); d.start(); print("trusted:", AXIsProcessTrusted(), "| Dock:", d.results.map(\.rawValue)); d.stop(); exit(0)
}
// Test mode: how soon after a press sound arrives. Reports timings only.
if CommandLine.arguments.contains("--mic") {
    func wait(_ t: Double) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
    func press(_ name: String, _ m: Microphone) {
        let b = AudioBuffer16k(), t = Date(); var first: Double?, n = 0
        do { try m.start(into: b) } catch { return print(name, error) }
        let back = Date().timeIntervalSince(t)
        while Date().timeIntervalSince(t) < 3 { wait(0.005); let c = b.take().0.count; if c > 0, first == nil { first = Date().timeIntervalSince(t) }; n += c }
        m.stop(); print(String(format: "%@: call %.0f ms, first sound %.0f ms, %.2f s of 3 s recorded", name, back * 1000, (first ?? -1) * 1000, Double(n) / 16000))
    }
    let old = Microphone(); press("not prepared", old)
    let m = Microphone(); m.keepReady(); press("pressed during set-up", m); wait(3)
    press("prepared", m); wait(1); press("again", m); wait(0.1); press("again at once", m)
    exit(0)
}
// Test mode: frames the focused field of an app for some seconds.  Speechfield --outline <pid> [seconds]
if let i = CommandLine.arguments.firstIndex(of: "--outline"), let pid = pid_t(CommandLine.arguments[i + 1]) {
    NSApplication.shared.setActivationPolicy(.accessory)
    guard case .field(let f) = FieldTarget.current(pid: pid) else { print("no field"); exit(1) }
    let o = FieldOutline(); o.follow(f)
    for _ in 0..<(CommandLine.arguments.count > i + 2 ? Int(CommandLine.arguments[i + 2])! : 3) {
        RunLoop.main.run(until: Date().addingTimeInterval(1)); print(o.panel.isVisible, o.panel.frame, "window", o.panel.windowNumber)
    }
    o.follow(nil); print("after", o.panel.isVisible); exit(0)
}

// Test mode: Speechfield --learn-me recording.wav
if let i = CommandLine.arguments.firstIndex(of: "--learn-me") {
    let a = try await FileTranscriber.audio(URL(fileURLWithPath: CommandLine.arguments[i + 1])), n = a.count / 48000
    Voices.shared.learnMe(VoicePrint.mean(try await VoicePrint.shared.prints(a, (0..<n).map { Double($0) * 3..<Double($0) * 3 + 3 }))); exit(0)
}
// Calibration: Speechfield --voices <folder with one sub-folder of recordings per speaker>
if let i = CommandLine.arguments.firstIndex(of: "--voices") {
    let root = URL(fileURLWithPath: CommandLine.arguments[i + 1]), fm = FileManager.default
    var people: [String: [Float]] = [:]
    for d in try fm.contentsOfDirectory(atPath: root.path).sorted() where !d.hasPrefix(".") {
        let files = (fm.enumerator(at: root.appendingPathComponent(d), includingPropertiesForKeys: nil)!.allObjects as! [URL]).filter { $0.pathExtension == "flac" }.sorted { $0.path < $1.path }
        people[d] = try files.reduce(into: []) { if $0.count < 16000 * 60 { $0 += try FileTranscriber.samples($1) } }
    }
    func spans(_ from: Double, _ to: Double, _ n: Double) -> [Range<Double>] { stride(from: from, to: to - n, by: n).map { $0..<($0 + n) } }
    var profile: [String: [Float]] = [:]
    for (k, a) in people { profile[k] = VoicePrint.mean(try await VoicePrint.shared.prints(a, spans(0, 15, 5))) }
    for n in [1.0, 1.5, 2.0, 3.0, 5.0] {
        var same: [Float] = [], other: [Float] = []; let t = Date(); var count = 0
        for (k, a) in people {
            let e = try await VoicePrint.shared.prints(a, spans(20, min(Double(a.count) / 16000, 50), n)); count += e.count
            for x in e { for (p, v) in profile { if p == k { same.append(VoicePrint.similarity(x, v)) } else { other.append(VoicePrint.similarity(x, v)) } } }
        }
        same.sort(); other.sort()
        func q(_ v: [Float], _ p: Double) -> String { String(format: "%.2f", v[min(v.count - 1, Int(Double(v.count) * p))]) }
        print("\(n)s: same 1%=\(q(same, 0.01)) 5%=\(q(same, 0.05)) 50%=\(q(same, 0.5)) | other 50%=\(q(other, 0.5)) 95%=\(q(other, 0.95)) 99%=\(q(other, 0.99)) max=\(q(other, 1)) | \(Int(Date().timeIntervalSince(t) * 1000 / Double(count))) ms each")
    }
    exit(0)
}

// Test mode: who says each word.  Speechfield --who <16 kHz wav> <words.json, written if missing> <out.json>
if let i = CommandLine.arguments.firstIndex(of: "--who") {
    let a = CommandLine.arguments, wav = URL(fileURLWithPath: a[i + 1]), saved = URL(fileURLWithPath: a[i + 2]), audio = try LongAudio(wav)
    var words: [SpokenWord] = []
    if let d = try? Data(contentsOf: saved), let j = try JSONSerialization.jsonObject(with: d) as? [[Any]] {
        words = j.map { SpokenWord(text: $0[0] as! String, start: ($0[1] as! NSNumber).doubleValue, end: ($0[2] as! NSNumber).doubleValue) }
    } else {
        var at = 0
        while at < audio.count {
            let end = try audio.sectionEnd(from: at), o = Double(at) / 16000
            words += try await FullModel.shared.words(try audio.read(at..<end), clean: true).map { SpokenWord(text: $0.text, start: $0.start + o, end: $0.end + o) }
            at = end
        }
        try JSONSerialization.data(withJSONObject: words.map { [$0.text, $0.start, $0.end] as [Any] }).write(to: saved); FullModel.shared.shutDown()
    }
    let t = Date(), segments = try await VoicePrint.shared.diarize(wav).segments.map { (id: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds)) }
    let who = try await Speakers.assign(words, segments, audio)
    print("\(words.count) words in \(Int(Date().timeIntervalSince(t))) s")
    try JSONSerialization.data(withJSONObject: zip(words, who).map { [$0.text, $0.start, $0.end, $1] as [Any] }).write(to: URL(fileURLWithPath: a[i + 3])); exit(0)
}
// Test mode: what "Only allowed voices" lets through, a line per quarter second.  Speechfield --gate-file <16 kHz wav> <allowed name> <out.txt>
if let i = CommandLine.arguments.firstIndex(of: "--gate-file") {
    let a = CommandLine.arguments, x = try FileTranscriber.samples(URL(fileURLWithPath: a[i + 1])), known = Voices.shared.known
    var gate = VoiceGate(allowed: known.filter { $0.name == a[i + 2] }.flatMap(\.prints), others: a.contains("--alone") ? [] : known.filter { $0.name != a[i + 2] }.flatMap(\.prints)), out: [Float] = []
    for s in stride(from: 0, to: x.count, by: 1600) { out += await gate.feed(Array(x[s..<min(s + 1600, x.count)]), finished: false) }
    out += await gate.feed([], finished: true)
    try stride(from: 0, to: min(x.count, out.count) - 4000, by: 4000).map { s in out[s..<(s + 4000)].contains { $0 != 0 } ? "1" : "0" }.joined(separator: "\n")
        .write(toFile: a[i + 3], atomically: true, encoding: .utf8)
    print("delay", gate.waited / Double(gate.released) / 16000); exit(0)
}

// Test mode: how much of each recording, dictated one after the other while something plays, is kept.  Speechfield --remnants <16 kHz wav>...
if let i = CommandLine.arguments.firstIndex(of: "--remnants") {
    for f in CommandLine.arguments[(i + 1)...] {
        var r = Remnants(microphone: "test"), kept = 0; let x = try FileTranscriber.samples(URL(fileURLWithPath: f))
        for s in stride(from: 0, to: x.count, by: 1600) { kept += r.feed(Array(x[s..<min(s + 1600, x.count)]), playing: true, finished: s + 1600 >= x.count).filter { $0 != 0 }.count }
        print((f as NSString).lastPathComponent, String(format: "%.1f of %.1f s kept", Double(kept) / 16000, Double(x.count) / 16000))
    }
    exit(0)
}
// Test mode: joins this Mac's voices with the shared file and lists them.  Speechfield --sync-voices [--forget|--allow|--leave-out <name>]
if let i = CommandLine.arguments.firstIndex(of: "--sync-voices") {
    let a = CommandLine.arguments, v = Voices.shared
    guard ProcessInfo.processInfo.environment["SPRECHFELD_SHARED_PROFILES"] != nil else { print("set SPRECHFELD_SHARED_PROFILES"); exit(1) }
    v.sync(); RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    if a.count > i + 2, let k = v.known.first(where: { $0.name == a[i + 2] }) {
        if a[i + 1] == "--forget" { v.remove(k.id) } else { v.allow(k.id, a[i + 1] == "--allow") }
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    }
    print(v.problem ?? "ok", v.known.map { "\($0.name)\($0.isMe ? " (me)" : "") \($0.isAllowed ? "allowed" : "left out") \($0.prints.count)x" }); exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
