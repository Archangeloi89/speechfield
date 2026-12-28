import AppKit
import FluidAudio

/// One dictation: from the first hotkey press until the text has been delivered.
final class DictationSession: @unchecked Sendable {
    struct State: Equatable { static func == (a: State, b: State) -> Bool { a.target == b.target && a.pid == b.pid && a.waiting == b.waiting && a.listening == b.listening && a.searching == b.searching && a.lost == b.lost && a.field === b.field }
        var target: String?; var pid: pid_t?; var tentative = ""; var waiting = 0; var listening = true; var searching = false; var field: FieldTarget?
        /// The field disappeared or lost our words. The dictation goes on and keeps everything.
        var lost = false }
    /// What the interface shows; the text itself is not part of it.
    private var shown: State?                 // writer queue
    struct PasswordField: LocalizedError { var errorDescription: String? { "Speechfield does not write into password fields" } }

    let id = UUID()
    let audio = AudioBuffer16k()
    private let writer = DispatchQueue(label: "sprechfeld.writer", qos: .userInitiated)
    private var target: FieldTarget?          // writer queue
    private var outbox = ""                   // writer queue
    private var started = false               // writer queue
    private var transcribed = false           // writer queue
    private var transcribedAt = Date.distantFuture      // writer queue
    private var cancelled = false             // writer queue
    private var state = State()               // writer queue
    private(set) var transcript = ""          // writer queue
    var onState: ((State) -> Void)?
    var onEnd: ((String, Error?) -> Void)?
    var log: ((String) -> Void)?

    /// The app in front at the start gets three seconds to reveal its field; after that the first field clicked counts.
    private let startApp = FieldTarget.front
    private let startTime = Date()

    /// The field and what it held before, for learning from corrections afterwards.
    private(set) var field: FieldTarget?      // writer queue; stable once the session has ended
    private(set) var before = ""
    private var place: String?                // writer queue

    init(target: FieldTarget? = nil) { self.target = target; state.target = target?.appName; state.searching = target == nil }

    private func remember(_ f: FieldTarget) {
        field = f; before = f.text ?? ""; place = f.place
        let pid = f.pid
        DispatchQueue.global(qos: .utility).async {
            let seen = ScreenText.read(pid: pid)
            DispatchQueue.main.async { Vocabulary.shared.see(seen); self.log?("read \(seen.count) characters on screen") }
        }
    }

    func run(_ transcriber: LiveTranscriber, clean: Bool, useFull: Bool, allowed: [[Float]] = [], others: [[Float]] = [], languages: Set<String> = [], playing: Bool? = false, microphone: String = "") {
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
                try await transcriber.run(source: audio, clean: clean, useFull: useFull, allowed: allowed, others: others, languages: languages, playing: playing, microphone: microphone) { [weak self] u in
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
            writer.async { self.transcribed = true; self.transcribedAt = Date(); self.state.tentative = ""; self.failure = failure; self.deliver() }
        }
    }
    private var failure: Error?

    /// Carries the dictation over to another field, with everything said so far. The old field keeps its text.
    /// False when this is the field already in use.
    func move(to f: FieldTarget) -> Bool {
        writer.sync {
            guard let old = target, !cancelled else { return false }
            // Web pages sometimes rebuild their field, so the same words in the same app mean the same field.
            let same = CFEqual(old.element, f.element) || old.pid == f.pid && !written.isEmpty && Self.plain(f.text ?? "").joined(separator: " ").contains(Self.plain(written).joined(separator: " "))
            if same {
                guard state.lost else { return false }
                if started, isOurs(f) { target = f; field = f; back(); return true }
            }
            restart(in: f); log?("moved to \(f.appName)")
            return true
        }
    }
    /// Everything said so far is written again, into this field.
    private func restart(in f: FieldTarget) {
        target = f; state.target = f.appName
        outbox = transcript; started = false; written = ""; lastSeen = ""; returned = nil; back()
        remember(f)
    }

    /// The user clicked somewhere. While our field is missing, a click into the same field of the same page means: go on here.
    func clicked() { writer.async { if self.state.lost { self.clickedAt = Date(); self.nextRead = .distantPast } } }
    private var clickedAt: Date?              // writer queue
    private var wantsBack: Bool { clickedAt.map { Date().timeIntervalSince($0) < 4 } ?? false }
    /// The field is there again, but empty: the app has dropped our words. They are written again.
    private func comeBack() {
        guard wantsBack, awaySince != nil, !cancelled, let old = target, let place, case .field(let f) = FieldTarget.current(pid: old.pid), f.place == place else { return }
        clickedAt = nil; restart(in: f); log?("back in the field after a click, all words written again")
    }

