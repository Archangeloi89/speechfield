import AVFoundation
import AppKit

/// Transcribes recordings, one or a whole folder, and works out who said what.
@MainActor final class Recordings: ObservableObject {
    static let shared = Recordings()
    struct Turn: Equatable { var speaker: String; var words: [SpokenWord]     // speaker: voice id or cluster id
        var start: Double { words.first?.start ?? 0 }
        var end: Double { words.last?.end ?? 0 }
        var text: String { words.map(\.text).joined(separator: " ") }
    }
    struct Unknown: Identifiable { let id: UUID; var label: String; var print: [Float]; var quote: String; var file: URL; var span: Range<Double> }
    private struct Document { let source: URL; let out: URL; let date: Date?; let length: Double; let turns: [Turn]; var written: String }

    @Published private(set) var progress: String?
    @Published private(set) var unknown: [Unknown] = []
    private var documents: [Document] = []
    private var labels: [String: String] = [:]
    private var stopped = false
    private var player: AVAudioPlayer?
    static let types: Set<String> = ["wav", "mp3", "m4a", "aac", "aif", "aiff", "flac", "caf", "m4b", "mp4", "ogg", "opus"]

    struct Outcome { var written: [URL] = []; var skipped = 0; var failures: [String] = [] }
    func stop() { stopped = true }

