import AVFoundation
import SwiftUI

struct Voice: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var print: [Float]
    var isMe = false
    var allowed: Bool?        // may dictate while “Only allowed speakers” is on
    var isAllowed: Bool { allowed ?? isMe }
}

/// The voices this Mac knows. Biometric data: a private local file, never synced.
@MainActor final class Voices: ObservableObject {
    static let shared = Voices()
    @Published private(set) var known: [Voice] = []
    private let file: URL = {
        if let p = ProcessInfo.processInfo.environment["SPRECHFELD_PROFILES"] { return URL(fileURLWithPath: p) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Speechfield/Voices.json")
    }()
    var me: Voice? { known.first(where: \.isMe) }
    var allowed: [Voice] { known.filter(\.isAllowed) }
    func allow(_ id: UUID, _ on: Bool) { if let i = known.firstIndex(where: { $0.id == id }) { known[i].allowed = on; save() } }

    private init() { if let d = try? Data(contentsOf: file) { known = (try? JSONDecoder().decode([Voice].self, from: d)) ?? [] } }

    func learnMe(_ print: [Float]) {
        if let i = known.firstIndex(where: \.isMe) { known[i].print = print } else { known.insert(Voice(name: "Me", print: print, isMe: true), at: 0) }
        save()
    }
    /// Naming a voice that already has this name makes the existing profile broader.
    func learn(_ name: String, _ print: [Float], allowed: Bool? = nil) {
        if let i = known.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            known[i].print = VoicePrint.mean([known[i].print, print]); if let allowed { known[i].allowed = allowed }
        } else { known.append(Voice(name: name, print: print, allowed: allowed)) }
        save()
    }
    func rename(_ id: UUID, _ name: String) { if let i = known.firstIndex(where: { $0.id == id }), !name.isEmpty { known[i].name = name; save() } }
    func remove(_ id: UUID) { known.removeAll { $0.id == id }; save() }

    private func save() {
        guard let d = try? JSONEncoder().encode(known) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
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
                if let person { Voices.shared.learn(person, mean, allowed: true) } else { Voices.shared.learnMe(mean) }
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
                Text("Allowed to dictate").fontWeight(.semibold)
                ScrollView {
                    ForEach(voices.known) { v in
                        HStack {
                            Toggle("Allow \(v.name) to dictate", isOn: Binding(get: { v.isAllowed }, set: { voices.allow(v.id, $0) })).labelsHidden().toggleStyle(.checkbox)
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
            Text("Voice profiles stay on this Mac. Ask friends before you save theirs.").font(.caption).foregroundStyle(.secondary)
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
