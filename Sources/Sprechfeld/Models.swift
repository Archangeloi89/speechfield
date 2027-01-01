import CryptoKit
import Foundation

/// The speech models. They come straight from Hugging Face on first launch, in exactly the version this build was
/// tested with (Resources/models.json), and every file is checked before use. An interrupted download resumes.
@MainActor final class Models: ObservableObject {
    static let shared = Models()
    struct List: Decodable { var parts: [Part] }
    struct Part: Decodable, Sendable {
        struct File: Decodable, Sendable { var from: String, to: String, size: Int64, sha256: String }
        var name: String, repo: String, revision: String, files: [File], texts: [String: String]
        /// Named after its contents, so an update downloads only what really changed.
        var folder: URL {
            let id = SHA256.hash(data: Data(files.map { $0.to + $0.sha256 }.joined().utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
            return Models.root.appendingPathComponent("\(name)-\(id)")
        }
        var size: Int64 { files.reduce(0) { $0 + $1.size } }
        var isInstalled: Bool { FileManager.default.fileExists(atPath: folder.path) }
    }
    struct Failure: LocalizedError { var errorDescription: String?; init(_ s: String) { errorDescription = s } }

    /// What is being downloaded, or why it is not going on, per model.
    @Published private var states: [String: String] = [:]
    @Published private(set) var percent: [String: Int] = [:]
    var status: String? { Self.list.lazy.compactMap { self.states[$0.name] }.first }
    @Published private(set) var hasFull = Models.isInstalled("full")
    /// The GPU model is optional; this is true from the moment someone asks for it.
    private(set) var wantsFull = UserDefaults.standard.bool(forKey: "wantsFull") { didSet { UserDefaults.standard.set(wantsFull, forKey: "wantsFull") } }
    private var fullTask: Task<Void, Never>?
    var isLoadingFull: Bool { fullTask != nil }
    static let fullSize = part("full").size.formatted(.byteCount(style: .file))

    nonisolated static let root = ProcessInfo.processInfo.environment["SPRECHFELD_MODELS"].map { URL(fileURLWithPath: $0) }
        ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Speechfield/Models")
    nonisolated private static let source = ProcessInfo.processInfo.environment["SPRECHFELD_SOURCE"] ?? "https://huggingface.co"
    nonisolated static let list: [Part] = read(Bundle.main.resourceURL!) ?? read(URL(fileURLWithPath: "Resources")) ?? []
    nonisolated static func read(_ resources: URL) -> [Part]? {
        (try? Data(contentsOf: resources.appendingPathComponent("models.json"))).flatMap { try? JSONDecoder().decode(List.self, from: $0) }?.parts
    }
    nonisolated static func part(_ name: String) -> Part { list.first { $0.name == name }! }
    nonisolated static func folder(_ name: String) -> URL { part(name).folder }
    /// The pieces of text both speech models write with, by number.
    nonisolated static var vocabulary: [Int: String] {
        let v = (try? Data(contentsOf: LiveTranscriber.modelDirectory.appendingPathComponent("vocab.json"))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        return Dictionary(uniqueKeysWithValues: v.compactMap { k, t in Int(k).map { ($0, t) } })
    }
    nonisolated static func isInstalled(_ name: String) -> Bool { part(name).isInstalled }

    /// Returns once the part is on this Mac. Without internet or disk space it keeps trying.
    func get(_ name: String) async {
        let part = Self.part(name)
        var pause = 5.0
        while !part.isInstalled {
            // The GPU button shows its own progress.
            do { try await Self.fetch(part) { p in self.progress(part, p) } }
            catch {
                if Task.isCancelled { break }
                states[name] = (error as? Failure)?.errorDescription ?? "Waiting for the internet to download the speech model"
                Updater.log("models: \(error.localizedDescription)")
                try? await Task.sleep(for: .seconds(pause)); pause = min(pause * 2, 60)
            }
        }
        states[name] = nil; percent[name] = nil
    }

    /// The panel redraws with every change, so the same number is not announced twice.
    func progress(_ part: Part, _ p: Int) {
        guard percent[part.name] != p else { return }
        percent[part.name] = p; if part.name != "full" { states[part.name] = Self.text(part, p) }
    }

    /// Downloads the GPU model if it is missing. Everyone who asks waits for the same download. False: it was cancelled.
    @discardableResult func getFull() async -> Bool {
        wantsFull = true
        if !hasFull {
            let t = fullTask ?? Task { await get("full") }
            fullTask = t; percent["full"] = percent["full"] ?? 0
            await t.value
            if fullTask == t { fullTask = nil; percent["full"] = nil }
            hasFull = Self.isInstalled("full")
        }
        return hasFull
    }
    /// Cancels the download or removes the installed model. The caller has released it.
    func removeFull() async {
        wantsFull = false
        if let t = fullTask { t.cancel(); await t.value; fullTask = nil }
        let f = Self.folder("full")
        for u in [f, f.appendingPathExtension("download")] { try? FileManager.default.removeItem(at: u) }
        states["full"] = nil; percent["full"] = nil; hasFull = Self.isInstalled("full")
    }
    nonisolated static func text(_ part: Part, _ percent: Int) -> String {
        "Downloading the \(part.name == "full" ? "GPU model" : part.name == "voices" ? "voice model" : "speech model"): \(percent)% of \(part.size.formatted(.byteCount(style: .file)))"
    }
    /// What an update has to bring along: the GPU model only where it is in use.
    nonisolated static func needed(_ parts: [Part]) -> [Part] {
        parts.filter { !$0.isInstalled && ($0.name != "full" || isInstalled("full") || UserDefaults.standard.bool(forKey: "wantsFull")) }
    }

    /// Removes models that this build no longer uses.
    func clearUp() {
        let used = Set(Self.list.map(\.folder.lastPathComponent).flatMap { [$0, $0 + ".download"] }), fm = FileManager.default
        for f in (try? fm.contentsOfDirectory(at: Self.root, includingPropertiesForKeys: nil)) ?? [] where !used.contains(f.lastPathComponent) { try? fm.removeItem(at: f) }
    }

    nonisolated static func fetch(_ part: Part, _ say: @escaping @MainActor (Int) -> Void) async throws {
        let fm = FileManager.default, work = part.folder.appendingPathExtension("download")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        var skip = URLResourceValues(); skip.isExcludedFromBackup = true
        var r = root; try? r.setResourceValues(skip)
        func size(_ u: URL) -> Int64 { ((try? fm.attributesOfItem(atPath: u.path))?[.size] as? Int64) ?? 0 }
        func place(_ f: Part.File) -> URL { work.appendingPathComponent(f.to) }
        func partial(_ f: Part.File) -> URL { place(f).appendingPathExtension("part") }

        var done = part.files.reduce(Int64(0)) { $0 + (fm.fileExists(atPath: place($1).path) ? $1.size : size(partial($1))) }
        let free = try work.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage ?? .max
        guard free > part.size - done + 500_000_000 else {
            throw Failure("The speech model needs \((part.size - done + 500_000_000).formatted(.byteCount(style: .file))) of free disk space")
        }
        let total = part.size
        for f in part.files where !fm.fileExists(atPath: place(f).path) {
            let file = partial(f), before = done - size(file)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if size(file) < f.size {
                let path = "\(part.repo)/resolve/\(part.revision)/\(f.from)".addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!
                try await Transfer(to: file, limit: f.size) { n in
                    let p = Int(Double(before + n) / Double(total) * 100)
                    Task { @MainActor in say(p) }
                }.run(URL(string: "\(source)/\(path)")!)
            }
            guard size(file) == f.size, try Updater.sha256(file) == f.sha256 else {
                try? fm.removeItem(at: file); throw Failure("The speech model arrived damaged and is downloaded again")
            }
            try fm.moveItem(at: file, to: place(f)); done = before + f.size
        }
        for (name, text) in part.texts { try Data(text.utf8).write(to: work.appendingPathComponent(name)) }
        try fm.moveItem(at: work, to: part.folder)
    }
}

/// One file, appended to what an earlier attempt left behind.
private final class Transfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let file: URL, limit: Int64, progress: @Sendable (Int64) -> Void
    private var handle: FileHandle?, count: Int64 = 0, told = Date.distantPast, problem: Error?
    private var result: CheckedContinuation<Void, Error>?

    init(to file: URL, limit: Int64, progress: @escaping @Sendable (Int64) -> Void) { self.file = file; self.limit = limit; self.progress = progress }

    func run(_ url: URL) async throws {
        if !FileManager.default.fileExists(atPath: file.path) { FileManager.default.createFile(atPath: file.path, contents: nil) }
        let h = try FileHandle(forWritingTo: file); handle = h; count = Int64(try h.seekToEnd())
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 30; c.httpAdditionalHeaders = ["User-Agent": "Speechfield", "Accept-Encoding": "identity"]
        let session = URLSession(configuration: c, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate(); try? h.close() }
        var r = URLRequest(url: url)
        if count > 0 { r.setValue("bytes=\(count)-", forHTTPHeaderField: "Range") }
        let task = session.dataTask(with: r)
        try await withTaskCancellationHandler { try await withCheckedThrowingContinuation { result = $0; task.resume() } } onCancel: { task.cancel() }
    }

    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive r: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        let code = (r as? HTTPURLResponse)?.statusCode ?? 0
        do {
            switch code {
            case 206: break
            case 200: try handle?.truncate(atOffset: 0); count = 0        // the server starts over
            default:
                if code == 416 { try handle?.truncate(atOffset: 0) }
                throw Models.Failure("Hugging Face does not deliver the speech model right now (\(code))")
            }
            completionHandler(.allow)
        } catch { problem = error; completionHandler(.cancel) }
    }
    func urlSession(_ s: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        do {
            guard count + Int64(data.count) <= limit else { throw Models.Failure("The speech model arrived damaged and is downloaded again") }
            try handle?.write(contentsOf: data); count += Int64(data.count)
            if Date().timeIntervalSince(told) > 0.5 { told = Date(); progress(count) }
        } catch { problem = error; dataTask.cancel() }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let e = problem ?? error { result?.resume(throwing: e) } else { result?.resume() }
        result = nil
    }
}
