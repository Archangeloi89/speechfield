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

    static let traces = ProcessInfo.processInfo.environment["SPRECHFELD_TRACE"] != nil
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
            DispatchQueue.main.async { if self.isGone { return }; Vocabulary.shared.see(seen); self.log?("read \(seen.count) characters on screen") }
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
        task = Task {
            var failure: Error?
            do {
                try await transcriber.run(source: audio, clean: clean, useFull: useFull, allowed: allowed, others: others, languages: languages, playing: playing, microphone: microphone) { [weak self] u in
                    self?.writer.async {
                        guard let self, self.may(u) else { return }
                        self.outbox += u.commit; self.transcript += u.commit
                        if Self.traces { self.log?("upd " + String(data: try! JSONSerialization.data(withJSONObject: [u.commit, u.tentative, u.guess]), encoding: .utf8)!) }
                        self.state.tentative = u.tentative
                        // A single word at the very beginning is often only a breath, so it has to be heard twice.
                        let alone = self.transcript.isEmpty && !u.guess.isEmpty && !u.guess.contains(" ") && self.onScreen.isEmpty && u.guess != self.heardOnce
                        self.heardOnce = u.guess; self.guess = alone ? "" : u.guess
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
            writer.async { self.transcribed = true; self.transcribedAt = Date(); self.state.tentative = ""; self.guess = ""; self.failure = failure; self.deliver() }
        }
    }
    private var failure: Error?

    /// Carries the dictation over to another field, with everything said so far. Once it has arrived there, it leaves the old field.
    /// False when this is the field already in use.
    func move(to f: FieldTarget) -> Bool {
        writer.sync {
            guard let old = target, !cancelled else { return false }
            // Web pages sometimes rebuild their field, so the same words in the same app mean the same field.
            let same = CFEqual(old.element, f.element) || old.pid == f.pid && !written.isEmpty && Self.plain(f.text ?? "").joined(separator: " ").contains(Self.plain(written).joined(separator: " "))
            if same {
                guard state.lost else { return false }
                // Pressed once more, the shortcut has to end it in any case.
                if started, !pressedBack, isOurs(f) { pressedBack = true; target = f; field = f; back(); return true }
            }
            // Back again before anything was taken out there.
            left.removeAll { CFEqual($0.field.element, f.element) }
            if started, awaySince == nil, Self.hasWords(written + onScreen) { left.append((old, written + onScreen, ledBySpace)) }
            restart(in: f); log?("moved to \(f.appName)")
            return true
        }
    }
    /// Fields the dictation has moved away from, and what it wrote there.
    private var left: [(field: FieldTarget, words: String, space: Bool)] = []      // writer queue
    private var ledBySpace = false            // writer queue
    /// All words stand in the new field, as far as it lets us look.
    private var hasArrived: Bool {
        guard started, outbox.isEmpty, awaySince == nil, let now = target?.text else { return false }
        let mine = Set(Self.plain(written)), there = mine.intersection(Self.plain(now))
        return !mine.isEmpty && there.count * 10 >= mine.count * 9
    }
    private func clearLeft() {
        for l in left { let why = l.field.takeOut(l.words, space: l.space); log?("left \(l.field.appName): " + (why.map { "the words stay, " + $0 } ?? "the words are out")) }
        left = []
    }
    private func opening(_ s: String, _ f: FieldTarget) -> String {
        guard atStart else { return s }
        ledBySpace = f.needsLeadingSpace; return ledBySpace ? " " + s : s
    }
    /// Everything said so far is written again, into this field. Except what the user has replaced.
    private func restart(in f: FieldTarget) {
        target = f; state.target = f.appName
        outbox = String(transcript.dropFirst(replacedUpTo)); started = false; atStart = true; written = ""; onScreen = ""; skip = 0; lastSeen = ""; returned = nil; markLeft = false; back()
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

    // The shortcut was held to call another app. Whatever belongs to this dictation disappears, unless words were already written.
    private let fate = NSLock()
    private var gone = false, begun = false, task: Task<Void, Never>?
    private var isGone: Bool { fate.withLock { gone } }
    private func may(_ u: LiveTranscriber.Update) -> Bool { fate.withLock { if !gone, !u.commit.isEmpty { begun = true }; return !gone } }
    /// Main thread. Never waits for the field, which can take a while in some apps.
    @MainActor func vanish() -> Bool {
        guard fate.withLock({ if !begun { gone = true }; return gone }) else { return false }
        task?.cancel(); Vocabulary.shared.see("")
        writer.async { self.cancelled = true; self.replaced = true }
        return true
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
        watchForSent()
        deliver()
        if !left.isEmpty, !cancelled, hasArrived { clearLeft() }
        writer.asyncAfter(deadline: .now() + .milliseconds(150)) { self.pump() }
    }

    private var returned: Date?
    private var returnWaiting: Date?
    private var returnFlags: CGEventFlags = []
    /// The user pressed Return. `held`: the key was kept back, so it must be passed on in any case.
    func returnPressed(held: Bool, _ flags: CGEventFlags = []) {
        fate.withLock { begun = true }
        writer.async { [self] in
            // The app may just have built its field anew.
            if let t = target, !t.isFocusedInItsApp { look() }
            guard let t = target, !cancelled else { return }
            guard held else { if started { returned = Date() }; return }
            guard returnWaiting == nil else { return }
            // Browsers and Electron apps say for a moment that nothing has the focus, though the cursor is in the field.
            for _ in 0..<10 where FieldTarget.focused(in: t.pid) == nil { usleep(30_000) }
            // Another field of the same app, or everything is written already: nothing to wait for.
            let elsewhere = !t.isFocusedInItsApp && FieldTarget.focused(in: t.pid) != nil
            if elsewhere { log?("Return belongs to something else in this app") }
            if elsewhere || (transcribed && outbox.isEmpty) { t.pressReturn(flags); return }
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
        for _ in 0..<25 where !isWritten { usleep(40_000); look(); deliver(); t = target ?? t }
        let end = Self.plain(written).suffix(3)
        for _ in 0..<15 {
            guard started, let now = t.text, Self.plain(now).suffix(3) != end, !Self.plain(now).joined(separator: " ").contains(end.joined(separator: " ")) else { break }
            usleep(20_000)
        }
        // Remembered now, because the next look may come after the field has been emptied.
        if started { _ = holdsOurWords(t) }
        let moved = !left.isEmpty && hasArrived
        returnWaiting = nil; t.pressReturn(returnFlags)
        if moved { clearLeft() }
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
        let stays = staysEmpty(old)
        if stays, returned == nil, returnWaiting == nil, Date().timeIntervalSince(ReturnKey.typed) < 3 { return startOver("the user has taken the words out") }
        if awaySince == nil { awaySince = Date(); misses = 0; nextRead = Date().addingTimeInterval(0.4); log?("the field is gone, still listening (last key \(Self.ago(.keyDown)), last click \(Self.ago(.leftMouseDown)), there: \(old.stillExists), \(Learner.words(old.text ?? "").count) of \(Learner.words(written).count) words)") }
        let gone = Date().timeIntervalSince(awaySince!)
        // The cursor is still in the empty field: either the message was sent, or the user starts over. That shows in a moment.
        if gone > (stays ? 6 : 1.2), !state.lost { state.lost = true }
        // A message sent with the mouse shows up on the page within a few seconds.
        guard started, !reading, !lastSeen.isEmpty, gone < 30 || wantsBack, Date() > nextRead, !FieldTarget.isInMenu(old.pid) else { return }
        let since = awaySince
        findOnPage(lastSeen, pid: old.pid, again: gone < 5 ? 0.7 : 3) { [self] found in
            guard awaySince == since, since != nil else { return }
            if found { seenOnPage = true; return }
            misses += 1
            guard misses > 1, returned == nil, returnWaiting == nil, staysEmpty(old) else { return comeBack() }
            // A slow page may still show the message. Until the next word it counts.
            mayBeSent = (lastSeen, Date()); startOver("the field was emptied")
        }
    }
    private func findOnPage(_ text: String, pid: pid_t, again: Double, _ then: @escaping (Bool) -> Void) {
        reading = true
        DispatchQueue.global(qos: .userInitiated).async {
            // First from the bottom, where a new message appears, then from the top as some apps order their page differently.
            let found = [true, false].contains { Self.isMessage(text, on: ScreenText.read(pid: pid, seconds: 1.5, fields: false, fromEnd: $0)) }
            self.writer.async { self.reading = false; self.nextRead = Date().addingTimeInterval(again); then(found) }
        }
    }
    private var misses = 0, mayBeSent: (text: String, since: Date)?      // writer queue
    private func watchForSent() {
        guard let m = mayBeSent else { return }
        guard !started, !cancelled, let target, Date().timeIntervalSince(m.since) < 30 else { return mayBeSent = nil }
        guard !reading, Date() > nextRead else { return }
        findOnPage(m.text, pid: target.pid, again: 3) { [self] in if $0, mayBeSent != nil, !started { lastSeen = m.text; seenOnPage = true } }
    }

    /// Our words are gone, but the cursor still is in this very field, and nothing else came in their place, or the user is typing there.
    private func staysEmpty(_ f: FieldTarget) -> Bool {
        guard started, FieldTarget.front == f.pid, f.stillExists, f.isFocusedInItsApp, let now = f.text else { return false }
        guard now.allSatisfy(\.isWhitespace) || now == before || Date().timeIntervalSince(ReturnKey.typed) < 3 else { return false }
        return f.placeNow == place
    }
    /// The user has deleted or replaced what was written. It stays that way, and the dictation goes on with the next words.
    private func startOver(_ why: String) {
        if !onScreen.isEmpty { leave(why) }
        forgetWritten(); started = false; back(); log?("starting over: \(why)")
    }
    private func forgetWritten() { replacedUpTo = max(0, transcript.count - outbox.count); written = ""; lastSeen = ""; atStart = true }
    /// How much of the transcript the user has replaced. It stays in the history, but is never written again.
    private var replacedUpTo = 0              // writer queue
    private var kept: String { String(transcript.dropFirst(replacedUpTo)) }
    /// The next words begin a text, so they bring neither a space nor a mark along.
    private var atStart = true                // writer queue
    private static func hasWords(_ s: String) -> Bool { !plain(s).isEmpty }

    /// Looks where the user has clicked, before anything is written. False: nothing may be written now.
    private func settle(_ target: FieldTarget) -> Bool {
        guard !outbox.isEmpty || guess != onScreen else { return true }
        if let rest = target.besidesMarked {
            // The words that are being corrected stay as they are. Only new words replace what is marked, never a late full stop.
            if !onScreen.isEmpty { leave("the user has marked text") }
            skipWords(target)
            if !Self.hasWords(outbox) { outbox = "" }
            guard skip == 0, Self.hasWords(outbox + guess) else { return false }
            let mine = Set(Self.plain(written).suffix(40))
            if !mine.isEmpty, mine.intersection(Self.plain(rest)).count * 4 < mine.count { forgetWritten(); log?("the marked words are replaced") }
            atStart = true; markLeft = false
        } else if started {
            // Whoever clicks into the field during the first sentence only wants to be in it.
            let first = !written.contains { ".!?…。！？".contains($0) }
            if first && target.goBehind(written + onScreen, alone: true) || Self.hasWords(onScreen) && target.goBehind(onScreen, alone: false) { log?("the cursor is behind the words again") }
        }
        return true
    }
    private static func withoutStart(_ s: String) -> String { String(s.drop { $0.isWhitespace || WordCommitter.isMark($0) }) }
    /// Which came just before tells whether the message was sent with a key or with a click.
    private static func ago(_ t: CGEventType) -> String { String(format: "%.1f s", CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: t)) }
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
        // Nothing of ours is there yet, so nothing of it can be missing.
        if written.isEmpty { if !now.isEmpty { lastSeen = now }; return true }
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
        if seenOnPage { return true }
        guard started, let target else { return false }
        if let r = returned {
            // Return, and then the cursor left the field: sent, even where the page keeps showing the question.
            if Date().timeIntervalSince(r) < 2, !target.isFocusedInItsApp { return true }
            if awaySince != nil { return true }
            if Date().timeIntervalSince(r) > 6 { returned = nil }
        }
        return false
    }

    /// How a dictation ended that nobody stopped. Main thread.
    enum Ending { case returnKey, page, kept }
    private(set) var ending: Ending?

    /// Words still on their way belong to the sent message. They stay in the history, not in the empty field.
    private func finishSent() {
        cancelled = true; audio.finish(); log?("sent, dictation ended")
        let byKey = returned != nil
        let t = (transcript + onScreen).trimmingCharacters(in: .newlines), k = kept + onScreen, seen = lastSeen, b = before
        DispatchQueue.main.async {
            Vocabulary.shared.see("")
            if Learner.shared.enabled, !seen.isEmpty { Learner.shared.learn(transcript: k, before: b, after: seen) }
            self.ending = byKey ? .returnKey : .page
            self.onEnd?(t, nil)
        }
    }

    /// Live text: words appear at once and are corrected while the sentence goes on.
    static let live = UserDefaults.standard.object(forKey: "liveText") as? Bool ?? true
    private var heardOnce = ""                // writer queue
    /// Tests: a word that was heard and then taken back.
    func testGuess(_ s: String) { writer.async { self.guess = s; self.deliver() } }
    private var guess = ""                    // writer queue; what the models think comes next
    var onGuess: ((String) -> Void)?
    private var onScreen = "" { didSet { if onScreen != oldValue { let s = onScreen; DispatchQueue.main.async { self.onGuess?(s) } } } }                   // writer queue; unfinished words that stand in the field, right after `written`
    private var pressedBack = false           // writer queue
    private var skip = 0                      // writer queue; words that were left in the field as they were and must not be written again
    private var markLeft = false              // writer queue; an end mark stands there already, so it must not come twice
    private var takesGuesses = live           // writer queue
    private var triedBack = (0, Date.distantPast)
    /// The log never holds what was said, only how much.
    private static func quiet(_ s: String) -> String { FieldTarget.testFront != nil ? s : "\(s.count) characters" }
    private var isWritten: Bool { outbox.isEmpty && onScreen.isEmpty }

    /// The unfinished words stay as they are: the user has gone on typing there, or the field does not let us look.
    private func leave(_ why: String) {
        if onScreen.allSatisfy(WordCommitter.isMark) { markLeft = true } else { skip += Learner.words(onScreen).count }
        written += onScreen; onScreen = ""; atStart = false; log?("left as it is: \(why)")
    }
    private func hasOwnMark(_ target: FieldTarget, before text: String) -> Bool {
        guard started, let c = text.first, WordCommitter.isMark(c), let last = written.last, !WordCommitter.isMark(last),
              let mark = target.beforeCursor?.last(where: { !$0.isWhitespace }) else { return false }
        return WordCommitter.isMark(mark)
    }
    /// Someone has typed a full stop, a question mark or a comma there already. Then ours is not needed.
    private func dropDoubleMark(_ target: FieldTarget) {
        guard hasOwnMark(target, before: outbox) else { return }
        outbox = String(outbox.drop(while: WordCommitter.isMark))
        if target.beforeCursor?.last?.isWhitespace == true { outbox = String(outbox.drop(while: \.isWhitespace)) }
        log?("the user has set the mark")
    }
    /// Takes out of the finished text what already stands in the field.
    private func skipWords(_ target: FieldTarget) {
        if markLeft, !outbox.isEmpty { outbox = String(outbox.drop(while: WordCommitter.isMark)); markLeft = false }
        guard skip > 0 else { return }
        var rest = outbox[...]
        while skip > 0 {
            let word = rest.drop(while: \.isWhitespace)
            guard !word.isEmpty else { break }
            let end = word.prefix(while: { !$0.isWhitespace }), core = end.reversed().drop(while: WordCommitter.isMark).count
            rest = word.dropFirst(end.count); skip -= 1
            // The last word was shown without its mark, which still belongs right after it.
            if skip == 0, core > 0, core < end.count, target.ends(with: String(end.prefix(core)), within: 0) { rest = word.dropFirst(core) }
        }
        outbox = String(rest)
    }
    /// Our end mark is only a guess. When the user types one right behind it, theirs replaces it.
    private func giveWay(_ target: FieldTarget) {
        guard onScreen.count == 1, WordCommitter.isMark(onScreen.first!), FieldTarget.testFront != nil || CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) < 3,
              let now = target.beforeCursor, let at = now.lastIndex(where: { !$0.isWhitespace }), at > now.startIndex, WordCommitter.isMark(now[at]), now[now.index(before: at)] == onScreen.first else { return }
        let theirs = String(now[at...])
        if case .done = target.correct(onScreen + theirs, to: theirs) { onScreen = ""; log?("the user has set another mark") }
    }
    /// True when there is nothing left to do for the usual way of writing.
    private func deliverLive(_ target: FieldTarget) -> Bool {
        giveWay(target); skipWords(target)
        if atStart { outbox = Self.withoutStart(outbox) }
        let guess = atStart && outbox.isEmpty ? Self.withoutStart(self.guess) : self.guess
        let mayGuess = takesGuesses && skip == 0 && !transcribed && returnWaiting == nil && Date().timeIntervalSince(startTime) > 0.6 && target.takesGuesses
        if onScreen.isEmpty {
            guard mayGuess, !guess.isEmpty else { return outbox.isEmpty }
            dropDoubleMark(target)
            // The guess would bring a second mark. It waits until its first word is certain.
            if outbox.isEmpty, hasOwnMark(target, before: guess) { return true }
            guard target.insert(opening(outbox + guess, target)) else { return true }
            started = true; atStart = atStart && outbox.isEmpty; written += outbox; outbox = ""; onScreen = guess
            log?("shown: \(Self.quiet(onScreen))")
            // Where the words cannot be read back, they cannot be corrected safely either.
            if !target.ends(with: onScreen, within: 0.6) { takesGuesses = false; leave("cannot be read back") }
            return true
        }
        let next = outbox + (mayGuess ? guess : outbox.isEmpty && !transcribed ? onScreen : "")
        guard next != onScreen || !outbox.isEmpty else { return true }
        // A guess alone never interrupts the user.
        if outbox.isEmpty, !transcribed, !mayGuess { return true }
        if triedBack.0 > 3 || Date().timeIntervalSince(triedBack.1) < 1.5, FieldTarget.front != target.pid { return true }
        switch target.correct(onScreen, to: next) {
        case .done:
            log?("corrected: \(Self.quiet(onScreen)) → \(Self.quiet(next))"); triedBack = (0, .distantPast)
            if !outbox.isEmpty { atStart = false }
            written += outbox; onScreen = String(next.dropFirst(outbox.count)); outbox = ""
            // It was nothing after all, so the field is as empty as before.
            if written.isEmpty, onScreen.isEmpty { started = false; atStart = true; lastSeen = "" }
        case .later: triedBack = (triedBack.0 + 1, Date())
        case .no: leave("the text or the cursor has changed"); skipWords(target); return outbox.isEmpty
        }
        return true
    }

    private func deliver() {
        if discards { outbox = ""; guess = "" }
        if let target, !cancelled, awaySince == nil, returnWaiting == nil, FieldTarget.front == target.pid, !FieldTarget.mouseIsStill { return }
        if let target, !cancelled, awaySince == nil, !started || holdsOurWords(target), !settle(target) { state.waiting = outbox.count; return publish() }
        if Self.live, let target, !cancelled, awaySince == nil, !started || holdsOurWords(target), deliverLive(target) { state.waiting = outbox.count; publish(); return }
        if let target, !outbox.isEmpty, !cancelled, awaySince == nil, !started || holdsOurWords(target) {
            if Self.live { dropDoubleMark(target); if outbox.isEmpty { state.waiting = 0; return publish() } }
            if atStart { outbox = Self.withoutStart(outbox); if outbox.isEmpty { state.waiting = 0; return publish() } }
            if target.insert(opening(outbox, target)) {
                started = true; atStart = false; written += outbox; outbox = ""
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
        let kept = transcribed && (isWritten ? state.lost : leaves || waited)
        guard cancelled || kept || (transcribed && (isWritten || failure != nil)) else { return false }
        let t = transcript.trimmingCharacters(in: .newlines), k = self.kept.trimmingCharacters(in: .whitespacesAndNewlines), f = failure, written = !cancelled && !kept && f == nil
        if !left.isEmpty, written {
            for _ in 0..<20 where !hasArrived && target?.text != nil { usleep(50_000) }
            if hasArrived { clearLeft() }
        }
        if kept { cancelled = true }
        if kept { log?("ended without its field, \(outbox.count) characters only in the history") }
        let last = !replaced
        DispatchQueue.main.async {
            if kept { self.ending = .kept }
            // The next dictation has already read the screen and is being listened to.
            if last { Vocabulary.shared.see("") }
            if last, written, let field = self.field { Learner.shared.watch(field, transcript: k, before: self.before) }
            self.onEnd?(t, f)
        }
        return true
    }

    private func publish() { state.pid = cancelled ? nil : target?.pid; state.field = cancelled ? nil : target; let s = state; guard s != shown else { return }; shown = s; DispatchQueue.main.async { self.onState?(s) } }
}
