import CTranscribe
import Foundation
import TranscribeCpp

struct SpokenWord: Sendable, Equatable { var text: String; var start: Double; var end: Double }

/// Cohere Transcribe 2.0 (2B, 4-bit) on the GPU. The weights stay memory-mapped, so macOS
/// can take the memory back at any time and reloading is quick.
final class FullModel: @unchecked Sendable {
    static let shared = FullModel()
    private let queue = DispatchQueue(label: "sprechfeld.full", qos: .userInitiated)
    private let lock = NSLock()
    private var session: Session?            // queue
    private var _ready = false, _reserved = false
    private var lastUse = Date()
    /// Loaded and not occupied by a recording.
    var isAvailable: Bool { lock.withLock { _ready && !_reserved } }
    var isReservedForFile: Bool { lock.withLock { _reserved } }

    static var file: URL {
        if let p = ProcessInfo.processInfo.environment["SPRECHFELD_FULL"] { return URL(fileURLWithPath: p) }
        return Models.folder("full").appendingPathComponent("cohere-transcribe-2.0-Q4_K_M.gguf")
    }

    static var isInstalled: Bool { FileManager.default.fileExists(atPath: file.path) }

    private func loaded() throws -> Session {
        if let session { return session }
        guard Self.isInstalled else { throw Models.Failure("The GPU model is still downloading.") }
        Transcribe.disableLogging()
        let s = try Model(path: Self.file.path, options: ModelOptions(backend: .metal)).session()
        // The first pass prepares the GPU; do it before any speech needs it.
        _ = try s.run([Float](repeating: 0, count: 16000), options: RunOptions(timestamps: .none))
        session = s
        lock.withLock { _ready = true }
        return s
    }

    private func perform<T>(_ body: @escaping (Session) throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            queue.async {
                c.resume(with: Result { try body(self.loaded()) })
                self.lock.withLock { self.lastUse = Date() }
            }
        }
    }

    private var limits: (Scripts, [Int32])?      // queue
    private func limit(to scripts: Scripts?) {
        guard let scripts else { return speechfield_block_tokens(nil, 0, 0) }
        if limits?.0 != scripts { limits = (scripts, scripts.blocked(in: Models.vocabulary)) }
        speechfield_block_tokens(limits!.1, Int32(limits!.1.count), Scripts.gap)
    }

    func load() async throws { try await perform { _ in } }

    func transcribe(_ audio: [Float], language: String?, clean: Bool, scripts: Scripts? = nil) async throws -> String {
        func read(_ language: String?, _ scripts: Scripts?) async throws -> String? {
            try await perform {
                self.limit(to: scripts); defer { self.limit(to: nil) }
                let text = try $0.run(audio, options: RunOptions(timestamps: .none, transcriptStyle: clean ? .clean : .verbatim, language: language)).text
                return speechfield_block_hit() ? nil : text
            }
        }
        guard let scripts else { return try await read(language, nil) ?? "" }
        return try await scripts.read(audio, language: language) { try await read($0, $1 ? scripts : nil) }
    }

    /// A whole recording, word by word. Live dictation uses Nano while this runs.
    func words(_ audio: [Float], clean: Bool) async throws -> [SpokenWord] {
        lock.withLock { _reserved = true }
        defer { lock.withLock { _reserved = false } }
        let stop = CancellationToken()
        return try await withTaskCancellationHandler { try await perform { model in
            model.setCancellationToken(stop); defer { model.clearCancellationToken() }
            return try model.run(audio, options: RunOptions(timestamps: .word, transcriptStyle: clean ? .clean : .verbatim)).words
                .map { SpokenWord(text: $0.text.trimmingCharacters(in: .whitespaces), start: Double($0.t0Ms) / 1000, end: Double($0.t1Ms) / 1000) }
        } } onCancel: { stop.cancel() }
    }

    /// The GPU runtime aborts at exit unless its model is released first.
    func shutDown() { queue.sync { self.session = nil; self.lock.withLock { self._ready = false } } }

    func unloadIfIdle(for seconds: TimeInterval) {
        queue.async {
            guard self.lock.withLock({ Date().timeIntervalSince(self.lastUse) > seconds && !self._reserved }) else { return }
            self.lock.withLock { self._ready = false }
            self.session = nil
        }
    }
}
