import Accelerate
import Foundation

/// Mutes everything that is clearly not one of the allowed voices. When in doubt, speech is kept.
/// Saved voices that are not allowed help: whoever sounds more like one of them is left out.
struct VoiceGate {
    let allowed: [[Float]], others: [[Float]]
    private var here: [[Float]], there: [[Float]]   // both as they sound today, in this room
    private var met = 0                             // how often one of the others was clearly heard
    private var raw: [Float] = []
    private var next = 0                    // first sample not yet released
    private var mine: Bool?                 // nil after a pause: no opinion yet
    private var quiet = 0
    private(set) var muted = 0, heard = 0   // samples of audible sound
    /// A quarter second is decided at a time, from two seconds around it. While an allowed voice clearly goes on,
    /// a tenth of a second ahead is enough. Measured with --gate.
    struct Tuning { var hop = 4000, back = 12000, ahead = 12000; var early = 1600, recent = 12000, close = 6000; var sure: Float = 0.45, known: Float = 0.5 }
    var tuning = Tuning()
    private(set) var waited = 0.0, released = 0, early = 0, prints = 0

    private var tried = -1

    init(allowed: [[Float]], others: [[Float]] = []) {
        // The same person saved under a second name must not shut themselves out.
        let others = others.filter { o in !allowed.contains { VoicePrint.similarity($0, o) >= 0.6 } }
        self.allowed = allowed; self.others = others
        here = allowed.map { $0.map { $0 * 8 } }; there = others.map { $0.map { $0 * 8 } }
    }

    private static func best(_ v: [Float], _ list: [[Float]]) -> Float { list.map { VoicePrint.similarity(v, $0) }.max() ?? -1 }
    /// How much this sounds like an allowed voice, and like someone else's.
    private func likeness(_ v: [Float]) -> (own: Float, other: Float) {
        if others.isEmpty { return (Self.best(v, allowed), -1) }
        return (max(Self.best(v, allowed), Self.best(v, here.map(VoicePrint.unit))), max(Self.best(v, others), Self.best(v, there.map(VoicePrint.unit))))
    }
    /// Only with other voices to compare with, or a stranger could slowly become familiar.
    private mutating func adapt(_ v: [Float], _ like: (own: Float, other: Float)) {
        guard !others.isEmpty, abs(like.own - like.other) > 0.15 else { return }
        func add(_ saved: [[Float]], _ today: inout [[Float]]) -> Bool {
            guard let k = saved.indices.max(by: { VoicePrint.similarity(v, saved[$0]) < VoicePrint.similarity(v, saved[$1]) }),
                  VoicePrint.similarity(v, saved[k]) >= tuning.known, v.count == today[k].count else { return false }
            for i in v.indices { today[k][i] = today[k][i] * 0.98 + v[i] }
            return true
        }
        if like.own > like.other { _ = add(allowed, &here) } else if add(others, &there) { met += 1 }
    }
    /// `margin`: how much closer this is to the allowed voices than to the others.
    private func isMine(_ like: (own: Float, other: Float), _ margin: Float) -> Bool {
        if like.other >= 0.2, margin < 0 { return false }
        // Once the other person has been heard here, the comparison is worth more than the likeness alone.
        if met >= 4, margin > 0.1, like.own >= 0.25 { return true }
        return like.own >= (mine == nil ? 0.33 : mine! ? 0.28 : 0.40)
    }
    private func print(_ from: Int, _ to: Int) async -> [Float]? {
        try? await VoicePrint.shared.prints(Array(raw[from..<to]), [0..<(Double(to - from) / 16000)]).first
    }

    mutating func feed(_ fresh: [Float], finished: Bool) async -> [Float] {
        raw += fresh
        var out: [Float] = []
        let t = tuning
        while next < raw.count, finished || raw.count >= next + t.hop + (t.early > 0 ? t.early : t.ahead) {
            let end = min(next + t.hop, raw.count)
            // Clearly still an allowed voice: no need to wait for more context.
            if !finished, raw.count < end + t.ahead {
                let p = raw[next..<end]
                if vDSP.maximumMagnitude(p) > 0.004 {
                    guard mine == true, tried != next + raw.count / 1600 else { break }
                    tried = next + raw.count / 1600
                    let to = min(raw.count, end + t.early), from = max(0, to - t.recent)
                    prints += 1
                    guard let v = await print(from, to),
                          case let like = likeness(v), like.own >= t.sure, like.own - like.other > 0.1 else { break }
                    quiet = 0; heard += p.count; early += p.count
                    out += p; waited += Double(raw.count - next) * Double(p.count); released += p.count; next = end; continue
                }
            }
            var piece = Array(raw[next..<end])
            if vDSP.maximumMagnitude(piece) > 0.004 {
                quiet = 0
                let from = max(0, next - t.back), to = min(raw.count, end + t.ahead)
                prints += 1
                if to - from >= 8000, let v = await print(from, to) {
                    let like = likeness(v)
                    var margin = like.own - like.other
                    // Near a change of speaker, a closer look tells whose words these are.
                    if !others.isEmpty, abs(margin) < 0.25 {
                        let from = max(0, next - t.close), to = min(raw.count, end + t.close)
                        prints += 1
                        if to - from >= 8000, let v = await print(from, to), case let near = likeness(v) { margin = (margin + near.own - near.other) / 2 }
                    }
                    mine = isMine(like, margin); adapt(v, like)
                }
                heard += piece.count
                if mine == false { muted += piece.count; piece = [Float](repeating: 0, count: piece.count) }
            } else {
                quiet += piece.count
                if quiet >= 16000 { mine = nil }
            }
            waited += Double(raw.count - next) * Double(piece.count); released += piece.count
            out += piece; next = end
        }
        let drop = next - 16000 * 4
        if drop > 16000 * 10 { raw.removeFirst(drop); next -= drop }
        return out
    }
}
