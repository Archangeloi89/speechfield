import Accelerate
import Foundation
import FluidAudio

/// Re-reads the current stretch of speech as it grows, with the full model on the GPU.
/// Nano on the Neural Engine steps in while the full model loads, is busy or fails.
actor LiveTranscriber {
    private var models: CoherePipeline.LoadedModels?
    private var loading: Task<CoherePipeline.LoadedModels, Error>?
    private let pipeline = CoherePipeline()
    private(set) var fullPasses = 0, nanoPasses = 0, restedSeconds = 0.0, rescues = 0

    static var modelDirectory: URL {
        if let p = ProcessInfo.processInfo.environment["SPRECHFELD_NANO"] { return URL(fileURLWithPath: p) }
        return Models.folder("nano")
    }

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: modelDirectory.path) }

    @discardableResult
    func load() async throws -> CoherePipeline.LoadedModels {
        if let models { return models }
        if loading == nil {
            let d = Self.modelDirectory
            loading = Task {
                try await CoherePipeline.loadModels(
                    encoderDir: d, decoderDir: d, vocabDir: d, model: .transcribe2Nano,
                    computeUnits: .cpuAndNeuralEngine, wordTimestamps: false)
            }
        }
        do { models = try await loading!.value } catch { loading = nil; throw error }
        return models!
    }

    private var limited: (Scripts, CoherePipeline.LoadedModels)?
    /// The same models, held to the writing systems of the chosen languages.
    func models(for scripts: Scripts) async throws -> CoherePipeline.LoadedModels {
        let m = try await load()
        if let l = limited, l.0 == scripts { return l.1 }
        let new = CoherePipeline.LoadedModels(
            encoder: m.encoder, decoder: LimitedDecoder(m.decoder, blocked: scripts.blocked(in: m.vocabulary)), vocabulary: m.vocabulary, decoderVariant: m.decoderVariant,
            cacheLength: m.cacheLength, cacheDataType: m.cacheDataType, encoderComputeUnits: m.encoderComputeUnits,
            decoderComputeUnits: m.decoderComputeUnits, model: m.model, numDecoderLayers: m.numDecoderLayers,
            numKVHeads: m.numKVHeads, headDim: m.headDim, alignment: m.alignment, crossKV: m.crossKV)
        limited = (scripts, new)
        return new
    }

    struct Update { let commit: String; let tentative: String; var guess = ""; var complete = false }

    func nano(_ audio: [Float], language: String?, clean: Bool, scripts: Scripts?) async throws -> String {
        func read(_ m: CoherePipeline.LoadedModels, _ language: String?) async throws -> String {
            try await pipeline.transcribe(audio: audio, models: m, language: language.flatMap(CohereAsrConfig.Language.init(rawValue:)),
                                          transcriptMode: clean ? .clean : .verbatim).text
        }
        guard let scripts else { return try await read(load(), language) }
        return try await scripts.read(audio, language: language) { l, limited in
            do { return try await read(limited ? self.models(for: scripts) : self.load(), l) } catch is LimitedDecoder.OtherScript { return nil }
        }
    }

    /// Runs until `source` is finished and drained.
    func run(source: AudioBuffer16k, clean: Bool, useFull: Bool, allowed: [[Float]], others: [[Float]] = [], languages: Set<String> = [],
             playing: Bool? = false, microphone: String = "",
             onPause: (@Sendable (Double, String) -> Void)? = nil, onUpdate: @escaping @Sendable (Update) -> Void) async throws {
        let useFull = useFull && FullModel.isInstalled      // Nano takes over while the GPU model downloads
        if useFull { Task { try? await FullModel.shared.load() } }
        // One language is also named to the model, which helps it with short sentences.
        let language = languages.count == 1 ? languages.first : nil, scripts = Scripts(languages: languages)
        func read(_ audio: [Float]) async throws -> String {
            let text = try await recognise(audio)
            return await MainActor.run { Vocabulary.shared.correct(text, live: true) }
        }
        func recognise(_ audio: [Float]) async throws -> String {
            // Whichever model is ready first; a loaded full model gets a one second head start.
            var waited = 0
            while useFull, !FullModel.shared.isAvailable, !FullModel.shared.isReservedForFile, waited < 1000 || self.models == nil {
                if waited == 0, self.models == nil { Task { try? await self.load() } }
                if waited > 60_000 { break }
                try await Task.sleep(for: .milliseconds(50)); waited += 50
            }
            if useFull, FullModel.shared.isAvailable,
               let t = try? await FullModel.shared.transcribe(audio, language: language, clean: clean, scripts: scripts) {
                fullPasses += 1; return t
            }
            nanoPasses += 1
            return try await nano(audio, language: language, clean: clean, scripts: scripts)
        }
        fullPasses = 0; nanoPasses = 0; restedSeconds = 0; rescues = 0
        var gate = allowed.isEmpty ? nil : VoiceGate(allowed: allowed, others: others)
        var remnants = Remnants(microphone: microphone), sounds = playing ?? false, asked = Date.distantPast
        // The Neural Engine is about twice as fast, so it may look more often.
        let rate = 16000, step = useFull ? rate * 2 / 5 : rate / 4
        var committer = WordCommitter()
        var window: [Float] = []
        var seen = 0                      // samples in the window at the last pass
        var lastWords: [String] = []
        var unchanged = 0                 // samples since the words last changed
        var ear = Ear(), lastText = ""
        var held: [Float] = []            // the last second of a pause, in case speech follows
        var resting = false               // everything said is written
        var paused = 0                    // samples of the pause that were left out of the window
        var marks: [(at: Int, words: Int)] = []   // pauses in the window, and how many words were written before each
        var changedAt = 0, clearAtChange = 0  // where in the window the words last changed
        var loudBefore = 0, clearBefore = 0   // what was heard before this window began
        var written: [String] = []        // the last words before a stretch that is read again
        var flush = false                 // write everything said so far, then go on
        var lastGuess = ""
        var showsMark = false             // the speaker paused, so the end mark is shown until the sentence goes on
        var returnAt = Date?.none           // Return was pressed, but the last sound may still be on its way
        while true {
            if Task.isCancelled { return }
            var (fresh, finished, wanted) = source.take()
            if wanted, returnAt == nil { returnAt = Date() }
            if playing != false {
                if playing == nil, Date() > asked { sounds = Playback.isOn; asked = Date() + 0.5 }
                fresh = remnants.feed(fresh, playing: sounds, finished: finished || flush)
            }
            if gate != nil { fresh = await gate!.feed(fresh, finished: finished || flush) }
            // Nothing new to read in a pause: the models rest until something is audible again.
            let audible = ear.hears(fresh)
            if let onPause, ear.clear > 0 { onPause(Double(ear.hush) / Double(rate), lastText.last.map { ".!?…,:;".contains($0) ? String($0) : "" } ?? "") }
            // Return often comes with the last syllable, and the microphone hands its sound over a little late.
            if let t = returnAt, finished || ear.quiet >= rate * 3 / 10 || ear.hush >= rate * 7 / 10 || Date().timeIntervalSince(t) > (ear.quiet >= rate * 3 / 20 ? 0.12 : 0.45) { flush = true; returnAt = nil }
            if resting, !audible {
                held = (held + fresh).suffix(rate); restedSeconds += Double(fresh.count) / Double(rate)
                paused += fresh.count
                if !finished && !flush { try await Task.sleep(for: .milliseconds(60)); continue }
            } else {
                var missing = max(0, paused - held.count)
                window += held + fresh; held = []; resting = false; paused = 0
                // A pause for thought must not end the sentence. The models hear every pause as a short one, so they
                // decide by the words whether the sentence goes on. Nothing audible is cut.
                for gap in ear.gaps {
                    let end = window.count - gap.ago, start = end - (gap.length - missing), from = start + Ear.gap / 2, to = end - Ear.gap / 2
                    missing = 0
                    guard start > 0, to > from else { continue }
                    if committer.tentative.isEmpty, !lastWords.isEmpty, seen >= start { marks.append((from, committer.count)) }
                    window.removeSubrange(from..<to)
                    seen = seen > to ? seen - (to - from) : min(seen, from); changedAt = changedAt > to ? changedAt - (to - from) : min(changedAt, from)
                }
            }
            if returnAt != nil { try await Task.sleep(for: .milliseconds(15)); continue }
            if !finished && !flush {
                // The sentence is over as soon as it is quiet: it is read once more, right away, and when two readings agree, its last words are written.
                let end = window.count - ear.hush, whole = end > 0 && seen >= end + rate / 5
                // Words from noise alone have to last longer, so something must have been heard.
                if whole, unchanged > 0, ear.hush >= rate / 2, ear.clear - clearBefore >= rate / 5, !committer.tentative.isEmpty {
                    let commit = committer.update(lastText, settled: true, closing: false, final: false); showsMark = true; lastGuess = committer.openMark
                    onUpdate(Update(commit: commit, tentative: "", guess: committer.openMark))
                }
                if window.count - seen < step, whole && (unchanged > 0 || window.count - seen < rate / 8) || end <= 0 || ear.hush < rate / 5 {
                    try await Task.sleep(for: .milliseconds(20)); continue
                }
            }
            if window.count > rate * 20, let m = marks.first(where: { window.count - $0.at <= rate * 14 && seen - $0.at >= rate * 3 }) {
                // The window moves on to a later pause, but keeps the last sentences, so the next words fit to them.
                window.removeFirst(m.at); seen -= m.at; changedAt = max(0, changedAt - m.at)
                committer.forget(m.words)
                lastWords = Array(lastWords.dropFirst(m.words)); lastText = WordCommitter.words(lastText).dropFirst(m.words).joined(separator: " ")
                marks = marks.compactMap { $0.at > m.at ? ($0.at - m.at, $0.words - m.words) : nil }
            }
            // Never drop audio: a backlog (such as during model loading) is split into windows, but only after what has been read.
            var rest: [Float] = []
            let cap = rate * 33
            if window.count > cap {
                let cut = Self.quietest(window, from: min(max(rate * 24, seen), cap - 3200), to: cap)
                rest = Array(window[cut...]); window = Array(window[..<cut])
            }
            // From a breath, a click or the last trace of a word the models make "Thank you", "Okay" or some similar word.
            // Only once the voice is known: a very quiet microphone must not lose anything.
            let trace = clearBefore > rate && ear.clear - clearBefore < rate * 4 / 25 && ear.loud - loudBefore < rate * 4 / 5
            var text = resting ? lastText : trace || window.count < rate / 5 || lastWords.isEmpty && Self.isDigitalSilence(window) ? "" : WordCommitter.dropping(written, from: try await read(finished || flush ? Self.withPause(window, ear.hush) : window))
            // No end mark at the very end or in a pause: read once more with a longer pause, which mostly brings it out.
            let isPause = !resting && ear.hush >= rate / 2 && unchanged + window.count - seen >= rate * 4 / 5 && WordCommitter.words(text).map(WordCommitter.norm) == lastWords
            if finished || flush || isPause, rest.isEmpty, let c = text.last, c.isLetter || c.isNumber {
                let second = WordCommitter.dropping(written, from: try await read(window + (0..<rate).map { _ in Float.random(in: -0.0003...0.0003) }))
                if WordCommitter.words(second).map(WordCommitter.norm) == WordCommitter.words(text).map(WordCommitter.norm) { text = second }
            }
            var again: [String] = []
            let words = WordCommitter.words(text).map(WordCommitter.norm)
            if words != lastWords { changedAt = window.count; clearAtChange = ear.clear }
            // Speech is audible but no words come: the model skipped it, so that part is read again by itself.
            else if rest.isEmpty, !words.isEmpty, ear.clear - clearAtChange > rate * 8 / 5, changedAt < window.count {
                rest = Array(window[Self.wordStart(window, before: changedAt)...]); rescues += 1; again = words.suffix(8)
            }
            let lost = words.count + 1 < lastWords.count
            unchanged = words == lastWords ? unchanged + window.count - seen : 0
            let settled = unchanged >= rate * 4 / 5
            let long = window.count > rate * 28 && unchanged >= step
            // The next word may just be beginning. What is audible but not yet read moves on to the next window.
            if long, rest.isEmpty, !words.isEmpty, ear.hush < rate / 5, !(finished || flush) {
                rest = Array(window[Self.wordStart(window, before: changedAt)...]); again = words.suffix(8)
            }
            let forced = !rest.isEmpty
            let last = finished && !forced, complete = (finished || flush) && !forced
            lastWords = words; lastText = text; seen = window.count
            let closing = complete || forced || (long && !words.isEmpty)
            let commit = committer.update(text, settled: settled, closing: closing, final: complete)
            if settled, ear.hush >= rate / 2 { showsMark = true } else if !commit.isEmpty || !committer.tentative.isEmpty { showsMark = false }
            // Now and then the newest words are missing from a single reading. They only disappear when the next one confirms it.
            let guess = lost && commit.isEmpty && !closing ? lastGuess : showsMark ? committer.openMark : committer.guess
            lastGuess = guess
            onUpdate(Update(commit: commit, tentative: committer.tentative, guess: guess, complete: complete))
            if last { return }
            resting = settled && !words.isEmpty || words.isEmpty && ear.quiet > rate * 3 / 5
            if complete { flush = false }
            if closing {
                marks = []
                if resting, ear.hush >= rate / 5 { held = window.suffix(rate / 5) }
                written = again; window = rest; seen = 0; unchanged = 0; lastWords = []; lastText = ""; changedAt = 0; clearAtChange = ear.clear; loudBefore = ear.loud - rest.count; clearBefore = ear.clear - rest.count
                if !rest.isEmpty { resting = false }
            } else if words.isEmpty, window.count > rate * 3 {
                window = Array(window.suffix(rate)); seen = window.count; changedAt = min(changedAt, seen); marks = []
            }
        }
    }

    /// The models put the full stop once they hear that the sentence is over. Where the sound ends at once, a short pause is added.
    private static func withPause(_ x: [Float], _ hush: Int) -> [Float] {
        let n = 8000 - hush
        return n > 0 ? x + (0..<n).map { _ in Float.random(in: -0.0003...0.0003) } : x
    }

    /// Only true silence skips the model; anything a microphone could have picked up is read.
    private static func isDigitalSilence(_ x: [Float]) -> Bool { vDSP.maximumMagnitude(x) <= 0.0008 }

    /// A gap shortly before `at`. The last word was often recognized before it was over, so a second reading begins
    /// ahead of it: from the end of a word alone the models make another word.
    private static func wordStart(_ x: [Float], before at: Int) -> Int {
        let to = min(at, x.count) - 1600, from = max(0, to - 16000 * 7 / 5)
        return to - from < 3200 ? from : max(0, quietest(x, from: from, to: to))
    }

    private static func quietest(_ x: [Float], from: Int, to: Int) -> Int {
        let n = 1600
        var best = to, energy = Float.infinity
        for s in stride(from: from, to: to - n, by: n / 2) {
            let e = x[s..<(s + n)].reduce(0) { $0 + $1 * $1 }
            if e < energy { energy = e; best = s + n / 2 }
        }
        return best
    }
}

