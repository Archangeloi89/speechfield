import SwiftUI

/// The panel under the menu bar icon.
struct PanelView: View {
    @ObservedObject var c: Controller
    var close: () -> Void
    @Environment(\.colorScheme) private var scheme
    private var tint: Color { scheme == .dark ? Color(red: 0.20, green: 0.56, blue: 0.56) : Color(red: 0.10, green: 0.42, blue: 0.43) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if c.needsAccessibility { permission("Allow writing into other apps", "Accessibility") }
            if c.needsMicrophone { permission("Allow the microphone", "Microphone") }

            Button { close(); after { c.toggle() } } label: {
                HStack {
                    Image(systemName: c.dictating ? "stop.fill" : "mic.fill")
                    Text(c.dictating ? "Stop dictation" : "Start dictation").fontWeight(.semibold)
                    Spacer()
                    Text("⌥ Space").font(.callout).opacity(0.75)
                }
                .padding(.horizontal, 14).frame(height: 42).foregroundStyle(.white)
                .background(c.dictating ? Color.red : tint, in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
            }.buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    engine("GPU", "Best accuracy", "cpu.fill", full: true)
                    engine("Neural Engine", "Low power", "leaf.fill", full: false)
                }
                if c.preparing {
                    HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Preparing the speech model") }
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 10) {
                row("Microphone") {
                    Picker("Microphone", selection: $c.microphoneUID) {
                        Text("System default").tag("")
                        Divider()
                        ForEach(c.microphones, id: \.uid) { Text($0.name).tag($0.uid) }
                        if !c.microphoneUID.isEmpty, !c.microphones.contains(where: { $0.uid == c.microphoneUID }) {
                            Text("Chosen microphone (not connected)").tag(c.microphoneUID)
                        }
                    }
                }
                row("Vocabulary") { Button("Edit…") { close(); after { c.showVocabulary() } }.controlSize(.small) }
                row("Skip “um” and repeats") { Toggle("Skip “um” and repeats", isOn: $c.clean).toggleStyle(.switch).controlSize(.mini).tint(tint) }
                row("Second shortcut") {
                    Button(c.extra?.name ?? "Add…") { close(); after { c.recordShortcut() } }.controlSize(.small)
                }
                row("History") { Button("Open…") { close(); after { c.showHistory() } }.controlSize(.small) }
                ForEach(c.refused, id: \.name) { Text("\($0.name) is used by another app").font(.caption).foregroundStyle(.orange) }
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
                    Label(c.fileName.map { "Transcribing \($0)" } ?? "Transcribe a recording…", systemImage: "waveform").lineLimit(1)
                }.disabled(c.fileName != nil)
                Spacer()
                Menu {
                    Toggle("Open at login", isOn: $c.openAtLogin)
                    Divider()
                    Button("Quit Sprechfeld") { NSApp.terminate(nil) }
                } label: { Image(systemName: "gearshape") }
                    .menuIndicator(.hidden).fixedSize().accessibilityLabel("More")
            }.buttonStyle(.borderless).menuStyle(.borderlessButton)
        }
        .padding(16).frame(width: 320)
    }

    private func after(_ f: @escaping () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: f) }

    private func row<V: View>(_ title: String, @ViewBuilder _ control: () -> V) -> some View {
        HStack { Text(title); Spacer(minLength: 12); control().labelsHidden().fixedSize(horizontal: false, vertical: true).frame(maxWidth: 170, alignment: .trailing) }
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
