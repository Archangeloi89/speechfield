import AppKit
import FluidAudio

/// One dictation: from the first hotkey press until the text has been delivered.
final class DictationSession: @unchecked Sendable {
    struct State: Equatable { static func == (a: State, b: State) -> Bool { a.target == b.target && a.pid == b.pid && a.waiting == b.waiting && a.listening == b.listening && a.searching == b.searching && a.field === b.field }
        var target: String?; var pid: pid_t?; var tentative = ""; var waiting = 0; var listening = true; var searching = false; var field: FieldTarget? }
    /// What the interface shows; the text itself is not part of it.
    private var shown: State?                 // writer queue
    struct PasswordField: LocalizedError { var errorDescription: String? { "Speechfield does not write into password fields" } }

    let id = UUID()
    let audio = AudioBuffer16k()
    private let writer = DispatchQueue(label: "sprechfeld.writer")
    private var target: FieldTarget?          // writer queue
    private var outbox = ""                   // writer queue
    private var started = false               // writer queue
    private var transcribed = false           // writer queue
    private var cancelled = false             // writer queue
    private var state = State()               // writer queue
    private(set) var transcript = ""          // writer queue
    var onState: ((State) -> Void)?
    var onEnd: ((String, Error?) -> Void)?
    var log: ((String) -> Void)?

    /// The app in front at the start gets three seconds to reveal its field; after that the first field clicked counts.
    private let startApp = NSWorkspace.shared.frontmostApplication?.processIdentifier
    private let startTime = Date()

    /// The field and what it held before, for learning from corrections afterwards.
    private(set) var field: FieldTarget?      // writer queue; stable once the session has ended
    private(set) var before = ""

    init(target: FieldTarget? = nil) { self.target = target; state.target = target?.appName; state.searching = target == nil }

    private func remember(_ f: FieldTarget) {
        field = f; before = f.text ?? ""
        let pid = f.pid
        DispatchQueue.global(qos: .utility).async {
            let seen = ScreenText.read(pid: pid)
            DispatchQueue.main.async { Vocabulary.shared.see(seen); self.log?("read \(seen.count) characters on screen") }
        }
    }

    func run(_ transcriber: LiveTranscriber, clean: Bool, useFull: Bool, allowed: [[Float]] = [], others: [[Float]] = [], language: String? = nil, playing: Bool? = false, microphone: String = "") {
        writer.async {
            if let t = self.target { self.remember(t) } else if !self.discards {
                // The microphone is already on while the field is looked up.
                switch FieldTarget.current(pid: self.startApp) {
                case .field(let f): self.target = f; self.state.target = f.appName; self.remember(f)
                case .password: self.failure = PasswordField(); self.cancelled = true; self.audio.finish()
                case .none: break
                }
            }
            if self.target != nil || self.discards || self.cancelled { self.state.searching = false }
            self.pump()
        }
        Task {
            var failure: Error?
            do {
                try await transcriber.run(source: audio, clean: clean, useFull: useFull, allowed: allowed, others: others, language: language, playing: playing, microphone: microphone) { [weak self] u in
                    self?.writer.async {
                        guard let self else { return }
                        self.outbox += u.commit; self.transcript += u.commit
                        self.state.tentative = u.tentative
                        if !u.commit.isEmpty { self.log?("commit: \(u.commit)") }
                        self.deliver()
                        if u.complete { self.passReturnOn() }
                        if !u.commit.isEmpty, !self.discards {
                            let (id, app, text) = (self.id, self.state.target, self.transcript.trimmingCharacters(in: .newlines))
                            DispatchQueue.main.async { History.shared.record(id, app: app, text: text) }
                        }
                    }
                }
            } catch { failure = error }
            let full = await transcriber.fullPasses, nano = await transcriber.nanoPasses
            let rested = await transcriber.restedSeconds, rescues = await transcriber.rescues; log?("passes: \(full) full, \(nano) nano, rested \(String(format: "%.1f", rested)) s, \(rescues) reread")
            writer.async { self.transcribed = true; self.state.tentative = ""; self.failure = failure; self.deliver() }
        }
    }
    private var failure: Error?

    /// Carries the dictation over to another field, with everything said so far. The old field keeps its text.
    /// False when this is the field already in use.
    func move(to f: FieldTarget) -> Bool {
        writer.sync {
            guard let old = target, !cancelled, !CFEqual(old.element, f.element) else { return false }
            // Web pages sometimes rebuild their field, so the same words in the same app mean the same field.
            if old.pid == f.pid, !written.isEmpty, f.text?.contains(written.trimmingCharacters(in: .whitespacesAndNewlines)) == true { return false }
            target = f; state.target = f.appName
            outbox = transcript; started = false; written = ""; lastSeen = ""; goneFor = 0; returned = nil
            remember(f); log?("moved to \(f.appName)")
            return true
        }
    }

    func stopListening() { audio.finish(); writer.async { self.state.listening = false; self.publish() } }
    /// Gives up on undelivered text; the caller can still copy the transcript.
    func abandon() { audio.finish(); writer.async { self.cancelled = true } }

    /// Test mode without a text field.
    func discardOutput() { writer.async { self.discards = true } }
    private var discards = false

