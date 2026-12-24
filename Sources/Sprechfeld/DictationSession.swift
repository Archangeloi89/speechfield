import AppKit
import FluidAudio

/// One dictation: from the first hotkey press until the text has been delivered.
final class DictationSession: @unchecked Sendable {
    struct State { var target: String?; var tentative = ""; var waiting = 0; var listening = true }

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

    init(target: FieldTarget?) { self.target = target; state.target = target?.appName }

    private func remember(_ f: FieldTarget) {
        field = f; before = f.text ?? ""
        let pid = f.pid
        DispatchQueue.global(qos: .utility).async {
            let seen = ScreenText.read(pid: pid)
            DispatchQueue.main.async { Vocabulary.shared.see(seen); self.log?("read \(seen.count) characters on screen") }
        }
    }

    func run(_ transcriber: LiveTranscriber, clean: Bool, useFull: Bool, me: [Float]? = nil) {
        writer.async { if let t = self.target { self.remember(t) }; self.pump() }
        Task {
            var failure: Error?
            do {
                try await transcriber.run(source: audio, clean: clean, useFull: useFull, me: me) { [weak self] u in
                    self?.writer.async {
                        guard let self else { return }
                        self.outbox += u.commit; self.transcript += u.commit
                        self.state.tentative = u.tentative
                        if !u.commit.isEmpty { self.log?("commit: \(u.commit)") }
                        self.deliver()
                        if !u.commit.isEmpty, !self.discards {
                            let (id, app, text) = (self.id, self.state.target, self.transcript)
                            DispatchQueue.main.async { History.shared.record(id, app: app, text: text) }
                        }
                    }
                }
            } catch { failure = error }
            let full = await transcriber.fullPasses, nano = await transcriber.nanoPasses
            log?("passes: \(full) full, \(nano) nano")
            writer.async { self.transcribed = true; self.state.tentative = ""; self.failure = failure; self.deliver() }
        }
    }
    private var failure: Error?

    func stopListening() { audio.finish(); writer.async { self.state.listening = false; self.publish() } }
    /// Gives up on undelivered text; the caller can still copy the transcript.
    func abandon() { audio.finish(); writer.async { self.cancelled = true } }

    /// Test mode without a text field.
    func discardOutput() { writer.async { self.discards = true } }
    private var discards = false

    private func pump() {
        if finished() { return }
        if target == nil, !discards, case .field(let f) = FieldTarget.current(pid: Date().timeIntervalSince(startTime) < 3 ? startApp : nil) { target = f; state.target = f.appName; remember(f) }
        deliver()
        writer.asyncAfter(deadline: .now() + .milliseconds(150)) { self.pump() }
    }

    private func deliver() {
        if discards { outbox = "" }
        if let target, !outbox.isEmpty, !cancelled {
            var text = outbox
            if !started, target.needsLeadingSpace { text = " " + text }
            if target.insert(text) {
                started = true; outbox = ""
                log?("inserted via \(target.lastMethod)")
            }
        }
        state.waiting = outbox.count
        publish()
    }

    private func finished() -> Bool {
        guard cancelled || (transcribed && (outbox.isEmpty || failure != nil)) else { return false }
        let t = transcript, f = failure, written = !cancelled && f == nil
        DispatchQueue.main.async {
            Vocabulary.shared.see("")
            if written, let field = self.field { Learner.shared.watch(field, transcript: t, before: self.before) }
            self.onEnd?(t, f)
        }
        return true
    }

    private func publish() { let s = state; DispatchQueue.main.async { self.onState?(s) } }
}
