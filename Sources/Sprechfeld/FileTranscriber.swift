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

    /// Any recording macOS can read, as 16 kHz mono.
    static func audio(_ file: URL) async throws -> [Float] {
        let w = try await wav(file)
        defer { try? FileManager.default.removeItem(at: w) }
        return try samples(w)
    }

    /// A temporary copy; the caller deletes it.
    static func wav(_ file: URL) async throws -> URL {
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("sprechfeld-\(UUID().uuidString).wav")
        do { try await convert(file, to: wav) } catch { try? FileManager.default.removeItem(at: wav); throw error }
        return wav
    }

    private static func convert(_ file: URL, to wav: URL) async throws {
        let p = Process()
        try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            p.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert")
            p.arguments = ["-f", "WAVE", "-d", "LEI16@16000", "-c", "1", file.path, wav.path]
            p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
            p.terminationHandler = {
                $0.terminationStatus == 0 ? c.resume() : c.resume(throwing: Failure(errorDescription: "macOS could not read \(file.lastPathComponent)."))
            }
            do { try p.run() } catch { c.resume(throwing: error) }
        } } onCancel: { if p.isRunning { p.terminate() } }
    }
}

/// Reads parts of a 16 kHz mono file, so even many hours need little memory.
final class LongAudio {
    static let section = 16000 * 600
    private let file: AVAudioFile
    var count: Int { Int(file.length) }
    init(_ url: URL) throws { file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false) }

    func read(_ r: Range<Int>) throws -> [Float] {
        guard !r.isEmpty, let b = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(r.count)) else { return [] }
        file.framePosition = AVAudioFramePosition(r.lowerBound)
        try file.read(into: b, frameCount: AVAudioFrameCount(r.count))
        return Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength)))
    }

    /// The quietest 0.3 s in the last minute of a section.
    func sectionEnd(from: Int) throws -> Int {
        guard count - from > Self.section + 16000 * 60 else { return count }
        let begin = from + Self.section - 16000 * 60, x = try read(begin..<(from + Self.section)), n = 4800
        var best = x.count, energy = Float.infinity
        for s in stride(from: 0, to: x.count - n, by: n / 3) {
            let e = x[s..<(s + n)].reduce(0) { $0 + $1 * $1 }
            if e < energy { energy = e; best = s + n / 2 }
        }
        return begin + best
    }
}
