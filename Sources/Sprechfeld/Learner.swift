import AppKit
import ApplicationServices

/// Grows the vocabulary by itself: after a dictation it follows the field for a moment and
/// learns from what the user corrects there. The dictated text itself is never stored here.
@MainActor final class Learner: ObservableObject {
    static let shared = Learner()
    @Published var enabled = UserDefaults.standard.object(forKey: "learns") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "learns"); if !enabled { stop() } }
    }
    var log: ((String) -> Void)?
    var onDone: (() -> Void)?

    struct Fix: Equatable { var heard: String, word: String; var key: String { heard + "\t" + word } }

    // MARK: What was seen before it is certain (this Mac only)

    private struct Evidence: Codable { var fixes: [String: Int] = [:]; var typed: [String: Int] = [:] }
    private var evidence = Evidence()
    /// Corrections of ordinary words, seen once. The vocabulary window shows them.
    @Published private(set) var waiting: [Fix] = []
    /// What was dictated since the app started, to tell a correction from the user's own typing. In memory only.
    private var recent: [String] = []
    private static var file: URL {
        if let p = ProcessInfo.processInfo.environment["SPRECHFELD_LEARNING"] { return URL(fileURLWithPath: p) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Speechfield/Learning.json")
    }
    private init() {
        if let d = try? Data(contentsOf: Self.file), let e = try? JSONDecoder().decode(Evidence.self, from: d) { evidence = e }
        shareUncertain()
    }
    private func save() {
        // Old one-off sightings make room for new ones.
        if evidence.typed.count > 500 { evidence.typed = evidence.typed.filter { $0.value > 1 } }
        if evidence.fixes.count > 500 { evidence.fixes = evidence.fixes.filter { $0.value > 1 } }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(evidence), (try? d.write(to: Self.file, options: .atomic)) != nil {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Self.file.path)
        }
        shareUncertain()
    }
    /// Seen once: only used while the right word is visible on screen.
    private func shareUncertain() {
        waiting = evidence.fixes.keys.sorted().compactMap { k in
            let p = k.components(separatedBy: "\t"); return p.count == 2 ? Fix(heard: p[0], word: p[1]) : nil
        }
        Vocabulary.shared.uncertain = waiting
    }
    /// The user decides about a waiting correction in the window.
    func settle(_ f: Fix, learn: Bool) {
        evidence.fixes[f.key] = nil; save()
        if learn { Vocabulary.shared.learn(Term(word: f.word, heardAs: [f.heard], learned: true)) }
    }

    // MARK: Watching

    private var watching: Task<Void, Never>?
    private var current: (transcript: String, before: String, settled: String)?
    /// Terminals mix the user's words with program output, so nothing can be learned there.
    private static let terminals = ["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm"]

    func watch(_ field: FieldTarget, transcript: String, before: String, seconds: Double = 300) {
        stop()
        guard enabled, !transcript.isEmpty, !Self.terminals.contains(NSRunningApplication(processIdentifier: field.pid)?.bundleIdentifier ?? "") else { onDone?(); return }
        current = (transcript, before, "")
        let said = Set(Self.words(transcript).map { $0.lowercased() })
        watching = Task { [weak self] in
            var last = "", end = Date().addingTimeInterval(seconds), field = field, gone = 0
            while Date() < end, !Task.isCancelled {
                // Reading another app's field can take a moment, so not on the main thread.
                let f = field
                let (text, again) = await Task.detached { () -> (String?, FieldTarget?) in
                    if let t = f.text { return (t, nil) }
                    // A menu can take the field away; it comes back as a new one.
                    if case .field(let n) = FieldTarget.current(pid: f.pid) { return (n.text, n) }
                    return (nil, nil)
                }.value
                guard let self, !Task.isCancelled else { return }
                if let again { field = again }
                guard let text else {
                    gone += 1
                    guard gone < 20 else { break }
                    try? await Task.sleep(for: .milliseconds(300)); continue
                }
                gone = 0
                guard text.count < 50_000 else { break }
                let found = Set(Self.words(text).map { $0.lowercased() })
                // Sent, cleared or another document: what was there before counts.
                guard Double(said.intersection(found).count) >= Double(said.count) * 0.5 else { break }
                // Only text that stood still for a moment, never half a word.
                if text == last { self.current?.settled = text } else if !last.isEmpty { end = max(end, Date().addingTimeInterval(20)) }
                last = text
                try? await Task.sleep(for: .milliseconds(300))
            }
            if !Task.isCancelled { self?.stop() }
        }
    }

    /// Ends the watch and learns from what is known so far.
    func stop() {
        watching?.cancel(); watching = nil
        guard let c = current else { return }
        current = nil
        if enabled, !c.settled.isEmpty { learn(transcript: c.transcript, before: c.before, after: c.settled) }
        onDone?()
    }

    // MARK: Learning

    func learn(transcript: String, before: String, after: String) {
        let v = Vocabulary.shared
        let known = { (w: String) in v.terms.contains { $0.word == w } }
        recent = (recent + [transcript]).suffix(20)
        var found = Self.fixes(from: transcript, to: after)
        // An earlier dictation in the same field, corrected only now.
        let said = " " + Self.words(recent.joined(separator: " ")).joined(separator: " ").lowercased() + " "
        for f in Self.fixes(from: before, to: after) where !found.contains(f) && said.contains(" " + f.heard.lowercased() + " ") { found.append(f) }
        for f in found {
            // The user took one of our replacements back.
            if let t = v.terms.first(where: { $0.word == f.heard && $0.heardAs.contains { $0.caseInsensitiveCompare(f.word) == .orderedSame } }) {
                v.unlearn(f.word, of: t.word); log?("unlearned: \(f.word) → \(t.word)"); continue
            }
            guard !v.isRejected(f.word) else { continue }
            // Our own word, now with a capital: the new spelling counts.
            if f.word.first?.isUppercase == true, let t = v.terms.first(where: { $0.learned && $0.word == f.heard && $0.word != f.word && $0.word.lowercased() == f.word.lowercased() }) {
                v.save(Term(word: f.word, heardAs: t.heardAs, learned: true), replacing: t.word); log?("respelled: \(f.word)"); continue
            }
            // "speech field" made into "speechfield": certain at once, unless that is an ordinary word like "everyday".
            let joined = v.isNewCompound(f.word, of: f.heard)
            // "a lot" typed as "alot" is a slip.
            if !joined, f.word == f.word.lowercased(), f.heard.contains(" "), f.heard.replacingOccurrences(of: " ", with: "").lowercased() == f.word { continue }
            let newWord = joined || v.isUnusual(f.word), heardOrdinary = v.isOrdinary(f.heard)
            let severalWords = f.word.contains(" ") || f.heard.contains(" ")
            let caseOnly = f.heard.lowercased() == f.word.lowercased()
            // One ordinary word for another is an edit, not a hearing mistake to remember.
            guard newWord || (f.word.first?.isUppercase == true && !caseOnly && (severalWords || (v.isNameLike(f.word) && !Self.sameStem(f)))) else { continue }
            let key = f.key, count = (evidence.fixes[key] ?? 0) + 1
            let sure = !known(f.heard) && !caseOnly && !Vocabulary.isCapitals(f.heard) && (count >= 2 || joined || !heardOrdinary)
            if sure || newWord {
                v.learn(Term(word: f.word, heardAs: sure ? [f.heard] : [], learned: true))
                log?("learned: \(f.word)" + (sure ? " = \(f.heard)" : ""))
            }
            if sure { evidence.fixes[key] = nil } else if !caseOnly, !known(f.heard) { evidence.fixes[key] = count; log?("noted: \(f.heard) → \(f.word) (\(count))") }
        }
        // Unusual words the user typed by hand, once they keep coming back.
        let other = Set(Self.words(transcript) + Self.words(before))
        for w in Set(Self.words(after)).subtracting(other) where w.count >= 4 && w.allSatisfy(\.isLetter) && !known(w) && !v.isRejected(w) && !v.isOrdinary(w) {
            evidence.typed[w, default: 0] += 1
            if evidence.typed[w]! >= 3 { evidence.typed[w] = nil; v.learn(Term(word: w, heardAs: [], learned: true)); log?("learned: \(w)") }
        }
        save()
    }

    /// Akademie to Akademien is grammar, Omarchi to Omarchy a spelling.
    private static func sameStem(_ f: Fix) -> Bool {
        Vocabulary.sound(f.heard) != Vocabulary.sound(f.word)
            && f.heard.lowercased().commonPrefix(with: f.word.lowercased()).count >= min(f.heard.count, f.word.count) - 2
    }

    nonisolated static func words(_ s: String) -> [String] {
        s.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters.union(.symbols)) }.filter { !$0.isEmpty }
    }

    /// Places where the field now holds something that sounds like what was dictated there.
    nonisolated static func fixes(from transcript: String, to field: String) -> [Fix] {
        let a = Array(words(transcript).suffix(1500)), b = words(field)
        guard !a.isEmpty, !b.isEmpty, b.count < 9000 else { return [] }
        // Longest common run of words, to line up both texts.
        let width = b.count + 1
        var t = [Int32](repeating: 0, count: (a.count + 1) * width)
        for i in stride(from: a.count - 1, through: 0, by: -1) {
            for j in stride(from: b.count - 1, through: 0, by: -1) {
                t[i * width + j] = a[i] == b[j] ? t[(i + 1) * width + j + 1] + 1 : max(t[(i + 1) * width + j], t[i * width + j + 1])
            }
        }
        var pairs: [(Int, Int)] = [], i = 0, j = 0
        while i < a.count, j < b.count {
            if a[i] == b[j] { pairs.append((i, j)); i += 1; j += 1 }
            else if t[(i + 1) * width + j] >= t[i * width + j + 1] { i += 1 } else { j += 1 }
        }
        guard pairs.count * 2 >= a.count || (a.count <= 4 && b.count <= 8) else { return [] }
        var out: [Fix] = [], pi = -1, pj = -1
        for (n, m) in (pairs + [(a.count, b.count)]).enumerated() {
            let heard = Array(a[(pi + 1)..<m.0])
            var now = Array(b[(pj + 1)..<m.1])
            // At the ends there may be other text, so only the nearest words count.
            if n == 0, !pairs.isEmpty { now = now.suffix(heard.count + 2) }
            if n == pairs.count, !pairs.isEmpty { now = Array(now.prefix(heard.count + 2)) }
            if !heard.isEmpty, !now.isEmpty, heard.count <= 8, now.count <= 10 { out += match(heard, now) }
            (pi, pj) = m
        }
        return out.filter { $0.heard != $0.word }
    }

    private nonisolated static func match(_ a: [String], _ b: [String]) -> [Fix] {
        struct Hit { var a: Range<Int>, b: Range<Int>, score: Double }
        var all: [Hit] = []
        for i in a.indices { for n in 1...3 where i + n <= a.count { for j in b.indices { for m in 1...3 where j + m <= b.count {
            let x = Vocabulary.sound(a[i..<(i + n)].joined()), y = Vocabulary.sound(b[j..<(j + m)].joined())
            guard min(x.count, y.count) >= 3 else { continue }
            let s = 1 - Double(Vocabulary.distance(x, y)) / Double(max(x.count, y.count))
            if s >= 0.6 { all.append(Hit(a: i..<(i + n), b: j..<(j + m), score: s - Double(n + m) * 0.01)) }
        } } } }
        var kept: [Hit] = []
        for h in all.sorted(by: { $0.score > $1.score }) where kept.allSatisfy({
            ($0.a.upperBound <= h.a.lowerBound && $0.b.upperBound <= h.b.lowerBound) || (h.a.upperBound <= $0.a.lowerBound && h.b.upperBound <= $0.b.lowerBound)
        }) { kept.append(h) }
        // "Les Paul" to "Less Pull" is one name, not two words.
        var joined: [Hit] = []
        for h in kept.sorted(by: { $0.a.lowerBound < $1.a.lowerBound }) {
            if let l = joined.last, l.a.upperBound == h.a.lowerBound, l.b.upperBound == h.b.lowerBound, h.b.upperBound - l.b.lowerBound <= 3,
               b[l.b.lowerBound..<h.b.upperBound].allSatisfy({ $0.first?.isUppercase == true }) {
                joined[joined.count - 1] = Hit(a: l.a.lowerBound..<h.a.upperBound, b: l.b.lowerBound..<h.b.upperBound, score: 1)
            } else { joined.append(h) }
        }
        return joined.map { Fix(heard: a[$0.a].joined(separator: " "), word: b[$0.b].joined(separator: " ")) }
    }
}

