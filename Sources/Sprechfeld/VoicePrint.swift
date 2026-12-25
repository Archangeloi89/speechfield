import Accelerate
import CoreML
import FluidAudio
import Foundation

/// Speaker models on this Mac: voice fingerprints and "who spoke when".
actor VoicePrint {
    static let shared = VoicePrint()
    private var manager: OfflineDiarizerManager?
    private var loading: Task<OfflineDiarizerModels, Error>?

    static var directory: URL {
        if let p = ProcessInfo.processInfo.environment["SPRECHFELD_VOICES"] { return URL(fileURLWithPath: p) }
        return Models.folder("voices")
    }

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: directory.path) }

    func load() async throws { _ = try await ready() }

    private func ready() async throws -> OfflineDiarizerManager {
        if let manager { return manager }
        guard Self.isInstalled else { throw Models.Failure("The speaker model is still downloading.") }
        if loading == nil { loading = Task { try await OfflineDiarizerModels.load(from: Self.directory) } }
        let models: OfflineDiarizerModels
        do { models = try await loading!.value } catch { loading = nil; throw error }
        if let manager { return manager }
        let m = OfflineDiarizerManager(); m.initialize(models: models); manager = m
        return m
    }

    /// One unit-length fingerprint per span (seconds).
    func prints(_ audio: [Float], _ spans: [Range<TimeInterval>]) async throws -> [[Float]] {
        try await ready().embedSpans(audioSource: ArrayAudioSampleSource(samples: audio), spans: spans).map(Self.unit)
    }

    /// Looks twice as often as usual and keeps short answers, so quiet or brief speakers are not taken for someone else.
    func diarize(_ file: URL) async throws -> DiarizationResult {
        _ = try await ready()
        var c = OfflineDiarizerConfig()
        c.segmentation.stepRatio = 0.1; c.segmentation.batchSize = 8
        c.embedding.minActiveRatio = 0.05; c.embedding.minSegmentDurationSeconds = 0.2
        c.zeroVoteReembed.enabled = true
        let m = OfflineDiarizerManager(config: c); m.initialize(models: try await loading!.value)
        return try await m.process(file)
    }

    static func unit(_ v: [Float]) -> [Float] {
        let n = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return n > 0 ? v.map { $0 / n } : v
    }
    static func similarity(_ a: [Float], _ b: [Float]) -> Float { a.count == b.count ? vDSP.dot(a, b) : -1 }
    static func mean(_ v: [[Float]]) -> [Float] {
        guard var s = v.first else { return [] }
        for x in v.dropFirst() where x.count == s.count { for i in s.indices { s[i] += x[i] } }
        return unit(s)
    }
}
