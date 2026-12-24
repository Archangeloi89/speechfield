import Foundation
import FluidAudio

/// Re-reads the current stretch of speech as it grows, with the full model on the GPU.
/// Nano on the Neural Engine steps in while the full model loads, is busy or fails.
actor LiveTranscriber {
    private var models: CoherePipeline.LoadedModels?
    private var loading: Task<CoherePipeline.LoadedModels, Error>?
    private let pipeline = CoherePipeline()
    private(set) var fullPasses = 0, nanoPasses = 0

    static var modelDirectory: URL {
        if let p = ProcessInfo.processInfo.environment["SPRECHFELD_NANO"] { return URL(fileURLWithPath: p) }
        return Bundle.main.resourceURL!.appendingPathComponent("nano")
    }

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

    struct Update { let commit: String; let tentative: String; var complete = false }

    /// Runs until `source` is finished and drained.
    func run(source: AudioBuffer16k, clean: Bool, useFull: Bool, me: [Float]?,
             onUpdate: @escaping @Sendable (Update) -> Void) async throws {
        if useFull { Task { try? await FullModel.shared.load() } }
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
               let t = try? await FullModel.shared.transcribe(audio, language: nil, clean: clean) {
                fullPasses += 1; return t
            }
            nanoPasses += 1
            return try await pipeline.transcribe(
                audio: audio, models: try await load(), language: nil,
                transcriptMode: clean ? .clean : .verbatim).text
        }
        fullPasses = 0; nanoPasses = 0
        var gate = me.map(VoiceGate.init(me:))
        // The Neural Engine is about twice as fast, so it may look more often.
        let rate = 16000, step = useFull ? rate * 2 / 5 : rate / 4
        var committer = WordCommitter()
        var window: [Float] = []
        var seen = 0                      // samples in the window at the last pass
        var lastWords: [String] = []
        var unchanged = 0                 // samples since the words last changed
        var flush = false                 // write everything said so far, then go on
        while true {
            var (fresh, finished, wanted) = source.take()
            if wanted { flush = true }
            if gate != nil { fresh = await gate!.feed(fresh, finished: finished || flush) }
            window += fresh
            if !finished && !flush && window.count - seen < step {
                try await Task.sleep(for: .milliseconds(40)); continue
            }
            // Never drop audio: a backlog (such as during model loading) is split into windows.
            var rest: [Float] = []
            let cap = rate * 33
            if window.count > cap {
                let cut = Self.quietest(window, from: rate * 24, to: cap)
                rest = Array(window[cut...]); window = Array(window[..<cut])
            }
            let forced = !rest.isEmpty
            let last = finished && !forced, complete = (finished || flush) && !forced
            let text = window.count < rate / 5 || lastWords.isEmpty && Self.isDigitalSilence(window) ? "" : try await read(window)
            let words = WordCommitter.words(text).map(WordCommitter.norm)
            unchanged = words == lastWords ? unchanged + window.count - seen : 0
            lastWords = words; seen = window.count
            let settled = unchanged >= rate * 4 / 5
            let long = window.count > rate * 20 && settled || window.count > rate * 26 && unchanged >= step
            let closing = complete || forced || (long && !words.isEmpty)
            let commit = committer.update(text, settled: settled, closing: closing, final: complete)
            onUpdate(Update(commit: commit, tentative: committer.tentative, complete: complete))
            if last { return }
            if complete { flush = false }
            if closing {
                window = rest; seen = 0; unchanged = 0; lastWords = []
            } else if words.isEmpty, window.count > rate * 3 {
                window = Array(window.suffix(rate)); seen = window.count
            }
        }
    }

    /// Only true silence skips the model; anything a microphone could have picked up is read.
    private static func isDigitalSilence(_ x: [Float]) -> Bool { !x.contains { abs($0) > 0.0008 } }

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

/// Thread-safe hand-over from the audio thread to the transcriber.
final class AudioBuffer16k: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [Float] = []
    private var done = false, flush = false
    private var _level: Float = 0
    var level: Float { lock.withLock { _level } }
    func append(_ s: [Float]) {
        let rms = s.isEmpty ? 0 : (s.reduce(0) { $0 + $1 * $1 } / Float(s.count)).squareRoot()
        lock.withLock { samples += s; _level = rms }
    }
    func finish() { lock.withLock { done = true } }
    /// Asks for everything said so far to be written now.
    func requestFlush() { lock.withLock { flush = true } }
    func take() -> ([Float], Bool, Bool) { lock.withLock { defer { samples = []; flush = false }; return (samples, done, flush) } }
}