    private func pump() {
        if finished() { return }
        if target == nil, !discards, case .field(let f) = FieldTarget.current(pid: Date().timeIntervalSince(startTime) < 3 ? startApp : nil) { target = f; state.target = f.appName; remember(f) }
        // Some apps need a few seconds to reveal their field. Until then the pill only says that it listens.
        if state.searching, target != nil || Date().timeIntervalSince(startTime) > 5 { state.searching = false }
        let away = isAway()
        if !away { deliver() }
        if away ? goneFor >= 40 : wasSent() { return finishSent() }
        writer.asyncAfter(deadline: .now() + .milliseconds(150)) { self.pump() }
    }

    private var returned: Date?
    private var returnWaiting: Date?
    private var returnFlags: CGEventFlags = []
    /// The user pressed Return. `held`: the key was kept back, so it must be passed on in any case.
    func returnPressed(held: Bool, _ flags: CGEventFlags = []) {
        writer.async { [self] in
            guard let t = target, !cancelled else { return }
            guard held else { if started { returned = Date() }; return }
            guard returnWaiting == nil else { return }
            // Another field of the same app, or everything is written already: nothing to wait for.
            if !t.isFocusedInItsApp || (transcribed && outbox.isEmpty) { t.pressReturn(flags); return }
            returnWaiting = Date(); returnFlags = flags; audio.requestFlush()
            writer.asyncAfter(deadline: .now() + 2.5) { self.passReturnOn() }
        }
    }
    /// The last words and their full stop are in the field; now the key may go through.
    private func passReturnOn() {
        guard let since = returnWaiting, let t = target else { return }
        returnWaiting = nil; t.pressReturn(returnFlags)
        // ⇧ or ⌥ only begin a new line.
        if returnFlags.isDisjoint(with: [.maskShift, .maskAlternate]) { returned = Date() }
        if !transcript.isEmpty { transcript += "\n" }
        log?(String(format: "Return passed on after %.2f s", Date().timeIntervalSince(since)))
    }
    private var written = "", lastSeen = "", ticks = 0, goneFor = 0      // writer queue

    /// While a menu or a dialog is open, many web pages hide everything behind it, so the field is gone for other apps
    /// and later comes back as a new one. The words wait meanwhile. True: no field to write into at the moment.
    private func isAway() -> Bool {
        guard let old = target, !old.stillExists, NSRunningApplication(processIdentifier: old.pid)?.isTerminated == false else { return false }
        if FieldTarget.isInMenu(old.pid) { goneFor = 0; return true }
        if returned != nil { return false }       // Return was pressed: wasSent() decides
        goneFor += 1
        guard case .field(let f) = FieldTarget.current(pid: old.pid) else { return true }       // six seconds, then it was sent
        let mine = Set(Learner.words(written).suffix(40)), now = f.text ?? ""
        guard mine.isEmpty || mine.intersection(Learner.words(now)).count * 4 >= mine.count else {
            // An empty field without our words: the message is on its way.
            if goneFor >= 6 { goneFor = 40 }
            return true
        }
        target = f; field = f; goneFor = 0; log?("the field came back")
        return false
    }

    /// The message was sent or the field emptied, so there is nothing left to dictate into.
    /// True once the dictated words have disappeared from the field, in two looks in a row.
    private func wasSent() -> Bool {
        ticks += 1
        guard started, let target else { return false }
        // Return, and then the cursor left the field: sent, even where the page keeps showing the question.
        if let r = returned {
            if !target.isFocusedInItsApp { return true }
            if Date().timeIntervalSince(r) > 2 { returned = nil }
        }
        guard ticks % 2 == 0 else { return false }
        guard target.stillExists else { goneFor += 1; return goneFor >= 4 }
        guard let now = target.text, now.count < 50_000 else { return false }
        let mine = Set(Learner.words(written).suffix(40)), left = mine.intersection(Learner.words(now))
        if left.count * 4 >= mine.count, !now.isEmpty { lastSeen = now; goneFor = 0; return false }
        // Only after the words were really seen there; some fields never show their text.
        guard !lastSeen.isEmpty else { return false }
        goneFor += 1
        return goneFor >= 2
    }

    /// Words still on their way belong to the sent message. They stay in the history, not in the empty field.
    private func finishSent() {
        cancelled = true; audio.finish(); log?("sent, dictation ended")
        let t = transcript.trimmingCharacters(in: .newlines), seen = lastSeen, b = before
        DispatchQueue.main.async {
            Vocabulary.shared.see("")
            if Learner.shared.enabled, !seen.isEmpty { Learner.shared.learn(transcript: t, before: b, after: seen) }
            self.onEnd?(t, nil)
        }
    }

    private func deliver() {
        if discards { outbox = "" }
        if let target, !outbox.isEmpty, !cancelled {
            var text = outbox
            if !started, target.needsLeadingSpace { text = " " + text }
            if target.insert(text) {
                started = true; written += outbox; outbox = ""
                log?("inserted via \(target.lastMethod)")
            }
        }
        state.waiting = outbox.count
        publish()
    }

    private func finished() -> Bool {
        guard cancelled || (transcribed && (outbox.isEmpty || failure != nil)) else { return false }
        let t = transcript.trimmingCharacters(in: .newlines), f = failure, written = !cancelled && f == nil
        DispatchQueue.main.async {
            Vocabulary.shared.see("")
            if written, let field = self.field { Learner.shared.watch(field, transcript: t, before: self.before) }
            self.onEnd?(t, f)
        }
        return true
    }

    private func publish() { state.pid = cancelled ? nil : target?.pid; state.field = cancelled ? nil : target; let s = state; guard s != shown else { return }; shown = s; DispatchQueue.main.async { self.onState?(s) } }
}
