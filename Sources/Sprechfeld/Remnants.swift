import Accelerate
import CoreAudio
import Foundation

/// The sound cancelling leaves a faint, garbled rest of a video, and the models invent words from it.
/// Whatever is far quieter than the user's own voice becomes silence, but only while another app is playing sound.
struct Remnants {
    private static let block = 1600
    private var rest: [Float] = [], held: [Float] = []      // the last moment before a word, in case one begins
    private var voice: [Float] = []                         // loudness of the user's speech, 100 ms each
    private var open = 0                                    // blocks to keep after the last clear sound
    private(set) var muted = 0
    /// How loud the user was in the last dictation, by microphone. Counted at half, so a quieter start is still heard.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var last: [String: [Float]] = [:]
    private let microphone: String
    init(microphone: String) { self.microphone = microphone; voice = Self.lock.withLock { Self.last[microphone] ?? [] }.map { $0 / 2 } }

    /// 26 dB below the voice.
    private var limit: Float { voice.count < 10 ? 0 : voice.sorted()[voice.count * 4 / 5] * 0.05 }

    mutating func feed(_ x: [Float], playing: Bool, finished: Bool) -> [Float] {
        rest += x
        var out: [Float] = [], i = 0
        while i + Self.block <= rest.count {
            let b = Array(rest[i..<(i + Self.block)]), level = vDSP.rootMeanSquare(b), limit = limit; i += Self.block
            // After a pause it takes a clearer sound to begin again; the moment before it is kept.
            if !playing || level > (open > 0 ? limit : limit * 2) {
                out += held + b; held = []; open = 5
                if level > max(0.004, limit * 2) { voice.append(level); if voice.count > 100 { voice.removeFirst() } }
            } else if open > 0 { open -= 1; out += b } else {
                held += b
                if held.count > Self.block * 4 {
                    out += [Float](repeating: 0, count: Self.block); muted += Self.block; held.removeFirst(Self.block)
                }
            }
        }
        rest.removeFirst(i)
        if finished { out += [Float](repeating: 0, count: held.count) + (open > 0 || !playing ? rest : [Float](repeating: 0, count: rest.count)); held = []; rest = []; if voice.count >= 10 { Self.lock.withLock { Self.last[microphone] = voice } } }
        return out
    }
}

/// Whether another app is playing sound right now. Needs no permission.
enum Playback {
    static var isOn: Bool {
        guard #available(macOS 14.2, *) else { return false }
        func address(_ s: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
            .init(mSelector: s, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        }
        func number(_ id: AudioObjectID, _ s: AudioObjectPropertySelector) -> UInt32 {
            var a = address(s), v: UInt32 = 0, size: UInt32 = 4
            return AudioObjectGetPropertyData(id, &a, 0, nil, &size, &v) == noErr ? v : 0
        }
        var a = address(kAudioHardwarePropertyProcessObjectList), size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &a, 0, nil, &size) == noErr else { return false }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / 4)
        guard AudioObjectGetPropertyData(system, &a, 0, nil, &size, &ids) == noErr else { return false }
        return ids.contains { number($0, kAudioProcessPropertyIsRunningOutput) == 1 && number($0, kAudioProcessPropertyPID) != UInt32(getpid()) }
    }
}
