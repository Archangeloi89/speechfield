import AVFoundation

enum FileTranscriber {
    struct Failure: LocalizedError { let errorDescription: String? }

    static func samples(_ url: URL) throws -> [Float] {
        let f = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard f.length > 0, let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))
        else { throw Failure(errorDescription: "This recording is empty.") }
        try f.read(into: b)
        return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
    }

    /// Writes "<name>.txt" beside the recording, never replacing an existing file.
    static func transcribe(_ file: URL, clean: Bool) async throws -> URL {
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("sprechfeld-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        try await convert(file, to: wav)
        let text = try await FullModel.shared.transcribeFile(try samples(wav), language: nil, clean: clean)
        guard !text.isEmpty else { throw Failure(errorDescription: "No speech was found in \(file.lastPathComponent).") }
        let corrected = await MainActor.run { Vocabulary.shared.correct(text) }
        let base = file.deletingPathExtension()
        var out = base.appendingPathExtension("txt"), n = 2
        while FileManager.default.fileExists(atPath: out.path) {
            out = base.deletingLastPathComponent().appendingPathComponent("\(base.lastPathComponent) \(n).txt"); n += 1
        }
        try Data((corrected + "\n").utf8).write(to: out, options: .withoutOverwriting)
        return out
    }

    private static func convert(_ file: URL, to wav: URL) async throws {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
            p.arguments = ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", file.path, wav.path]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            p.terminationHandler = {
                $0.terminationStatus == 0 ? c.resume() : c.resume(throwing: Failure(errorDescription: "macOS could not read \(file.lastPathComponent)."))
            }
            do { try p.run() } catch { c.resume(throwing: error) }
        }
    }
}
