import AVFoundation
import SwiftUI

struct Voice: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var print: [Float]
    var isMe = false
    var allowed: Bool?        // may dictate while “Only allowed speakers” is on
    var more: [[Float]]?      // the same voice as other Macs and their microphones hear it
    var changed: Date?        // the newest change wins
    var removed: Bool?        // kept without the voice, so another Mac does not bring it back
    var isAllowed: Bool { allowed ?? isMe }
    var prints: [[Float]] { [print] + (more ?? []) }
    func similarity(_ v: [Float]) -> Float { prints.map { VoicePrint.similarity($0, v) }.max() ?? -1 }
}

/// The voices this user's Macs know. Biometric data: a private local file, shared only through the user's own iCloud Drive.
@MainActor final class Voices: ObservableObject {
    static let shared = Voices()
    @Published private(set) var known: [Voice] = []
    @Published private(set) var problem: String?
    @Published var syncs = UserDefaults.standard.object(forKey: "syncVoices") as? Bool ?? true { didSet { UserDefaults.standard.set(syncs, forKey: "syncVoices"); sync() } }
    private var all: [Voice] = [] { didSet { show() } }
    private func show() { known = all.filter { $0.removed != true }.sorted { $0.isMe != $1.isMe ? $0.isMe : $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
    private let file: URL = {
        if let p = ProcessInfo.processInfo.environment["SPRECHFELD_PROFILES"] { return URL(fileURLWithPath: p) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Speechfield/Voices.json")
    }()
    var me: Voice? { known.first(where: \.isMe) }
    var allowed: [Voice] { known.filter(\.isAllowed) }
    var others: [Voice] { known.filter { !$0.isAllowed } }
    func allow(_ id: UUID, _ on: Bool) { edit(id) { $0.allowed = on } }

    private init() { if let d = try? Data(contentsOf: file) { all = (try? JSONDecoder().decode([Voice].self, from: d)) ?? []; show() } }

    func learnMe(_ print: [Float]) {
        if let me { edit(me.id) { $0.print = print; $0.more = nil } } else { all.insert(Voice(name: "Me", print: print, isMe: true, changed: .now), at: 0); save() }
    }
    /// Naming a voice that already has this name makes the existing profile broader.
    func learn(_ name: String, _ print: [Float], allowed: Bool? = nil) {
        if let v = known.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            edit(v.id) { $0.print = VoicePrint.mean([$0.print, print]); if let allowed { $0.allowed = allowed } }
        } else { all.append(Voice(name: name, print: print, allowed: allowed, changed: .now)); save() }
    }
    func rename(_ id: UUID, _ name: String) { if !name.isEmpty { edit(id) { $0.name = name } } }
    func remove(_ id: UUID) { edit(id) { $0 = Voice(id: id, name: "", print: [], removed: true) } }

    private func edit(_ id: UUID, _ change: (inout Voice) -> Void) {
        guard let i = all.firstIndex(where: { $0.id == id }) else { return }
        change(&all[i]); all[i].changed = .now; save()
    }
    private func save() { store(); sync() }
    private func store() {
        guard let d = try? JSONEncoder().encode(all) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    // MARK: Other Macs

    private nonisolated static let disk = DispatchQueue(label: "sprechfeld.voices")
    nonisolated static var cloud: URL? {
        let e = ProcessInfo.processInfo.environment
        if let p = e["SPRECHFELD_SHARED_PROFILES"] { return URL(fileURLWithPath: p) }
        let d = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        return e["SPRECHFELD_PROFILES"] == nil && FileManager.default.fileExists(atPath: d.path) ? d.appendingPathComponent("Speechfield/Voices.json") : nil
    }

    /// Joins this Mac's voices with the shared ones, in both directions.
    func sync() {
        guard syncs, let url = Self.cloud else { problem = nil; return }
        let mine = all
        Self.disk.async {
            let shared = Self.read(url), joined = shared.map { Self.merge(mine, $0) }
            // A file that cannot be read is never overwritten.
            let ok = joined.map { $0 == shared! || Self.write($0, url) } ?? false
            DispatchQueue.main.async {
                self.problem = ok ? nil : "The voices in iCloud Drive could not be opened."
                guard self.syncs, let joined else { return }
                let now = Self.merge(self.all, joined)
                if now != self.all { self.all = now; self.store() }
            }
        }
    }

    /// Gives the same result on every Mac, whichever comes first.
    nonisolated static func merge(_ a: [Voice], _ b: [Voice]) -> [Voice] {
        func time(_ v: Voice) -> Date { v.changed ?? Date(timeIntervalSinceReferenceDate: 0) }
        var list: [Voice] = []
        for v in a + b {
            if let i = list.firstIndex(where: { $0.id == v.id }) { if time(v) > time(list[i]) { list[i] = v } } else { list.append(v) }
        }
        list.sort { $0.id.uuidString < $1.id.uuidString }
        // The same person saved on two Macs becomes one voice that knows both microphones.
        for i in list.indices where list[i].removed != true {
            for k in list.indices where k > i && list[k].removed != true
                && (list[i].isMe && list[k].isMe || list[i].name.localizedCaseInsensitiveCompare(list[k].name) == .orderedSame) {
                let x = list[i], y = list[k], at = max(time(x), time(y)).addingTimeInterval(1)
                list[i].more = Array((x.prints + y.prints.filter { !x.prints.contains($0) }).dropFirst())
                list[i].isMe = x.isMe || y.isMe
                // Whoever was left out on one Mac stays left out.
                list[i].allowed = x.allowed == false || y.allowed == false ? false : x.isAllowed || y.isAllowed ? true : nil
                list[i].changed = at
                list[k] = Voice(id: y.id, name: "", print: [], changed: at, removed: true)
            }
        }
        return list
    }

    /// nil: unreadable; empty: no file yet. Folds in what two Macs wrote at the same time.
    private nonisolated static func read(_ url: URL) -> [Voice]? {
        // iCloud may have moved the file off this Mac; a coordinated read brings it back.
        let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
        guard FileManager.default.fileExists(atPath: url.path) || FileManager.default.fileExists(atPath: placeholder.path) else { return [] }
        func voices(_ u: URL) -> [Voice]? { (try? Data(contentsOf: u)).flatMap { try? JSONDecoder().decode([Voice].self, from: $0) } }
        var list: [Voice]?, e: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &e) { list = voices($0) }
        if var l = list, let conflicts = NSFileVersion.unresolvedConflictVersionsOfItem(at: url), !conflicts.isEmpty {
            for v in conflicts { l = merge(l, voices(v.url) ?? []) }
            if write(l, url) { conflicts.forEach { $0.isResolved = true }; try? NSFileVersion.removeOtherVersionsOfItem(at: url) }
            list = l
        }
        return list
    }
    private nonisolated static func write(_ list: [Voice], _ url: URL) -> Bool {
        guard let d = try? JSONEncoder().encode(list) else { return false }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var ok = false, e: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &e) { u in
            ok = (try? d.write(to: u, options: .atomic)) != nil
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
        }
        return ok
    }
}

/// Records a voice once: the user's own, or that of someone else who may dictate.
@MainActor final class Enrollment: ObservableObject {
    @Published private(set) var seconds: Double?       // speech collected; nil when not recording
    @Published private(set) var problem: String?
    static let goal = 15.0
    private(set) static var isRecording = false
    private let microphone = Microphone()
    private var buffer = AudioBuffer16k()
    private var speech: [Float] = []
    private var timer: Timer?
    private(set) var person: String?

