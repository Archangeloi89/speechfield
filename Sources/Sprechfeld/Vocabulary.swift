import AppKit
import SwiftUI

struct Term: Equatable, Identifiable {
    var word: String
    var heardAs: [String]
    var learned = false      // by itself, not typed in by the user
    var rejected = false     // removed by the user, so it is never learned again
    var id: String { word }
    var line: String { (rejected ? "! " : learned ? "~ " : "") + (heardAs.isEmpty ? word : "\(word) = \(heardAs.joined(separator: ", "))") }
}

/// Names and jargon. One readable text file in iCloud Drive, shared by all of the user's Macs.
@MainActor final class Vocabulary: ObservableObject {
    static let shared = Vocabulary()
    @Published private(set) var terms: [Term] = []
    @Published private(set) var problem: String?
    private var rejected: Set<String> = []
    private var all: [Term] = []
    /// Corrections seen only once; they count while the right word is on screen.
    var uncertain: [Learner.Fix] = []
    /// Words on screen during a dictation. Never written anywhere.
    private var screen = "", screenWords: [String] = [], nearby: [String: String?] = [:]
    private var rules: [(NSRegularExpression, String)] = []
    private var dictionaryWords: [String: Bool] = [:]
    /// Single words of the vocabulary, ready to compare, and what was found for words heard before. The same sentence comes by several times a second.
    private var singles: [(word: String, lower: String, sound: String)] = [], meant: [String: String?] = [:]
    private nonisolated static let disk = DispatchQueue(label: "sprechfeld.vocabulary")

    private nonisolated static var cloud: URL? {
        let d = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        return FileManager.default.fileExists(atPath: d.path) ? d.appendingPathComponent("Speechfield/Vocabulary.txt") : nil
    }
    private nonisolated static let local = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Speechfield/Vocabulary.txt")
    private nonisolated static var file: URL {
        if let p = ProcessInfo.processInfo.environment["SPRECHFELD_VOCABULARY"] { return URL(fileURLWithPath: p) }
        return cloud ?? local
    }
    var isSynced: Bool { Self.cloud != nil }
    nonisolated static var path: String { (file.path as NSString).abbreviatingWithTildeInPath }

