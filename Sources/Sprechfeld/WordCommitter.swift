import Foundation

/// Turns a series of growing, sometimes revised transcripts into append-only text.
/// A word is released once two passes agree on it and more words follow. Punctuation
/// after the newest word waits for the next word, because the model ends every
/// unfinished phrase with a full stop.
struct WordCommitter {
    private var committed: [String] = []      // normalised words of this window
    private var previous: [String] = []
    private var pendingPunctuation = ""
    private var anythingWritten = false
    private var carried = false               // the punctuation comes from the previous window
    private static let closing = CharacterSet(charactersIn: ".,;:!?…)]}\"”“»«’")
    private static let guardWords = 2

    private(set) var tentative = ""
    var count: Int { committed.count }
    /// The audio of the first `n` written words has left the window.
    mutating func forget(_ n: Int) { committed.removeFirst(min(n, committed.count)); previous.removeFirst(min(n, previous.count)) }

    /// From silence the models sometimes make a lone mark. It is no word: not at the beginning, and not after another end mark.
    static func words(_ s: String) -> [String] {
        s.split(whereSeparator: \.isWhitespace).reduce(into: []) { out, w in
            let isMark = w.unicodeScalars.allSatisfy(closing.contains)
            if !isMark || out.last?.last.map({ !".!?…".contains($0) }) == true { out.append(String(w)) }
        }
    }
    static func norm(_ w: String) -> String {
        let n = w.lowercased().filter { $0.isLetter || $0.isNumber }
        return n.isEmpty ? w : n
    }
    /// A stretch read a second time often begins with the end of the last word, which must not be written twice.
    static func dropping(_ written: [String], from text: String) -> String {
        let raw = words(text), h = raw.map(norm)
        for n in stride(from: min(written.count, h.count), to: 0, by: -1) where Array(h.prefix(n)) == Array(written.suffix(n)) {
            return raw.dropFirst(n).joined(separator: " ")
        }
        // The second reading may spell the last word a little differently, or begin in the middle of an earlier one.
        if let last = written.last {
            for i in 0..<min(h.count, written.count + 1) where isLike(h[i], last) && (i == 0 || written.count < 2 || isLike(h[i - 1], written[written.count - 2])) {
                return raw.dropFirst(i + 1).joined(separator: " ")
            }
        }
        return text
    }
    private static func isLike(_ a: String, _ b: String) -> Bool {
        a == b || min(a.count, b.count) >= 4 && Vocabulary.distance(a, b) <= max(a.count, b.count) / 3
    }
    private static func split(_ w: String) -> (core: String, tail: String) {
        var core = Substring(w)
        while let c = core.unicodeScalars.last, closing.contains(c) { core = Substring(core.unicodeScalars.dropLast()) }
        return core.isEmpty ? (w, "") : (String(core), String(w.dropFirst(core.count)))
    }

    /// Index in `h` just after the part that corresponds to the committed words.
    private func resumeIndex(_ h: [String]) -> Int {
        let n = committed.count, m = h.count
        if n == 0 { return 0 }
        if m >= n, Array(h[0..<n]) == committed { return n }
        var row = Array(0...m)
        for i in 1...n {
            var diagonal = row[0]; row[0] = i
            if m > 0 {
                for j in 1...m {
                    let old = row[j]
                    row[j] = min(diagonal + (committed[i - 1] == h[j - 1] ? 0 : 1), old + 1, row[j - 1] + 1)
                    diagonal = old
                }
            }
        }
        return (0...m).min { (row[$0], abs($0 - n)) < (row[$1], abs($1 - n)) }!
    }

    /// `settled`: the speaker paused, so every word may be released.
    /// `closing`: the audio window ends here. Its last punctuation still waits for the next words.
    /// `final`: nothing follows, so that punctuation is released too.
    mutating func update(_ text: String, settled: Bool, closing: Bool, final: Bool) -> String {
        let raw = Self.words(text), h = raw.map(Self.norm)
        let from = resumeIndex(h)
        var end = from
        if settled || closing { end = h.count } else {
            while end < h.count - Self.guardWords, end < previous.count, h[end] == previous[end] { end += 1 }
        }
        previous = h
        var out = ""
        // The latest pass knows best how the last released word is punctuated.
        if from > 0, from <= raw.count, !committed.isEmpty { pendingPunctuation = Self.split(raw[from - 1]).tail }
        for i in from..<max(from, end) {
            let part = Self.split(raw[i])
            // The next window goes on in lower case, so the sentence had not ended after all.
            if carried, pendingPunctuation == ".", part.core.first?.isLowercase == true { pendingPunctuation = "" }
            carried = false
            out += pendingPunctuation + (anythingWritten ? " " : "") + part.core
            pendingPunctuation = part.tail
            anythingWritten = true
            committed.append(h[i])
        }
        tentative = raw[max(from, end)...].joined(separator: " ")
        if closing {
            committed = []; previous = []; tentative = ""; carried = true
        }
        if final {
            out += pendingPunctuation
            pendingPunctuation = ""; carried = false; anythingWritten = false
        }
        return out
    }
}
