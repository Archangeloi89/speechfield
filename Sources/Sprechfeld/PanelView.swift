import SwiftUI

/// The panel under the menu bar icon.
struct PanelView: View {
    @ObservedObject private var updater = Updater.shared
    @ObservedObject private var models = Models.shared
    @ObservedObject var c: Controller
    @ObservedObject private var voices = Voices.shared
    @ObservedObject private var recordings = Recordings.shared
    @ObservedObject private var thanks = Thanks.shared
    @ObservedObject private var access = AppAccess.shared
    var close: () -> Void
    @Environment(\.colorScheme) private var scheme
    private var tint: Color { scheme == .dark ? Color(red: 0.20, green: 0.56, blue: 0.56) : Color(red: 0.10, green: 0.42, blue: 0.43) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // At the top, as in Less Pull: one click installs it.
            if let r = updater.available {
                HStack {
                    Label(updater.status ?? (updater.waiting ? "Installs after this dictation" : "Build \(r.build) is available"), systemImage: "arrow.down.circle.fill").font(.callout)
                    Spacer()
                    if !updater.isWorking, !updater.waiting { Button("Install") { close(); updater.install() }.controlSize(.small) }
                }
            }
            if c.needsAccessibility { permission("Allow writing into other apps", "Accessibility") }
            if c.needsMicrophone { permission("Allow the microphone", "Microphone") }

            Button { close(); after { c.toggle() } } label: {
                HStack {
                    Image(systemName: c.dictating ? "stop.fill" : "mic.fill")
                    Text(c.dictating ? "Stop dictation" : "Start dictation").fontWeight(.semibold)
                    Spacer()
                    Text(c.shortcut.name).font(.callout).opacity(0.75).lineLimit(1)
                }
                .padding(.horizontal, 14).frame(height: 42).foregroundStyle(.white)
                .background(c.dictating ? Color.red : tint, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
            }.buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    engine("GPU", gpuDetail, "cpu.fill", full: true)
                        .help("Best accuracy, with about half as many mistakes when languages mix. Right-click to remove the model.")
                        .contextMenu { gpuMenu }
                    engine("Neural Engine", "Faster, low power", "leaf.fill", full: false)
                }
                if let s = models.status ?? (c.preparing ? "Preparing the speech model" : nil) {
                    HStack(spacing: 6) { ProgressView().controlSize(.mini); Text(s).monospacedDigit() }
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 10) {
                row("Microphone") {
                    Still(key: [c.microphoneUID, c.microphones.map { $0.uid + $0.name }.joined()]) { Picker("Microphone", selection: $c.microphoneUID) {
                        Text("System default").tag("")
                        Divider()
                        ForEach(c.microphones, id: \.uid) { Text($0.name).tag($0.uid) }
                        if !c.microphoneUID.isEmpty, !c.microphones.contains(where: { $0.uid == c.microphoneUID }) {
                            Text("Chosen microphone (not connected)").tag(c.microphoneUID)
                        }
                    } }.equatable()
                }
                row("I speak") {
                    Still(key: Languages.sorted(c.languages)) { Menu(Languages.summary(c.languages)) {
                        Toggle("Any language", isOn: Binding(get: { c.languages.isEmpty }, set: { if $0 { c.languages = [] } }))
                        Divider()
                        ForEach(Languages.sorted(Set(Languages.all)), id: \.self) { l in
                            Toggle(Languages.name(l), isOn: Binding(get: { c.languages.contains(l) }, set: { if $0 { c.languages.insert(l) } else { c.languages.remove(l) } }))
                        }
                    } }.equatable()
                }.help("Choose your languages, and unclear sounds no longer turn into Japanese or another script you don’t use. Speechfield still detects which of them you speak. With just one, short sentences are recognized more reliably.")
                row("Reduce noise and echo") {
                    Toggle("Reduce noise and echo", isOn: $c.cancelsPlayback).toggleStyle(.switch).controlSize(.mini).tint(tint)
                }.help("Reduces noise and what this Mac is playing through its sound output.")
                row("Only allowed voices") {
                    Toggle("Only allowed voices", isOn: Binding(get: { c.onlyAllowed && !voices.allowed.isEmpty }, set: { on in
                        c.onlyAllowed = on
                        if on, voices.allowed.isEmpty { close(); after { c.showVoices() } }
                    })).toggleStyle(.switch).controlSize(.mini).tint(tint)
                }.help("Leaves out everyone else. Choose who is allowed under Voices. The text appears a little later.")
                if c.onlyAllowed, !voices.allowed.isEmpty {
                    Text("Also keeps out music from other devices.\nText appears a little later.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(.top, -4)
                }
                row("Skip “um” and repeats") { Toggle("Skip “um” and repeats", isOn: $c.clean).toggleStyle(.switch).controlSize(.mini).tint(tint) }
                ForEach(c.refused, id: \.name) { Text("\($0.name) is used by another app").font(.caption).foregroundStyle(.orange) }
            }

            HStack(spacing: 8) {
                tool("History", "clock") { c.showHistory() }
                tool("Vocabulary", "character.book.closed") { c.showVocabulary() }
                tool("Voices", "person.wave.2") { c.showVoices() }
            }

            if !c.lastTranscript.isEmpty {
                Divider()
                HStack(alignment: .top) {
                    Text(c.lastTranscript).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: 8)
                    Button { c.copyLast(); close() } label: { Image(systemName: "doc.on.doc") }
                        .buttonStyle(.borderless).help("Copy last dictation").accessibilityLabel("Copy last dictation")
                }
            }

            Divider()
            HStack {
                Button { close(); after { c.chooseFile() } } label: {
                    Label(recordings.progress ?? "Transcribe recordings…", systemImage: "waveform").lineLimit(1).truncationMode(.middle)
                }.disabled(recordings.progress != nil)
                if recordings.progress != nil {
                    Button { recordings.stop() } label: { Image(systemName: "stop.circle") }.help("Stop transcribing").accessibilityLabel("Stop transcribing")
                }
                Spacer()
                Button { close(); thanks.support() } label: { Image(systemName: "heart") }.help("Support my work").accessibilityLabel("Support my work")
                Still(key: gearState) { Menu {
                    Section("Shortcuts") {
                        Menu(c.shortcut.name) {
                            Button("Change…") { close(); after { c.recordShortcut(main: true) } }
                            if c.shortcut != .optionSpace { Button("Reset to ⌥ Space") { c.setMain(.optionSpace) } }
                        }
                        ForEach(c.extras, id: \.name) { s in Menu(s.name) { Button("Remove") { c.remove(s) } } }
                        Button("Add shortcut…") { close(); after { c.recordShortcut() } }
                    }
                    Section("GPU model") { gpuMenu }
                    if !access.apps.isEmpty {
                        Section("May listen through Speechfield") {
                            ForEach(access.apps) { a in Toggle(a.name, isOn: Binding(get: { a.allowed }, set: { access.set(a.id, allowed: $0) })) }
                        }
                    }
                    Toggle("Glow on unfinished words", isOn: $c.glows)
                    Toggle("Open at login", isOn: $c.openAtLogin)
                    Section("Speechfield \(Updater.version), build \(Updater.build)") {
                        if let r = updater.available { Button("Install update (build \(r.build))") { close(); updater.install() }.disabled(updater.isWorking || updater.waiting) }
                        else { Button("Check for updates…") { close(); Task { await updater.check(manual: true) } }.disabled(updater.isWorking) }
                        Toggle("Update automatically", isOn: $updater.automatic)
                    }
                    Divider()
                    Button("Report a problem…") { close(); Report.open(useFull: c.useFull) }
                    Button("Support my work…") { close(); thanks.support() }
                    Divider()
                    Button("Quit Speechfield") { NSApp.terminate(nil) }
                } label: { Image(systemName: "gearshape") }
                    .menuIndicator(.hidden).fixedSize().accessibilityLabel("More") }.equatable()
            }.buttonStyle(.borderless).menuStyle(.borderlessButton)
            if thanks.isShown { ThanksCard(close: close) }
        }
        .padding(16).frame(width: 320)
    }

    /// Everything the gear menu shows.
    private var gearState: [String] {
        let on: [Bool] = [c.useFull, models.percent["full"] != nil, models.hasFull, c.canRemoveFull, c.glows, c.openAtLogin, updater.automatic, updater.isWorking, updater.waiting]
        let apps: [String] = access.apps.map { "\($0.id) \($0.name) \($0.allowed)" }
        let build: String = updater.available.map { String($0.build) } ?? ""
        return [c.shortcut.name, build, on.map { $0 ? "1" : "0" }.joined()] + c.extras.map(\.name) + apps
    }
    private var gpuDetail: String {
        if let p = models.percent["full"] { return "Downloading \(p)%" }
        return models.hasFull ? "Best accuracy" : "\(Models.fullSize) download"
    }
    @ViewBuilder private var gpuMenu: some View {
        if models.percent["full"] != nil { Button("Cancel download") { c.removeFull() }.disabled(!c.canRemoveFull) }
        else if models.hasFull { Button("Remove model (\(Models.fullSize))") { c.removeFull() }.disabled(!c.canRemoveFull) }
        else { Button("Download model (\(Models.fullSize))") { c.downloadFull() } }
    }

    private func after(_ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: f) }

    private func row<V: View>(_ title: String, @ViewBuilder _ control: () -> V) -> some View {
        HStack { Text(title).fixedSize().layoutPriority(1); Spacer(minLength: 12); control().labelsHidden().fixedSize(horizontal: false, vertical: true).frame(maxWidth: 170, alignment: .trailing) }
    }

    private func tool(_ title: String, _ icon: String, _ f: @escaping () -> Void) -> some View {
        Button { close(); after(f) } label: {
            VStack(spacing: 4) { Image(systemName: icon).frame(height: 16); Text(title).font(.caption) }
                .frame(maxWidth: .infinity).frame(height: 48)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func engine(_ title: String, _ detail: String, _ icon: String, full: Bool) -> some View {
        let on = c.useFull == full
        return Button { c.useFull = full } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(on ? tint : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fontWeight(on ? .semibold : .regular)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 46).frame(maxWidth: .infinity)
            .background(on ? tint.opacity(0.14) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(on ? tint : .clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func permission(_ text: String, _ pane: String) -> some View {
        HStack {
            Label(text, systemImage: "lock.open").font(.callout)
            Spacer()
            Button("Open Settings") { c.openPermission(pane); close() }.controlSize(.small)
        }
    }
}

/// A menu that is open flickers when it is drawn again. This one is only drawn again when what it shows has changed,
/// not with every step of a download.
struct Still<Content: View>: View, Equatable {
    let key: [String], content: () -> Content
    nonisolated static func == (a: Still, b: Still) -> Bool { a.key == b.key }
    init(key: [String], @ViewBuilder content: @escaping () -> Content) { self.key = key; self.content = content }
    var body: some View { let _ = StillCount.drawn += 1; content() }
}
/// For the test mode --redraws.
enum StillCount { nonisolated(unsafe) static var drawn = 0 }