    nonisolated static func parse(_ s: String) -> [Term] {
        var out: [Term] = []
        for l in s.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !l.isEmpty && !l.hasPrefix("#") && !l.hasPrefix("```") {
            let p = l.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard var w = p.first, !w.isEmpty else { continue }
            let mark = w.hasPrefix("! ") || w.hasPrefix("~ ") ? w.removeFirst() : " "
            w = w.trimmingCharacters(in: .whitespaces)
            let h = p.count < 2 ? [] : p[1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            merge(Term(word: w, heardAs: h, learned: mark == "~", rejected: mark == "!"), into: &out)
        }
        return out
    }
    private nonisolated static func merge(_ t: Term, into list: inout [Term]) {
        if let i = list.firstIndex(where: { $0.word == t.word }) {
            if t.rejected || list[i].rejected { list[i] = Term(word: t.word, heardAs: [], rejected: true); return }
            list[i].heardAs += t.heardAs.filter { !list[i].heardAs.contains($0) }
            list[i].learned = list[i].learned && t.learned
        } else { list.append(t) }
    }

    // MARK: Disk

    /// Reads the shared file, folding in edits made on two Macs at the same time. nil: unreadable; empty: no file yet.
    private nonisolated static func read() -> [Term]? {
        let url = file
        // iCloud may have moved the file off this Mac; a coordinated read brings it back.
        let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
        guard FileManager.default.fileExists(atPath: url.path) || FileManager.default.fileExists(atPath: placeholder.path) else { return [] }
        var list: [Term]?, e: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &e) { u in
            list = (try? String(contentsOf: u, encoding: .utf8)).map(parse)
        }
        if var l = list, let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: url), !conflicts.isEmpty {
            for v in conflicts { ((try? String(contentsOf: v.url, encoding: .utf8)).map(parse) ?? []).forEach { merge($0, into: &l) } }
            if write(l) { conflicts.forEach { $0.isResolved = true }; try? NSFileVersion.removeOtherVersionsOfItem(at: url) }
            list = l
        }
        return list
    }
    private nonisolated static func write(_ list: [Term]) -> Bool {
        let text = "# Speechfield vocabulary. One term per line: correct spelling = heard as, heard as\n# ~ learned by itself   ! removed, never learned again\n" + list.map(\.line).joined(separator: "\n") + "\n"
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var ok = false, e: NSError?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &e) { u in
            ok = (try? Data(text.utf8).write(to: u, options: .atomic)) != nil
        }
        return ok
    }

    func reload() { change { _ in false } }
    func save(_ t: Term, replacing old: String? = nil) {
        change { l in
            Self.put(t, in: &l, replacing: old); return true
        }
    }
    /// An edited word takes the place of the old one, also with a new spelling. If that spelling has an entry already, the two become one.
    nonisolated static func put(_ t: Term, in l: inout [Term], replacing old: String?) {
        guard let i = l.firstIndex(where: { $0.word == old ?? t.word && ($0.rejected || old != nil) }) else { return merge(t, into: &l) }
        var t = t
        if let k = l.firstIndex(where: { $0.word == t.word }), k != i {
            t.heardAs += l[k].heardAs.filter { !t.heardAs.contains($0) }
            l[i] = t; l.remove(at: k)
        } else { l[i] = t }
    }
    func remove(_ word: String) {
        change { l in
            guard let i = l.firstIndex(where: { $0.word == word }) else { return false }
            l[i] = Term(word: word, heardAs: [], rejected: true); return true
        }
    }
    func learn(_ t: Term) {
        change { l in
            // One heard phrase belongs to one word: the newest correction wins.
            for i in l.indices where l[i].word != t.word { l[i].heardAs.removeAll { t.heardAs.contains($0) } }
            Self.merge(t, into: &l); return true
        }
    }
    func add(_ new: [Term]) {
        change { l in new.forEach { Self.merge($0, into: &l) }; return !new.isEmpty }
    }
    func unlearn(_ heard: String, of word: String) {
        change { l in
            guard let i = l.firstIndex(where: { $0.word == word }) else { return false }
            l[i].heardAs.removeAll { $0.caseInsensitiveCompare(heard) == .orderedSame }; return true
        }
    }
    func isRejected(_ word: String) -> Bool { rejected.contains(word) }
    func isOrdinary(_ phrase: String) -> Bool { phrase.split(separator: " ").allSatisfy { isRealWord(String($0)) } }
    /// Capitals always pass the spelling check, so TAIS is judged as Tais.
    func isUnusual(_ phrase: String) -> Bool {
        phrase.split(separator: " ").contains { let w = String($0); return !isRealWord(w) || (Self.isCapitals(w) && !isRealWord(w.capitalized)) }
    }
    /// Several words written as one that the language of those words does not know. German accepts any compound, so it alone proves nothing.
    func isNewCompound(_ word: String, of heard: String) -> Bool {
        let parts = heard.split { $0 == " " || $0 == "-" }.map(String.init)
        // Short parts are left alone: "alot" and "infront" are slips, not names.
        guard parts.count > 1, parts.allSatisfy({ $0.count >= 3 }), parts.joined().lowercased() == word.lowercased() else { return false }
        // macOS accepts the name of an installed app in every language.
        return Self.appNames.contains(word.lowercased()) || ["en", "de"].contains { l in parts.allSatisfy { spelled($0, l) } && !spelled(word, l) && !spelled(word.lowercased(), l) }
    }
    private static var appNames: Set<String> {
        let folders = ["/Applications", NSHomeDirectory() + "/Applications"]
        let installed = folders.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }.filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }
        return Set((installed + ["Speechfield"]).map { $0.lowercased() })
    }
    private func spelled(_ w: String, _ language: String) -> Bool {
        NSSpellChecker.shared.checkSpelling(of: w, startingAt: 0, language: language, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
    }
    /// A name macOS happens to know: correct with a capital, unknown without.
    func isNameLike(_ w: String) -> Bool { w.first?.isUppercase == true && !w.contains(" ") && !isRealWord(w.lowercased()) }
    nonisolated static func isCapitals(_ w: String) -> Bool { w.count > 1 && w == w.uppercased() && w != w.lowercased() }

    /// Edits always start from the newest file, so another Mac's additions survive.
    private func change(_ edit: @escaping @Sendable (inout [Term]) -> Bool) {
        Self.disk.async {
            var list = Self.read()
            var failed = list == nil
            if var l = list, edit(&l) { if Self.write(l) { list = l } else { failed = true } }
            let result = list, bad = failed
            DispatchQueue.main.async {
                self.problem = bad ? "The vocabulary in iCloud Drive could not be opened." : nil
                if let result { self.apply(result) }
            }
        }
    }

    func apply(_ list: [Term]) {
        guard list != all || rules.isEmpty else { return }
        all = list; terms = list.filter { !$0.rejected }; rejected = Set(list.filter(\.rejected).map(\.word))
        rules = terms.flatMap { t in (t.heardAs + [t.word]).map { ($0, t.word) } }
            .sorted { $0.0.count > $1.0.count }
            .compactMap { heard, word in
                Self.pattern(heard).map { ($0, word) }
            }
        singles = terms.map(\.word).filter { $0.count >= 5 && !$0.contains(" ") }.map { ($0, $0.lowercased(), Self.sound($0)) }; meant = [:]
    }

    private static func pattern(_ heard: String) -> NSRegularExpression? {
        let p = heard.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "[\\s-]+")
        return try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])\(p)(?![\\p{L}\\p{N}])", options: .caseInsensitive)
    }

    // MARK: Correcting

    func see(_ text: String) {
        screen = text; nearby = [:]
        screenWords = Array(Set(text.split { !$0.isLetter }.map(String.init).filter { $0.count >= 5 }))
    }

    /// A word on screen that a misheard, non-existing word was probably meant to be.
    private func onScreen(_ w: String) -> String? {
        if let k = nearby[w] { return k }
        let key = Self.sound(w)
        let best = screenWords.lazy.filter { abs($0.count - w.count) <= 2 }
            .map { ($0, Self.sound($0) == key ? 0 : Self.distance(w.lowercased(), $0.lowercased())) }
            .filter { $0.1 <= max(1, $0.0.count / 4) }.min { $0.1 < $1.1 }?.0
        // Stefan and Stephan both exist; the one on screen is meant. Other real words stay as they are.
        let exists = isRealWord(w)
        let found = best.flatMap { b in !exists || (isNameLike(w) && Self.sound(b) == key) ? b : nil }.flatMap { $0 != w && !rejected.contains($0) && (!isRealWord($0) || isNameLike($0)) ? $0 : nil }
        nearby[w] = .some(found)
        return found
    }

    /// `live` also uses what is on screen, for the dictation that is running.
    func correct(_ s: String, live: Bool = false) -> String {
        guard !s.isEmpty else { return s }
        var s = s
        if live, !screen.isEmpty {
            for f in uncertain where !rejected.contains(f.word) && screen.contains(f.word) {
                if let r = Self.pattern(f.heard) { s = r.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: NSRegularExpression.escapedTemplate(for: f.word)) }
            }
            s = s.split(separator: " ", omittingEmptySubsequences: false).map { piece in
                let w = piece.trimmingCharacters(in: .punctuationCharacters)
                guard w.count >= 4, !screenWords.contains(w), !terms.contains(where: { $0.word == w }), let best = onScreen(w) else { return String(piece) }
                return piece.replacingOccurrences(of: w, with: best)
            }.joined(separator: " ")
        }
        guard !terms.isEmpty else { return s }
        var out = s
        for (r, word) in rules {
            out = r.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: NSRegularExpression.escapedTemplate(for: word))
        }
        guard !singles.isEmpty else { return out }
        return out.split(separator: " ", omittingEmptySubsequences: false).map { piece in
            let w = piece.trimmingCharacters(in: .punctuationCharacters)
            guard w.count >= 4, let word = single(w) else { return String(piece) }
            return piece.replacingOccurrences(of: w, with: word)
        }.joined(separator: " ")
    }
    /// The vocabulary word that a heard word was meant to be.
    private func single(_ w: String) -> String? {
        if let known = meant[w] { return known }
        func find() -> String? {
            guard !singles.contains(where: { $0.word == w }) else { return nil }
            let sound = Self.sound(w), lower = w.lowercased()
            if let same = singles.first(where: { $0.sound == sound }) { return same.word }
            guard let best = singles.map({ ($0.word, Self.distance(lower, $0.lower)) }).min(by: { $0.1 < $1.1 }),
                  best.1 <= max(1, best.0.count / 4), !isRealWord(w) else { return nil }
            return best.0
        }
        let found = find()
        if meant.count > 5000 { meant = [:] }
        meant[w] = .some(found)
        return found
    }

    /// Word by word, keeping times. A term that replaces several words spans all of them.
    func correct(_ words: [SpokenWord]) -> [SpokenWord] {
        guard !terms.isEmpty else { return words }
        let longest = max(1, terms.flatMap { $0.heardAs + [$0.word] }.map { $0.split(separator: " ").count }.max() ?? 1)
        var out: [SpokenWord] = [], i = 0
        while i < words.count {
            var used = 1, text = correct(words[i].text)
            if longest > 1 {
                for n in stride(from: min(longest, words.count - i), to: 1, by: -1) {
                    let phrase = words[i..<(i + n)].map(\.text).joined(separator: " "), whole = NSRange(phrase.startIndex..., in: phrase)
                    // Only when one term covers the phrase from its first to its last word.
                    if let (r, w) = rules.first(where: { r, _ in
                        guard let m = r.firstMatch(in: phrase, range: whole) else { return false }
                        let edge = (phrase as NSString).replacingCharacters(in: m.range, with: "")
                        return !edge.contains { $0.isLetter || $0.isNumber || $0 == " " }
                    }) {
                        text = r.stringByReplacingMatches(in: phrase, range: whole, withTemplate: NSRegularExpression.escapedTemplate(for: w)); used = n; break
                    }
                }
            }
            out.append(SpokenWord(text: text, start: words[i].start, end: words[i + used - 1].end)); i += used
        }
        return out
    }

    private func isRealWord(_ w: String) -> Bool {
        if let k = dictionaryWords[w] { return k }
        let c = NSSpellChecker.shared
        let real = ["de", "en"].contains {
            c.checkSpelling(of: w, startingAt: 0, language: $0, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).location == NSNotFound
        }
        dictionaryWords[w] = real
        return real
    }

    /// Spellings that sound alike in German or English get the same key.
    nonisolated static func sound(_ w: String) -> String {
        var s = w.lowercased()
        for (a, b) in [("ph", "f"), ("ck", "k"), ("ie", "i"), ("y", "i"), ("z", "s"), ("ß", "s"), ("c", "k"), ("v", "f")] { s = s.replacingOccurrences(of: a, with: b) }
        return s.reduce(into: "") { if $0.last != $1 { $0.append($1) } }
    }

    nonisolated static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
        var row = Array(0...b.count)
        for i in 1...max(a.count, 1) where !a.isEmpty {
            var d = row[0]; row[0] = i
            for j in 1...b.count { let o = row[j]; row[j] = min(d + (a[i - 1] == b[j - 1] ? 0 : 1), o + 1, row[j - 1] + 1); d = o }
        }
        return row[b.count]
    }
}

