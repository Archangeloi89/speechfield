import AppKit
import SwiftUI

/// Past dictations, kept only on this Mac and saved while the user is still speaking.
@MainActor final class History: ObservableObject {
    struct Entry: Codable, Identifiable, Equatable { var id = UUID(); var date = Date(); var app: String; var text: String }
    static let shared = History()
    @Published private(set) var entries: [Entry] = []      // newest first
    private static let limit = 2000
    private static let disk = DispatchQueue(label: "sprechfeld.history")
    private let file: URL = {
        if let p = ProcessInfo.processInfo.environment["SPRECHFELD_HISTORY"] { return URL(fileURLWithPath: p) }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Speechfield/History.json")
    }()

    private init() {
        guard let d = try? Data(contentsOf: file) else { return }
        if let e = try? JSONDecoder().decode([Entry].self, from: d) { entries = e } else {
            // Unreadable: keep the old file aside instead of overwriting it.
            try? FileManager.default.moveItem(at: file, to: file.deletingPathExtension().appendingPathExtension("damaged-\(Int(Date().timeIntervalSince1970)).json"))
        }
    }

    func record(_ id: UUID, app: String?, text: String) {
        guard !text.isEmpty else { return }
        if let i = entries.firstIndex(where: { $0.id == id }) {
            entries[i].text = text; if let app { entries[i].app = app }
        } else { entries.insert(Entry(id: id, app: app ?? "", text: text), at: 0) }
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
        saveSoon()
    }
    func remove(_ id: UUID) { entries.removeAll { $0.id == id }; save() }
    func removeAll() { entries = []; save() }

    func matching(_ query: String) -> [Entry] {
        let words = query.split(separator: " ")
        return words.isEmpty ? entries : entries.filter { e in words.allSatisfy { e.text.localizedStandardContains($0) || e.app.localizedStandardContains($0) } }
    }

    private var due: DispatchWorkItem?
    /// While someone speaks the text changes several times a second, so the file follows every two seconds.
    private func saveSoon() {
        guard due == nil else { return }
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.save() } }
        due = w; DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: w)
    }
    private func save() {
        due?.cancel(); due = nil
        let snapshot = entries, file = file
        Self.disk.async {
            guard let d = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: file, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }
    func flush() { if due != nil { save() }; Self.disk.sync {} }
}

struct HistoryView: View {
    @ObservedObject var h = History.shared
    @State private var query = ""
    @State private var copied: UUID?
    @State private var confirming = false
    @FocusState private var searching: Bool

    var body: some View {
        let found = h.matching(query)
        VStack(alignment: .leading, spacing: 12) {
            TextField("Search your dictations", text: $query).textFieldStyle(.roundedBorder).focused($searching)
            if found.isEmpty {
                Text(h.entries.isEmpty ? "Your dictations will appear here" : "Nothing found for “\(query)”")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(found) { e in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(e.text).lineLimit(4).textSelection(.enabled)
                            Text(e.date.formatted(date: .abbreviated, time: .shortened) + (e.app.isEmpty ? "" : " in \(e.app)"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Button {
                            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(e.text, forType: .string); copied = e.id
                        } label: { Image(systemName: copied == e.id ? "checkmark" : "doc.on.doc") }.help("Copy").accessibilityLabel("Copy")
                        Button { h.remove(e.id) } label: { Image(systemName: "trash") }.help("Delete").accessibilityLabel("Delete")
                    }.buttonStyle(.borderless).padding(.vertical, 4)
                }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius: 8))
            }
            HStack {
                Text("Stored only on this Mac").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Delete all…") { confirming = true }.controlSize(.small).disabled(h.entries.isEmpty)
            }
        }
        .padding(18).frame(minWidth: 460, minHeight: 380).onAppear { searching = true }
        .confirmationDialog("Delete all dictations?", isPresented: $confirming) {
            Button("Delete all", role: .destructive) { h.removeAll() }
        } message: { Text("This cannot be undone.") }
    }
}