/// Tells a pause from sound, measured against the room's own noise. When in doubt, it hears something.
struct Ear {
    private var floor: Float = 0.0005, run = 0, rest: [Float] = []
    private(set) var loud = 0                 // samples of sound so far
    private(set) var quiet = 0                // samples since the last sound
    /// The same for sounds about as loud as the voice so far. Breaths, clicks and typing are mostly far below it.
    private(set) var clear = 0, hush = 0
    private var voice: Float = 0
    /// What is left of a pause, 0.3 s. Shorter runs sentences together, longer breaks them apart (measured in all 14 languages).
    static let gap = 4800
    /// Quiet stretches that ended in the latest sound: how long they were, and how many samples ago they ended.
    private(set) var gaps: [(length: Int, ago: Int)] = []
    mutating func hears(_ x: [Float]) -> Bool {
        rest += x; gaps = []
        var heard = false, i = 0
        while i + 320 <= rest.count {
            let level = rest.withUnsafeBufferPointer { vDSP.rootMeanSquare($0[i..<(i + 320)]) }; i += 320
            if level > max(0.0012, floor * 2.5) { run += 1 } else { run = 0 }
            if run == 2, quiet > Self.gap + 320 { gaps.append((quiet - 320, rest.count - i + 640)) }
            if run >= 2 { heard = true; quiet = 0; loud += 320 } else { quiet += 320 }
            if level > voice { voice += (level - voice) * 0.2 } else if run >= 2 { voice *= 0.9995 }
            if run >= 2, level > voice * 0.1 { clear += 320; hush = 0 } else { hush += 320 }
            floor = level < floor ? max(level, 0.0001) : min(floor * 1.002, level)
        }
        rest.removeFirst(i)
        return heard
    }
}

/// Thread-safe hand-over from the audio thread to the transcriber.
final class AudioBuffer16k: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var done = false, flush = false
    private var _level: Float = 0
    var level: Float { lock.withLock { _level } }
    func append(_ s: [Float]) {
        let rms = s.isEmpty ? 0 : vDSP.rootMeanSquare(s)
        lock.withLock { samples += s; memory? += s; _level = rms }
    }
    /// While it is still open whom this sound is for, a second copy is kept from the first moment on.
    private var memory: [Float]?
    func remember() { lock.withLock { memory = [] } }
    @discardableResult func forget() -> [Float] { lock.withLock { defer { memory = nil }; return memory ?? [] } }
    /// Sound from before this buffer was open.
    func begin(with s: [Float]) { lock.withLock { samples = s + samples } }
    func finish() { lock.withLock { done = true } }
    /// Asks for everything said so far to be written now.
    func requestFlush() { lock.withLock { flush = true } }
    func take() -> ([Float], Bool, Bool) { lock.withLock { defer { samples = []; flush = false }; return (samples, done, flush) } }
}