    /// Files and folders. A recording that already has "<name>.md" beside it is left alone when it comes from a folder.
    func run(_ urls: [URL], clean: Bool) async -> Outcome {
        var result = Outcome(), files: [URL] = []
        for u in urls {
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                let all = (FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])?.allObjects as? [URL]) ?? []
                for f in all.filter({ Self.types.contains($0.pathExtension.lowercased()) }).sorted(by: { $0.path.localizedStandardCompare($1.path) == .orderedAscending }) {
                    if FileManager.default.fileExists(atPath: f.deletingPathExtension().appendingPathExtension("md").path) { result.skipped += 1 } else { files.append(f) }
                }
            } else { files.append(u) }
        }
        unknown = []; documents = []; labels = [:]; stopped = false
        for (i, f) in files.enumerated() where !stopped {
            progress = files.count == 1 ? f.lastPathComponent : "\(i + 1) of \(files.count): \(f.lastPathComponent)"
            do { result.written.append(try await transcribe(f, clean: clean)) }
            catch { result.failures.append("\(f.lastPathComponent): \(error.localizedDescription)") }
        }
        progress = nil
        return result
    }

    private func transcribe(_ file: URL, clean: Bool) async throws -> URL {
        let wav = try await FileTranscriber.wav(file)
        defer { try? FileManager.default.removeItem(at: wav) }
        let audio = try LongAudio(wav), step = progress ?? file.lastPathComponent
        async let voices = try? VoicePrint.shared.diarize(wav)
        // Hours of audio go through in sections of about ten minutes, cut at the quietest moment.
        var words: [SpokenWord] = [], at = 0
        while at < audio.count {
            if stopped { throw FileTranscriber.Failure(errorDescription: "Stopped.") }
            if audio.count > LongAudio.section { progress = "\(Int(Double(at) / Double(audio.count) * 100))% of \(step)" }
            let end = try audio.sectionEnd(from: at), offset = Double(at) / 16000
            words += try await FullModel.shared.words(try audio.read(at..<end), clean: clean)
                .map { SpokenWord(text: $0.text, start: $0.start + offset, end: $0.end + offset) }
            at = end
        }
        guard !words.isEmpty else { throw FileTranscriber.Failure(errorDescription: "No speech was found.") }
        if audio.count > LongAudio.section { progress = "Telling voices apart in \(step)" }
        let found = await voices
        let segments = found?.segments.map { (id: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds)) } ?? []
        var turns = Self.turns(words, segments)

        // Put names on the voices, keeping unknown ones consistent across a whole folder.
        for id in Set(turns.map(\.speaker)) {
            let own = segments.filter { $0.id == id && $0.end - $0.start >= 1 }.sorted { $0.end - $0.start > $1.end - $1.start }.prefix(8)
            guard !own.isEmpty, let v = try? await Self.prints(audio, own.map { $0.start..<min($0.end, $0.start + 10) }) else { continue }
            let print = VoicePrint.mean(v)
            func best<T>(_ list: [T], _ of: (T) -> [Float]) -> T? {
                list.map { ($0, VoicePrint.similarity(of($0), print)) }.filter { $0.1 >= 0.5 }.max { $0.1 < $1.1 }?.0
            }
            let key: String
            if let k = best(Voices.shared.known, \.print) { key = k.id.uuidString; labels[key] = k.name }
            else if let u = best(unknown, \.print) { key = u.id.uuidString }
            else {
                let u = Unknown(id: UUID(), label: "Speaker \(unknown.count + 1)", print: print,
                                quote: turns.filter { $0.speaker == id }.max { $0.text.count < $1.text.count }?.text ?? "",
                                file: file, span: own.first!.start..<min(own.first!.end, own.first!.start + 6))
                unknown.append(u); key = u.id.uuidString; labels[key] = u.label
            }
            for i in turns.indices where turns[i].speaker == id { turns[i].speaker = key }
        }
        turns = Self.joined(turns).map { Turn(speaker: $0.speaker, words: Vocabulary.shared.correct($0.words)) }
        let out = Self.free(file)
        let date = try? file.resourceValues(forKeys: [.creationDateKey]).creationDate
        var d = Document(source: file, out: out, date: date, length: Double(audio.count) / 16000, turns: turns, written: "")
        d.written = markdown(d)
        try Data(d.written.utf8).write(to: out, options: .withoutOverwriting)
        documents.append(d)
        return out
    }

    private static func clock(_ t: Double) -> String {
        let s = Int(t)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }
    private func label(_ id: String) -> String { labels[id] ?? "Unknown speaker" }
    private func speakers(_ d: Document) -> [String] { d.turns.reduce(into: []) { if !$0.contains(label($1.speaker)) { $0.append(label($1.speaker)) } } }

    private func markdown(_ d: Document) -> String {
        let who = speakers(d)
        var s = "# \(d.source.deletingPathExtension().lastPathComponent)\n\n"
        if let t = d.date { s += "- Date: \(t.formatted(.iso8601.year().month().day().timeZone(separator: .omitted).dateSeparator(.dash)).prefix(10))\n" }
        s += "- Length: \(Self.clock(d.length))\n- Source: \(d.source.lastPathComponent)\n"
        if who.count > 1 { s += "- Speakers: \(who.joined(separator: ", "))\n" }
        return s + "\n" + d.turns.map { who.count > 1 ? "**\(label($0.speaker))** (\(Self.clock($0.start)))\n\n\($0.text)" : $0.text }.joined(separator: "\n\n") + "\n"
    }

    /// Learns the voice and puts the name into the transcripts just written, unless they were edited since.
    func name(_ u: Unknown, _ name: String) {
        Voices.shared.learn(name, u.print)
        unknown.removeAll { $0.id == u.id }
        labels[u.id.uuidString] = name
        for i in documents.indices where documents[i].turns.contains(where: { $0.speaker == u.id.uuidString }) {
            guard (try? String(contentsOf: documents[i].out, encoding: .utf8)) == documents[i].written else { continue }
            let text = markdown(documents[i])
            if (try? Data(text.utf8).write(to: documents[i].out, options: .atomic)) != nil { documents[i].written = text }
        }
    }

    func play(_ u: Unknown) {
        player = try? AVAudioPlayer(contentsOf: u.file)
        player?.currentTime = u.span.lowerBound; player?.play()
        let p = player
        DispatchQueue.main.asyncAfter(deadline: .now() + (u.span.upperBound - u.span.lowerBound)) { p?.stop() }
    }

    private static func prints(_ audio: LongAudio, _ spans: [Range<Double>]) async throws -> [[Float]] {
        var out: [[Float]] = []
        for s in spans {
            let piece = try audio.read(Int(s.lowerBound * 16000)..<min(audio.count, Int(s.upperBound * 16000)))
            out += try await VoicePrint.shared.prints(piece, [0..<(Double(piece.count) / 16000)])
        }
        return out
    }

    // MARK: Words and speakers

    nonisolated static func turns(_ words: [SpokenWord], _ segments: [(id: String, start: Double, end: Double)]) -> [Turn] {
        let sorted = segments.sorted { $0.start < $1.start }
        let longest = sorted.map { $0.end - $0.start }.max() ?? 0
        var first = 0
        var who = words.map { w -> String in
            // Segments that ended long before this word can never match again.
            while first + 1 < sorted.count, sorted[first + 1].start + longest < w.start - 5 { first += 1 }
            var best = "", score = -Double.infinity
            for s in sorted[min(first, sorted.count)...] {
                let fit = min(s.end, w.end) - max(s.start, w.start)      // negative: distance
                if fit > score { score = fit; best = s.id }
                if s.start > w.end + max(0, -score) { break }
            }
            return best
        }
        // A very short island inside another person's sentence is a boundary error, not a turn.
        var i = 0
        while i < who.count {
            var j = i; while j + 1 < who.count, who[j + 1] == who[i] { j += 1 }
            if i > 0, j + 1 < who.count, who[i - 1] == who[j + 1], words[j].end - words[i].start < 0.4,
               words[i].start - words[i - 1].end < 0.2, words[j + 1].start - words[j].end < 0.2 { for k in i...j { who[k] = who[i - 1] } }
            i = j + 1
        }
        return joined(zip(words, who).map { Turn(speaker: $1, words: [$0]) })
    }
    private nonisolated static func joined(_ t: [Turn]) -> [Turn] {
        t.reduce(into: []) { if $0.last?.speaker == $1.speaker { $0[$0.count - 1].words += $1.words } else { $0.append($1) } }
    }
    private static func free(_ file: URL) -> URL {
        let base = file.deletingPathExtension()
        var out = base.appendingPathExtension("md"), n = 2
        while FileManager.default.fileExists(atPath: out.path) {
            out = base.deletingLastPathComponent().appendingPathComponent("\(base.lastPathComponent) \(n).md"); n += 1
        }
        return out
    }
}
