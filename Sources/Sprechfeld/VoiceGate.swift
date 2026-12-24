import Foundation

/// Mutes everything that is clearly not the user's voice. When in doubt, speech is kept.
struct VoiceGate {
    let me: [Float]
    private var raw: [Float] = []
    private var next = 0                    // first sample not yet released
    private var mine: Bool?                 // nil after a pause: no opinion yet
    private var quiet = 0
    private(set) var muted = 0, heard = 0   // samples of audible sound
    private static let hop = 8000, margin = 12000   // 0.5 s decided at a time, from 2 s of context

    init(me: [Float]) { self.me = me }

    mutating func feed(_ fresh: [Float], finished: Bool) async -> [Float] {
        raw += fresh
        var out: [Float] = []
        while next < raw.count, finished || raw.count >= next + Self.hop + Self.margin {
            let end = min(next + Self.hop, raw.count)
            var piece = Array(raw[next..<end])
            if piece.contains(where: { abs($0) > 0.004 }) {
                quiet = 0
                let from = max(0, next - Self.margin), to = min(raw.count, end + Self.margin)
                if to - from >= 8000,
                   let print = try? await VoicePrint.shared.prints(Array(raw[from..<to]), [0..<(Double(to - from) / 16000)]).first {
                    let s = VoicePrint.similarity(print, me)
                    mine = s >= (mine == nil ? 0.33 : mine! ? 0.28 : 0.40)
                }
                heard += piece.count
                if mine == false { muted += piece.count; piece = [Float](repeating: 0, count: piece.count) }
            } else {
                quiet += piece.count
                if quiet >= 16000 { mine = nil }
            }
            out += piece; next = end
        }
        let drop = next - 16000 * 4
        if drop > 16000 * 10 { raw.removeFirst(drop); next -= drop }
        return out
    }
}