/// The words visible in the window the user dictates into. Kept in memory for one dictation only.
enum ScreenText {
    /// `fields` false: leaves out what stands in text fields. `fromEnd`: begins at the bottom of the page, where the newest
    /// message stands. A long conversation holds more than can be read in time.
    static func read(pid: pid_t, seconds: Double = 0.6, fields: Bool = true, fromEnd: Bool = false) -> String {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.3)
        guard let w = FieldTarget.value(app, kAXFocusedWindowAttribute), CFGetTypeID(w) == AXUIElementGetTypeID() else { return "" }
        let end = Date().addingTimeInterval(seconds)
        let names = [kAXSubroleAttribute, kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXVisibleChildrenAttribute, kAXChildrenAttribute, kAXRoleAttribute] as CFArray
        var queue: [AXUIElement] = [w as! AXUIElement], next = 0, pieces: [String] = [], length = 0
        while fromEnd ? !queue.isEmpty : next < queue.count, next < 4000, length < 60_000, Date() < end {
            let e = fromEnd ? queue.removeLast() : queue[next]; next += 1
            var r: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(e, names, [], &r) == .success, let v = r as? [AnyObject], v.count == 7 else { continue }
            if !fields, FieldTarget.textRoles.contains(v[6] as? String ?? "") { continue }
            if v[0] as? String == kAXSecureTextFieldSubrole { continue }
            for i in 1...3 { if let s = v[i] as? String, !s.isEmpty { pieces.append(s.suffix(8000) + "\n"); length += min(s.count, 8000) + 1 } }
            if let c = (v[4] as? [AXUIElement]).flatMap({ $0.isEmpty ? nil : $0 }) ?? (v[5] as? [AXUIElement]) { queue += c }
        }
        return (fromEnd ? pieces.reversed() : pieces).joined()
    }
}
