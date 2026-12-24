import AppKit
import SwiftUI

struct Term: Equatable, Identifiable {
    var word: String
    var heardAs: [String]
    var id: String { word }
    var line: String { heardAs.isEmpty ? word : "\(word) = \(heardAs.joined(separator: ", "))" }
}

/// Names and jargon. One readable text file in iCloud Drive, shared by all of the user's Macs.
@MainActor final class Vocabulary: ObservableObject {
    static let shared = Vocabulary()
    @Published private(set) var terms: [Term] = []
    @Published private(set) var problem: String?
    private var rules: [(NSRegularExpression, String)] = []
    private var dictionaryWords: [String: Bool] = [:]
    private nonisolated static let disk = DispatchQueue(label: "sprechfeld.vocabulary")

    private nonisolated static var cloud: URL? {
        let d = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        return FileManager.default.fileExists(atPath: d.path) ? d.appendingPathComponent("Sprechfeld/Vocabulary.txt") : nil
    }
    private nonisolated static let local = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Sprechfeld/Vocabulary.txt")
    private nonisolated static var file: URL {
        if let p = ProcessInfo.processInfo.environment["SPRECHFELD_VOCABULARY"] { return URL(fileURLWithPath: p) }
        return cloud ?? local
    }
    var isSynced: Bool { Self.cloud != nil }

    nonisolated static func parse(_ s: String) -> [Term] {
        var out: [Term] = []
        for l in s.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) where !l.isEmpty && !l.hasPrefix("#") {
            let p = l.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard let w = p.first, !w.isEmpty else { continue }
            let h = p.count < 2 ? [] : p[1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            merge(Term(word: w, heardAs: h), into: &out)
        }
        return out
    }
    private nonisolated static func merge(_ t: Term, into list: inout [Term]) {
        if let i = list.firstIndex(where: { $0.word == t.word }) {
            list[i].heardAs += t.heardAs.filter { !list[i].heardAs.contains($0) }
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
        let text = "# Sprechfeld vocabulary. One term per line: correct spelling = heard as, heard as\n" + list.map(\.line).joined(separator: "\n") + "\n"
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
            if let old, let i = l.firstIndex(where: { $0.word == old }) { l[i] = t } else { Self.merge(t, into: &l) }
            return true
        }
    }
    func remove(_ word: String) { change { l in l.removeAll { $0.word == word }; return true } }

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
        guard list != terms || rules.isEmpty else { return }
        terms = list
        rules = list.flatMap { t in (t.heardAs + [t.word]).map { ($0, t.word) } }
            .sorted { $0.0.count > $1.0.count }
            .compactMap { heard, word in
                let p = heard.split(separator: " ").map { NSRegularExpression.escapedPattern(for: String($0)) }.joined(separator: "[\\s-]+")
                return (try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])\(p)(?![\\p{L}\\p{N}])", options: .caseInsensitive)).map { ($0, word) }
            }
    }

    // MARK: Correcting

    func correct(_ s: String) -> String {
        guard !terms.isEmpty, !s.isEmpty else { return s }
        var out = s
        for (r, word) in rules {
            out = r.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: NSRegularExpression.escapedTemplate(for: word))
        }
        let singles = terms.map(\.word).filter { $0.count >= 5 && !$0.contains(" ") }
        guard !singles.isEmpty else { return out }
        return out.split(separator: " ", omittingEmptySubsequences: false).map { piece in
            let w = piece.trimmingCharacters(in: .punctuationCharacters)
            guard w.count >= 4, !singles.contains(w) else { return String(piece) }
            if let same = singles.first(where: { Self.sound($0) == Self.sound(w) }) { return piece.replacingOccurrences(of: w, with: same) }
            guard
                  let best = singles.map({ ($0, Self.distance(w.lowercased(), $0.lowercased())) }).min(by: { $0.1 < $1.1 }),
                  best.1 <= max(1, best.0.count / 4), !isRealWord(w) else { return String(piece) }
            return piece.replacingOccurrences(of: w, with: best.0)
        }.joined(separator: " ")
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
    private static func sound(_ w: String) -> String {
        var s = w.lowercased()
        for (a, b) in [("ph", "f"), ("ck", "k"), ("ie", "i"), ("y", "i"), ("z", "s"), ("ß", "s"), ("c", "k"), ("v", "f")] { s = s.replacingOccurrences(of: a, with: b) }
        return s.reduce(into: "") { if $0.last != $1 { $0.append($1) } }
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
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
    @State private var word = ""
    @State private var heard = ""
    @FocusState private var inWord: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                TextField("Correct spelling", text: $word).focused($inWord)
                TextField("Heard as (optional)", text: $heard)
                Button("Add", action: add).keyboardShortcut(.defaultAction).disabled(clean(word).isEmpty)
            }.textFieldStyle(.roundedBorder)
            if v.terms.isEmpty {
                VStack(spacing: 6) {
                    Text("Add names and terms you use often").fontWeight(.semibold)
                    Text("For example “Less Pull”, heard as “Les Paul”.").foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(v.terms.reversed()) { t in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(t.word)
                            if !t.heardAs.isEmpty { Text("Heard as " + t.heardAs.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Button { word = t.word; heard = t.heardAs.joined(separator: ", "); inWord = true } label: { Image(systemName: "pencil") }
                            .accessibilityLabel("Edit \(t.word)")
                        Button { v.remove(t.word) } label: { Image(systemName: "trash") }.accessibilityLabel("Remove \(t.word)")
                    }.buttonStyle(.borderless).padding(.vertical, 2)
                }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 8))
            }
            Label(v.problem ?? (v.isSynced ? "Synced with your other Macs through iCloud Drive" : "Turn on iCloud Drive to sync with your other Macs"),
                  systemImage: v.problem == nil && v.isSynced ? "checkmark.icloud" : "exclamationmark.icloud")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(18).frame(minWidth: 440, minHeight: 360).onAppear { inWord = true }
    }
    private func clean(_ s: String) -> String { s.replacingOccurrences(of: "=", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
    private func add() {
        let w = clean(word); guard !w.isEmpty else { return }
        let h = clean(heard).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        v.save(Term(word: w, heardAs: h), replacing: v.terms.contains { $0.word == w } ? w : nil)
        word = ""; heard = ""; inWord = true
    }
}