    func start(_ person: String? = nil, microphoneUID: String) {
        guard VoicePrint.isInstalled else { problem = "The speaker model is still downloading. Please try again in a moment."; return }
        self.person = person; problem = nil; speech = []; buffer = AudioBuffer16k()
        microphone.deviceUID = microphoneUID.isEmpty ? nil : microphoneUID
        do { try microphone.start(into: buffer) } catch { problem = error.localizedDescription; return }
        seconds = 0; Self.isRecording = true
        timer = .scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.collect() } }
    }
    func cancel() { timer?.invalidate(); microphone.stop(); if seconds != nil { Self.isRecording = false }; seconds = nil; speech = [] }

    private func collect() {
        let new = buffer.take().0
        for i in stride(from: 0, to: new.count, by: 1600) {
            let p = new[i..<min(i + 1600, new.count)]
            if (p.reduce(0) { $0 + $1 * $1 } / Float(p.count)).squareRoot() > 0.004 { speech += p }
        }
        seconds = Double(speech.count) / 16000
        guard seconds! >= Self.goal else { return }
        let audio = speech, person = person
        cancel()
        Task {
            do {
                let v = try await VoicePrint.shared.prints(audio, (0..<5).map { Double($0) * 3..<Double($0) * 3 + 3 })
                let mean = VoicePrint.mean(v)
                // Every part has to sound like the same person.
                guard v.allSatisfy({ VoicePrint.similarity($0, mean) > 0.6 }) else { problem = "Something else was audible. Please try again in a quiet moment."; return }
                if let person { Voices.shared.learn(person, mean, allowed: Voices.shared.allowed.isEmpty ? true : nil) } else { Voices.shared.learnMe(mean) }
            } catch { problem = error.localizedDescription }
        }
    }
}

