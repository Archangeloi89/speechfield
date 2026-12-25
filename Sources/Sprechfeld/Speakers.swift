import Foundation

/// Decides who says each word of a recording. The speaker model finds the voices; every word is then compared with
/// them again, and a change of speaker has to be worth it: it costs little after a pause or the end of a sentence,
/// and much in the middle of one. Measured with --who.
enum Speakers {
    typealias Segment = (id: String, start: Double, end: Double)
    private static let weight = 30.0, hint = 2.0, change = 4.0, natural = 0.2

    static func assign(_ words: [SpokenWord], _ segments: [Segment], _ audio: LongAudio) async throws -> [String] {
        let first = nearest(words, segments)
        var length: [String: Double] = [:]
        for s in segments { length[s.id, default: 0] += s.end - s.start }
        // A voice heard for only a moment is mostly a noise or a laugh.
        let least = min(8, 0.15 * length.values.reduce(0, +)), ids = length.keys.filter { length[$0]! >= least }.sorted()
        guard ids.count > 1, !words.isEmpty else { return first }

        let voices = try await prints(words, audio), heard = first.map { ids.firstIndex(of: $0) }
        let seconds = words.map { min(1, max(0.1, $0.end - $0.start)) }
        let costs = words.indices.map { i -> Double in
            guard i > 0 else { return 0 }
            var c = change
            if words[i].start - words[i - 1].end >= 0.3 { c *= natural }
            if let end = words[i - 1].text.last, ".?!…".contains(end) { c = max(c * natural, change * natural * natural) }
            return c
        }
        var who = heard
        for _ in 0..<3 {
            // How each voice sounds in this very recording, from words well inside its turns.
            let sound = ids.indices.map { k -> [Float] in
                let all = who.indices.filter { who[$0] == k }
                let inner = all.filter { i in (max(0, i - 2)...min(who.count - 1, i + 2)).allSatisfy { who[$0] == k } }
                return VoicePrint.mean((inner.isEmpty ? all : inner).map { voices[$0] }.filter { !$0.isEmpty })
            }
            // The most likely course of the whole conversation.
            var score = [Double](repeating: 0, count: ids.count), from: [[Int]] = []
            for i in words.indices {
                let top = score.indices.max { score[$0] < score[$1] }!
                var step = Array(score.indices)
                for k in ids.indices {
                    if score[top] - costs[i] > score[k] { step[k] = top }
                }
                score = ids.indices.map { k in
                    let like = voices[i].isEmpty || sound[k].isEmpty ? 0 : Double(VoicePrint.similarity(voices[i], sound[k]))
                    return (step[k] == k ? score[k] : score[top] - costs[i]) + (like * weight + (heard[i] == k ? hint : 0)) * seconds[i]
                }
                from.append(step)
            }
            var k = score.indices.max { score[$0] < score[$1] }!
            for i in words.indices.reversed() { who[i] = k; k = from[i][k] }
        }
        return who.map { ids[$0!] }
    }

    /// The voice in the second and a half around each word; neighbouring words share one.
    private static func prints(_ words: [SpokenWord], _ audio: LongAudio) async throws -> [[Float]] {
        var out: [[Float]] = [], last = -1
        for w in words {
            let at = Int((w.start + w.end) / 2 * 8)          // eighths of a second
            if at == last { out.append(out.last!); continue }
            last = at
            let mid = at * 2000 + 1000, x = try audio.read(max(0, mid - 12000)..<max(0, min(audio.count, mid + 12000)))
            out.append(x.count < 8000 ? [] : (try? await VoicePrint.shared.prints(x, [0..<(Double(x.count) / 16000)]).first) ?? [])
        }
        return out
    }

    /// The segment each word overlaps most, or the closest one.
    private static func nearest(_ words: [SpokenWord], _ segments: [Segment]) -> [String] {
        let sorted = segments.sorted { $0.start < $1.start }
        let longest = sorted.map { $0.end - $0.start }.max() ?? 0
        var first = 0
        return words.map { w in
            // Segments that ended long before this word can never match again.
            while first + 1 < sorted.count, sorted[first + 1].start + longest < w.start - 5 { first += 1 }
            var best = "", score = -Double.infinity
            for s in sorted[min(first, sorted.count)...] {
                let fit = min(s.end, w.end) - max(s.start, w.start)      // negative: distance
                if fit > score { score = fit; best = s.id }
                if s.start > w.end + max(0, -score) { break }
            }
            return best
        }
    }
}