struct VocabularyView: View {
    @ObservedObject var v = Vocabulary.shared
    @ObservedObject var learner = Learner.shared
    @State private var word = ""
    @State private var heard = ""
    @State private var editing: String?      // the entry being edited, by its spelling before the edit
    @FocusState private var inWord: Bool
    @State private var note: String?
    @State var offer: [Term]?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                TextField("Correct spelling", text: $word).focused($inWord)
                TextField("Heard as (optional)", text: $heard)
                if editing != nil { Button("Cancel", action: clear).keyboardShortcut(.cancelAction) }
                Button(editing == nil ? "Add" : "Save", action: add).keyboardShortcut(.defaultAction).disabled(clean(word).isEmpty)
            }.textFieldStyle(.roundedBorder)
            if let offer {
                WordListOffer(terms: offer, add: { v.add($0); self.offer = nil }, cancel: { self.offer = nil })
            } else if v.terms.isEmpty, learner.waiting.isEmpty {
                VStack(spacing: 6) {
                    Text("No words yet").fontWeight(.semibold)
                    Text("Correct a name in the text after dictating it, and Speechfield learns it. Ordinary words need two corrections. To start with a full list, ask your AI.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 340).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if !learner.waiting.isEmpty {
                        Section("Corrected once. Learned the next time, or now:") {
                            ForEach(learner.waiting, id: \.key) { f in
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) { Text(f.word); Text("Heard as " + f.heard).font(.caption).foregroundStyle(.secondary) }
                                    Spacer()
                                    Button("Learn") { learner.settle(f, learn: true) }.accessibilityLabel("Learn \(f.word)")
                                    Button { learner.settle(f, learn: false) } label: { Image(systemName: "trash") }.accessibilityLabel("Forget \(f.word)")
                                }.buttonStyle(.borderless).padding(.vertical, 2)
                            }
                        }
                    }
                    ForEach(v.terms.reversed()) { t in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 5) {
                                Text(t.word)
                                if t.learned { Image(systemName: "sparkle").font(.caption2).foregroundStyle(.secondary).help("Learned from you").accessibilityLabel("Learned from you") }
                            }
                            if !t.heardAs.isEmpty { Text("Heard as " + t.heardAs.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Button { editing = t.word; word = t.word; heard = t.heardAs.joined(separator: ", "); inWord = true } label: { Image(systemName: "pencil") }
                            .accessibilityLabel("Edit \(t.word)")
                        Button { v.remove(t.word); if editing == t.word { clear() } } label: { Image(systemName: "trash") }.accessibilityLabel("Remove \(t.word)")
                    }.buttonStyle(.borderless).padding(.vertical, 2)
                    }
                }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 8))
            }
            if offer == nil {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Let your AI fill this")
                        Text(note ?? "Send it the prompt. It fills the file itself or gives you a list to paste.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button("Copy prompt") {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(WordList.prompt(), forType: .string)
                        note = "Copied. Send it to your AI. If it answers with a list, copy that and paste it here."
                    }
                    // Apple's own button, so macOS does not ask for permission to read the clipboard.
                    PasteButton(payloadType: String.self) { s in
                        Task { @MainActor in
                            let found = WordList.read(s.joined(separator: "\n"), into: v)
                            if found.isEmpty { note = "No new words found in what you copied." } else { note = nil; offer = found }
                        }
                    }
                }
            }
            Toggle("Learn from my corrections", isOn: $learner.enabled)
            Label(v.problem ?? (v.isSynced ? "Synced with your other Macs through iCloud Drive" : "Turn on iCloud Drive to sync with your other Macs"),
                  systemImage: v.problem == nil && v.isSynced ? "checkmark.icloud" : "exclamationmark.icloud")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(18).frame(minWidth: 440, minHeight: 360).onAppear { inWord = true }
        // An AI or another Mac may have changed the file in the meantime.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in v.reload() }
    }
    private func clean(_ s: String) -> String { s.replacingOccurrences(of: "=", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
    private func add() {
        let w = clean(word); guard !w.isEmpty else { return }
        let h = clean(heard).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        v.save(Term(word: w, heardAs: h), replacing: editing ?? (v.terms.contains { $0.word == w } ? w : nil))
        clear()
    }
    private func clear() { editing = nil; word = ""; heard = ""; inWord = true }
}