struct VoicesView: View {
    @ObservedObject var c: Controller
    @ObservedObject var voices = Voices.shared
    @ObservedObject var jobs = Recordings.shared
    @StateObject private var enrollment = Enrollment()
    @State private var names: [UUID: String] = [:]
    @State private var newcomer = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let s = enrollment.seconds {
                VStack(alignment: .leading, spacing: 8) {
                    Text(enrollment.person.map { "\($0), please read this aloud in your normal voice" } ?? "Read this aloud in your normal voice").fontWeight(.semibold)
                    Text("Heute ist ein guter Tag, um etwas Neues auszuprobieren. I often switch between German and English, manchmal mitten im Satz. Der Zug fährt um halb acht, and I still need to pack my bag. Danach trinke ich einen Kaffee und schreibe die ersten Zeilen.")
                        .font(.title3).fixedSize(horizontal: false, vertical: true)
                    HStack { ProgressView(value: min(s, Enrollment.goal), total: Enrollment.goal); Button("Cancel") { enrollment.cancel() } }
                }
            } else {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(voices.me == nil ? "Teach Speechfield your voice" : "Your voice is saved").fontWeight(.semibold)
                        Text(enrollment.problem ?? "Takes 15 seconds. Needed for “Only allowed speakers”.").font(.callout).foregroundStyle(enrollment.problem == nil ? Color.secondary : .orange)
                    }
                    Spacer()
                    Button(voices.me == nil ? "Record" : "Record again") { enrollment.start(microphoneUID: c.microphoneUID) }.disabled(c.dictating)
                }
            }
            if !jobs.unknown.isEmpty {
                Divider()
                Text("New voices in your recordings").fontWeight(.semibold)
                ForEach(jobs.unknown) { u in
                    HStack {
                        Button { jobs.play(u) } label: { Image(systemName: "play.circle.fill").font(.title2) }
                            .buttonStyle(.borderless).accessibilityLabel("Play \(u.label)")
                        VStack(alignment: .leading, spacing: 1) { Text(u.label); Text(u.quote).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        Spacer()
                        TextField("Name", text: Binding(get: { names[u.id] ?? "" }, set: { names[u.id] = $0 })).textFieldStyle(.roundedBorder).frame(width: 130)
                            .onSubmit { name(u) }
                        Button("Save") { name(u) }.disabled((names[u.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            Divider()
            if voices.known.isEmpty {
                Text("Voices you save appear here").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack {
                    Text("Allowed to dictate").fontWeight(.semibold)
                    Spacer()
                    Toggle("Only allowed speakers", isOn: $c.onlyAllowed).toggleStyle(.switch).controlSize(.mini).disabled(voices.allowed.isEmpty)
                }
                ScrollView {
                    ForEach(voices.known) { v in
                        HStack {
                            Toggle("Allow \(v.name) to dictate", isOn: Binding(get: { v.isAllowed }, set: { voices.allow(v.id, $0); if !$0, !voices.allowed.isEmpty { c.onlyAllowed = true } })).labelsHidden().toggleStyle(.checkbox)
                            Image(systemName: v.isMe ? "person.crop.circle.fill" : "person.crop.circle").foregroundStyle(.secondary)
                            TextField("Name", text: Binding(get: { v.name }, set: { voices.rename(v.id, $0) })).textFieldStyle(.plain)
                            Button { voices.remove(v.id) } label: { Image(systemName: "trash") }.buttonStyle(.borderless).accessibilityLabel("Forget \(v.name)")
                        }.padding(.vertical, 4)
                    }
                }
            }
            HStack {
                TextField("Name of another person", text: $newcomer).textFieldStyle(.roundedBorder).onSubmit(add)
                Button("Record voice", action: add).disabled(c.dictating || enrollment.seconds != nil || newcomer.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Toggle("Sync voices with my other Macs", isOn: $voices.syncs)
            Text(voices.problem ?? (voices.syncs && Voices.cloud == nil ? "Turn on iCloud Drive to sync." : (voices.syncs ? "They go through your own iCloud Drive." : "They stay on this Mac.") + " Ask friends before you save theirs."))
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(18).frame(minWidth: 480, minHeight: 400).onDisappear { enrollment.cancel() }
    }
    private func add() {
        let n = newcomer.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !c.dictating, enrollment.seconds == nil else { return }
        enrollment.start(n, microphoneUID: c.microphoneUID); newcomer = ""
    }
    private func name(_ u: Recordings.Unknown) {
        let n = (names[u.id] ?? "").trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { jobs.name(u, n) }
    }
}
