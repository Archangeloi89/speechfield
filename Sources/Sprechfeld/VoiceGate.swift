import Accelerate
import Foundation

/// Mutes everything that is clearly not one of the allowed voices. When in doubt, speech is kept.
struct VoiceGate {
    let allowed: [[Float]]
    private var raw: [Float] = []
    private var next = 0                    // first sample not yet released
    private var mine: Bool?                 // nil after a pause: no opinion yet
    private var quiet = 0
    private(set) var muted = 0, heard = 0   // samples of audible sound
    /// A quarter second is decided at a time, from two seconds around it. While an allowed voice clearly goes on,
    /// a tenth of a second ahead is enough. Measured with --gate.
    struct Tuning { var hop = 4000, back = 12000, ahead = 12000; var early = 1600, recent = 12000; var sure: Float = 0.45 }
    var tuning = Tuning()
    private(set) var waited = 0.0, released = 0, early = 0, prints = 0

    private var tried = -1

    init(allowed: [[Float]]) { self.allowed = allowed }

    private func likeness(_ v: [Float]) -> Float { allowed.map { VoicePrint.similarity(v, $0) }.max() ?? -1 }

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
                    guard let v = try? await VoicePrint.shared.prints(Array(raw[from..<to]), [0..<(Double(to - from) / 16000)]).first,
                          likeness(v) >= t.sure else { break }
                    quiet = 0; heard += p.count; early += p.count
                    out += p; waited += Double(raw.count - next) * Double(p.count); released += p.count; next = end; continue
                }
            }
            var piece = Array(raw[next..<end])
            if vDSP.maximumMagnitude(piece) > 0.004 {
                quiet = 0
                let from = max(0, next - t.back), to = min(raw.count, end + t.ahead)
                prints += 1
                if to - from >= 8000,
                   let print = try? await VoicePrint.shared.prints(Array(raw[from..<to]), [0..<(Double(to - from) / 16000)]).first {
                    let s = likeness(print)
                    mine = s >= (mine == nil ? 0.33 : mine! ? 0.28 : 0.40)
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