    /// Stop, and do not wait for a missing field. The words stay in the history.
    func stopForGood() { writer.async { self.leaves = true }; stopListening() }
    private var leaves = false                // writer queue
    /// The next dictation begins. What can still be written is written; the rest stays in the history.
    func makeWay() { writer.async { self.replaced = true }; stopForGood() }
    private var replaced = false              // writer queue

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
        ticks += 1
        if awaySince != nil || ticks % 2 == 0 { look() }
        if wasSent() { return finishSent() }
        deliver()
        writer.asyncAfter(deadline: .now() + .milliseconds(150)) { self.pump() }
    }

    private var returned: Date?
    private var returnWaiting: Date?
    private var returnFlags: CGEventFlags = []
    /// The user pressed Return. `held`: the key was kept back, so it must be passed on in any case.
    func returnPressed(held: Bool, _ flags: CGEventFlags = []) {
        writer.async { [self] in
            // The app may just have built its field anew.
            if let t = target, !t.isFocusedInItsApp { look() }
            guard let t = target, !cancelled else { return }
            guard held else { if started { returned = Date() }; return }
            guard returnWaiting == nil else { return }
            // Another field of the same app, or everything is written already: nothing to wait for.
            if !t.isFocusedInItsApp || (transcribed && outbox.isEmpty) { t.pressReturn(flags); return }
            let asked = Date()
            returnWaiting = asked; returnFlags = flags; audio.requestFlush()
            // An incomplete message is worse than a slow one, but the key must never get stuck.
            writer.asyncAfter(deadline: .now() + 5) { if self.returnWaiting == asked { self.passReturnOn() } }
        }
    }
    /// The last words and their full stop are in the field; now the key may go through.
    private func passReturnOn() {
        guard let since = returnWaiting, var t = target else { return }
        // The last words have to be in the field, also as the app sees it, before the message leaves.
        for _ in 0..<25 where !outbox.isEmpty { usleep(40_000); look(); deliver(); t = target ?? t }
        let end = Self.plain(written).suffix(3)
        for _ in 0..<15 {
            guard started, let now = t.text, Self.plain(now).suffix(3) != end, !Self.plain(now).joined(separator: " ").contains(end.joined(separator: " ")) else { break }
            usleep(20_000)
        }
        // Remembered now, because the next look may come after the field has been emptied.
        if started { _ = holdsOurWords(t) }
        returnWaiting = nil; t.pressReturn(returnFlags)
        // ⇧ or ⌥ only begin a new line.
        if returnFlags.isDisjoint(with: [.maskShift, .maskAlternate]) { returned = Date() }
        if !transcript.isEmpty { transcript += "\n" }
        log?(String(format: "Return passed on after %.2f s", Date().timeIntervalSince(since)))
    }
    private var written = "", lastSeen = "", ticks = 0      // writer queue
    /// Since when there is no field to write into. The words wait meanwhile, however long it takes.
    private var awaySince: Date?              // writer queue
    private var seenOnPage = false, nextRead = Date.distantPast, reading = false      // writer queue

    /// Is the field still there, with our words in it? Opening a picture, a menu or another page can take it away,
    /// and it often comes back as a new one. None of that ends the dictation.
    private func look() {
        guard let old = target, !cancelled else { return }
        if holdsOurWords(old) { return back() }
        // Some apps keep the old field as an empty shell, so whether it still exists says little.
        if case .field(let f) = FieldTarget.current(pid: old.pid), !CFEqual(f.element, old.element), started || !old.stillExists, isOurs(f) {
            target = f; field = f; log?("the field came back"); return back()
        }
        if awaySince == nil { awaySince = Date(); nextRead = Date().addingTimeInterval(0.4); log?("the field is gone, still listening (there: \(old.stillExists), \(Learner.words(old.text ?? "").count) of \(Learner.words(written).count) words)") }
        let gone = Date().timeIntervalSince(awaySince!)
        if gone > 1.2, !state.lost { state.lost = true }
        // A message sent with the mouse shows up on the page within a few seconds.
        guard started, !reading, !lastSeen.isEmpty, gone < 30 || wantsBack, Date() > nextRead, !FieldTarget.isInMenu(old.pid) else { return }
        reading = true
        let text = lastSeen, since = awaySince
        DispatchQueue.global(qos: .userInitiated).async {
            let found = Self.isMessage(text, on: ScreenText.read(pid: old.pid, seconds: 1.5, fields: false))
            self.writer.async {
                self.reading = false; self.nextRead = Date().addingTimeInterval(gone < 5 ? 0.7 : 3)
                guard self.awaySince == since, since != nil else { return }
                if found { self.seenOnPage = true } else { self.comeBack() }
            }
        }
    }
    private func back() { awaySince = nil; clickedAt = nil; seenOnPage = false; state.lost = false }

    /// Words as they compare: many fields turn ' into ’ or begin a sentence with a capital by themselves.
    static func plain(_ s: String) -> [String] {
        Learner.words(s).map { $0.lowercased().filter { $0.isLetter || $0.isNumber } }.filter { !$0.isEmpty }
    }
    private func holdsOurWords(_ f: FieldTarget) -> Bool {
        guard f.stillExists else { return false }
        // Some fields never show their text; there it only counts that they exist.
        guard started, let now = f.text, now.count < 50_000 else { return true }
        let mine = Set(Self.plain(written).suffix(40)), left = mine.intersection(Self.plain(now))
        if left.count * 4 >= mine.count, !now.isEmpty { lastSeen = now; return true }
        // One or two words may have been corrected by the app right away.
        if mine.count < 4, case let (x, y) = (Self.plain(written).joined(), Self.plain(now).joined().suffix(Self.plain(written).joined().count)), !y.isEmpty,
           Vocabulary.distance(x, String(y)) * 3 <= x.count { lastSeen = now; return true }
        return lastSeen.isEmpty
    }
    /// A new field is ours when it holds our words, or, before the first word, what the old one held.
    private func isOurs(_ f: FieldTarget) -> Bool {
        let now = f.text ?? "", mine = Set(Self.plain(written).suffix(40))
        // Nothing written yet: an empty field may hold a line break or nothing at all, whichever the app likes.
        guard started, !mine.isEmpty else {
            func isBlank(_ s: String) -> Bool { s.allSatisfy(\.isWhitespace) }
            return now == before || isBlank(now) && isBlank(before) && (place == nil || f.place == place)
        }
        return mine.intersection(Self.plain(now)).count * 4 >= mine.count
    }

    /// Eight words in a row from the end of the message, or all of a short one as a line of its own.
    static func isMessage(_ text: String, on page: String) -> Bool {
        let mine = plain(text)
        guard !mine.isEmpty else { return false }
        guard mine.count >= 8 else { return page.split(separator: "\n").contains { plain(String($0)) == mine } }
        let all = " " + plain(page).joined(separator: " ") + " ", end = Array(mine.suffix(40))
        return (0...(end.count - 8)).contains { all.contains(" " + end[$0..<($0 + 8)].joined(separator: " ") + " ") }
    }

    /// Only real signs count: Return was pressed, or the words left the field and now stand on the page.
    /// A field that is merely gone proves nothing.
    private func wasSent() -> Bool {
        guard started, let target else { return false }
        if let r = returned {
            // Return, and then the cursor left the field: sent, even where the page keeps showing the question.
            if Date().timeIntervalSince(r) < 2, !target.isFocusedInItsApp { return true }
            if awaySince != nil { return true }
            if Date().timeIntervalSince(r) > 6 { returned = nil }
        }
        return seenOnPage
    }

    /// How a dictation ended that nobody stopped. Main thread.
    enum Ending { case returnKey, page, kept }
    private(set) var ending: Ending?

    /// Words still on their way belong to the sent message. They stay in the history, not in the empty field.
    private func finishSent() {
        cancelled = true; audio.finish(); log?("sent, dictation ended")
        let byKey = returned != nil
        let t = transcript.trimmingCharacters(in: .newlines), seen = lastSeen, b = before
        DispatchQueue.main.async {
            Vocabulary.shared.see("")
            if Learner.shared.enabled, !seen.isEmpty { Learner.shared.learn(transcript: t, before: b, after: seen) }
            self.ending = byKey ? .returnKey : .page
            self.onEnd?(t, nil)
        }
    }

    private func deliver() {
        if discards { outbox = "" }
        if let target, !outbox.isEmpty, !cancelled, awaySince == nil, !started || holdsOurWords(target) {
            var text = outbox
            if !started, target.needsLeadingSpace { text = " " + text }
            if target.insert(text) {
                started = true; written += outbox; outbox = ""
                // Words after a new line: that Return did not send anything.
                if let r = returned, Date().timeIntervalSince(r) > 2 { returned = nil }
                log?("inserted via \(target.lastMethod)")
            }
        }
        state.waiting = outbox.count
        publish()
    }

    private func finished() -> Bool {
        // Without its field a stopped dictation ends by itself after a while, so nobody has to close it.
        let waited = (state.lost || target == nil) && min(Date().timeIntervalSince(transcribedAt), Date().timeIntervalSince(awaySince ?? .distantPast)) > 10
        let kept = transcribed && (outbox.isEmpty ? state.lost : leaves || waited)
        guard cancelled || kept || (transcribed && (outbox.isEmpty || failure != nil)) else { return false }
        let t = transcript.trimmingCharacters(in: .newlines), f = failure, written = !cancelled && !kept && f == nil
        if kept { cancelled = true }
        if kept { log?("ended without its field, \(outbox.count) characters only in the history") }
        let last = !replaced
        DispatchQueue.main.async {
            if kept { self.ending = .kept }
            // The next dictation has already read the screen and is being listened to.
            if last { Vocabulary.shared.see("") }
            if last, written, let field = self.field { Learner.shared.watch(field, transcript: t, before: self.before) }
            self.onEnd?(t, f)
        }
        return true
    }

    private func publish() { state.pid = cancelled ? nil : target?.pid; state.field = cancelled ? nil : target; let s = state; guard s != shown else { return }; shown = s; DispatchQueue.main.async { self.onState?(s) } }
}
