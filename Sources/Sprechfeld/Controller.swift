import AppKit
import AVFoundation
import OSLog
import ServiceManagement
import SwiftUI

/// Everything the interface shows and does.
@MainActor final class Controller: ObservableObject {
    @Published private(set) var dictating = false
    @Published private(set) var preparing = true
    var lastTranscript: String { History.shared.entries.first?.text ?? "" }
    @Published private(set) var microphones: [InputDevice] = []
    @Published private(set) var refused: [Shortcut] = []
    @Published private(set) var needsAccessibility = !AXIsProcessTrusted()
    @Published private(set) var needsMicrophone = !Microphone.isAllowed
    /// The GPU model. Choosing it downloads it if needed; the Neural Engine does the work until it is there.
    @Published var useFull: Bool { didSet { prefs.set(useFull, forKey: "useFull"); if useFull { warmUp() } else { FullModel.shared.unloadIfIdle(for: 0) } } }
    /// Empty: any language.
    @Published var languages: Set<String> { didSet { prefs.set(Languages.sorted(languages), forKey: "languages") } }
    @Published var onlyAllowed: Bool { didSet { prefs.set(onlyAllowed, forKey: "onlyMe"); if onlyAllowed { Task { try? await VoicePrint.shared.load() } } } }
    @Published var cancelsPlayback: Bool { didSet { prefs.set(cancelsPlayback, forKey: "cancelsPlayback"); readyMicrophone() } }
    @Published var clean: Bool { didSet { prefs.set(clean, forKey: "clean") } }
    @Published var microphoneUID: String { didSet { prefs.set(microphoneUID, forKey: "microphone"); readyMicrophone() } }
    @Published private(set) var shortcut = Shortcut.optionSpace
    /// Further shortcuts besides the main one.
    @Published private(set) var extras: [Shortcut] = []
    @Published var openAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            guard openAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do { if openAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
            catch { overlay.notice(error.localizedDescription) }
        }
    }

    private let prefs = UserDefaults.standard
    private let transcriber = LiveTranscriber()
    private let microphone = Microphone()
    private var session: DictationSession?
    private var returnKey: ReturnKey?
    private var levelTimer: Timer?
    private let outline = FieldOutline()
    private(set) lazy var overlay = Overlay { [weak self] in self?.overlayButton() }

    init() {
        // New installations begin with the Neural Engine. Where the GPU model is already in use, it stays.
        let full = prefs.object(forKey: "useFull") as? Bool ?? Models.isInstalled("full")
        useFull = full; prefs.set(full, forKey: "useFull")
        languages = Set(prefs.stringArray(forKey: "languages") ?? []).intersection(Languages.all)
        onlyAllowed = prefs.bool(forKey: "onlyMe")
        cancelsPlayback = prefs.object(forKey: "cancelsPlayback") as? Bool ?? true
        clean = prefs.object(forKey: "clean") as? Bool ?? true
        microphoneUID = prefs.string(forKey: "microphone") ?? ""
        func saved<T: Decodable>(_ k: String) -> T? { prefs.data(forKey: k).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        shortcut = saved("mainShortcut") ?? .optionSpace
        extras = saved("extraShortcuts") ?? (saved("extraShortcut") as Shortcut?).map { [$0] } ?? []
    }

    func start() {
        HotKeys.shared.onPress = { [weak self] in self?.press() }
        registerShortcuts(); refresh()
        // On from the first launch, but only once: whoever turns it off is not asked again.
        if !prefs.bool(forKey: "loginSetUp"), Bundle.main.bundlePath.hasPrefix("/Applications/") || Bundle.main.bundlePath.hasPrefix(NSHomeDirectory() + "/Applications/") {
            prefs.set(true, forKey: "loginSetUp")
            if !openAtLogin { openAtLogin = true }
        }
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        let idle = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if self?.session == nil { FullModel.shared.unloadIfIdle(for: 600) } }
        }
        idle.tolerance = 30
        Updater.shared.isBusy = { [weak self] in self?.session != nil || Recordings.shared.progress != nil || Enrollment.isRecording }
        Updater.shared.notify = { [weak self] s, button, act in if self?.session == nil { self?.overlay.notice(s, seconds: button == nil ? 4 : 12, button: button, act) } }
        Updater.shared.start()
        if let a = NSWorkspace.shared.frontmostApplication { FieldTarget.prepare(a) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
            if AXIsProcessTrusted(), let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { FieldTarget.prepare(a) }
        }
        Task {
            _ = await Microphone.requestAccess(); refresh()
            // The small model comes first: dictation works as soon as it is here.
            let first = !LiveTranscriber.isInstalled
            if first { overlay.notice("Downloading the speech model. This happens only once.", seconds: 8) }
            await Models.shared.get("nano")
            do { try await transcriber.load() }
            catch { overlay.notice("The speech model could not be loaded: \(error.localizedDescription)", seconds: 10) }
            if first, session == nil { preparing = false; overlay.notice("Ready. Press \(shortcut.name) in any text field.", seconds: 8) }
            await Models.shared.get("voices")
            if onlyAllowed { try? await VoicePrint.shared.load() }
            if useFull, Models.shared.hasFull { try? await FullModel.shared.load() }
            preparing = false
            if useFull || Models.shared.wantsFull, !Models.shared.hasFull { downloadFull() }
            Models.shared.clearUp()
        }
    }

    private func setUpMicrophone() {
        microphone.deviceUID = microphoneUID.isEmpty ? nil : microphoneUID
        microphone.cancelsPlayback = cancelsPlayback
    }
    private func readyMicrophone() {
        guard !needsMicrophone, session == nil else { return }
        setUpMicrophone(); microphone.keepReady()
    }

    private func warmUp() { if Models.shared.hasFull { Task { try? await FullModel.shared.load() } } else { downloadFull() } }

    func downloadFull() {
        guard !Models.shared.isLoadingFull else { return }
        Task {
            guard await Models.shared.getFull() else { return }
            if useFull { try? await FullModel.shared.load() }
            if session == nil { overlay.notice("The GPU model is ready") }
        }
    }
    /// False while the model is at work.
    var canRemoveFull: Bool { !dictating && session == nil && recordings.progress == nil }
    private let recordings = Recordings.shared
    /// Also cancels its download.
    func removeFull() {
        guard canRemoveFull else { return }
        useFull = false
        Task {
            await Task.detached { FullModel.shared.shutDown() }.value
            await Models.shared.removeFull()
        }
    }

    func refresh() {
        microphones = InputDevice.all
        Vocabulary.shared.reload(); Voices.shared.sync()
        needsAccessibility = !AXIsProcessTrusted()
        needsMicrophone = !Microphone.isAllowed
        readyMicrophone()
    }

    var microphoneName: String { microphones.first { $0.uid == microphoneUID }?.name ?? "System default" }

    func openPermission(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")!)
    }

    // MARK: Dictation

    /// The shortcut. Pressed again in another text field, the dictation moves there; anywhere else it ends.
    /// Once it has been stopped, the shortcut always begins a new one.
    func press() {
        if let session, dictating, case .field(let f) = FieldTarget.current(), session.move(to: f) { return }
        toggle()
    }

    func toggle() {
        if let session, dictating { microphone.stop(); session.stopListening(); dictating = false; return }
        // The last one may still be writing, or waiting for its field. It must never hold up the next one.
        if let session { session.makeWay(); release() }
        needsAccessibility = !AXIsProcessTrusted()
        needsMicrophone = !Microphone.isAllowed
        if needsAccessibility || needsMicrophone, Installation.wasReplaced {
            overlay.notice("Speechfield was replaced and restarts. Try again in a moment.")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { Installation.restart() }
            return
        }
        if needsAccessibility { overlay.notice("Allow Speechfield under Accessibility first", seconds: 8); return openPermission("Accessibility") }
        if needsMicrophone, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            // Never answered so far: macOS asks, and the next press starts.
            Task { _ = await Microphone.requestAccess(); refresh() }
            return
        }
        if needsMicrophone { overlay.notice("Allow Speechfield to use the microphone first", seconds: 8); return openPermission("Microphone") }
        guard LiveTranscriber.isInstalled else { return overlay.notice(Models.shared.status ?? "The speech model is still downloading", seconds: 6) }
        // The microphone comes first, so the first word is not lost. The rest follows while the user already speaks.
        let s = DictationSession()
        setUpMicrophone()
        do { try microphone.start(into: s.audio) } catch { return overlay.notice(error.localizedDescription) }
        session = s; dictating = true
        overlay.model.shortcut = shortcut.name; overlay.show(); overlay.model.state = .init(searching: true)
        Learner.shared.stop()
        s.onState = { [weak self, weak s] state in
            MainActor.assumeIsolated { if let self, self.session === s { self.overlay.model.state = state; self.returnKey?.pid = state.pid
                self.outline.follow(state.listening ? state.field : nil) } }
        }
        s.onEnd = { [weak self, weak s] text, error in
            MainActor.assumeIsolated {
                guard let self, self.session === s else { return }
                self.release()
                if error == nil, !text.isEmpty { Thanks.shared.dictated() }
                if let error = error as? DictationSession.PasswordField { self.overlay.notice(error.localizedDescription) }
                else if let error { self.overlay.notice("Dictation stopped: \(error.localizedDescription)", seconds: 8) }
                else if s?.ending == .kept {
                    self.overlay.notice("Stopped. Your words are in the history.", seconds: 8, button: "Copy") { [weak self] in self?.copyLast(); self?.overlay.close() }
                } else if let ending = s?.ending {
                    // Nobody pressed stop, so it must not pass unnoticed.
                    self.overlay.notice("Message sent, dictation ended", seconds: ending == .page ? 5 : 2.5)
                    if ending == .page { NSSound(named: "Tink")?.play() }
                } else { self.overlay.close() }
            }
        }
        levelTimer = .scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self, weak s] _ in
            MainActor.assumeIsolated { self?.overlay.model.push(s?.audio.level ?? 0) }
        }
        // What happened to the field, never what was said: `log show --predicate 'subsystem == "com.jirirose.sprechfeld"'`
        s.log = { if !$0.hasPrefix("commit") { Self.diary.notice("\($0, privacy: .public)"); if FieldTarget.testFront != nil { print("   ", $0) } } }
        clicks = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak s] _ in s?.clicked() }
        // Return first completes the text, then sends it.
        let key = ReturnKey { [weak s] flags in s?.returnPressed(held: true, flags) }
        if key.start() { returnKey = key }
        s.run(transcriber, clean: clean, useFull: useFull, allowed: onlyAllowed ? Voices.shared.allowed.flatMap(\.prints) : [], others: Voices.shared.others.flatMap(\.prints),
              languages: languages, playing: cancelsPlayback ? nil : false,
              microphone: microphoneUID.isEmpty ? "\(InputDevice.standard(input: true))" : microphoneUID)
        DispatchQueue.main.async { self.refresh() }
    }

    /// Lets go of the dictation and of everything that belongs to it.
    private func release() {
        if let m = clicks { NSEvent.removeMonitor(m); clicks = nil }
        microphone.stop(); levelTimer?.invalidate(); session = nil; dictating = false
        outline.follow(nil); returnKey?.stop(); returnKey = nil
    }

    private var clicks: Any?
    private static let diary = Logger(subsystem: "com.jirirose.sprechfeld", category: "dictation")
    func overlayButton() {
        guard let session else { return overlay.close() }
        if dictating, overlay.model.state.lost { microphone.stop(); session.stopForGood(); dictating = false }
        else if dictating { toggle() } else if overlay.model.state.lost { session.stopForGood() } else { session.abandon() }
    }

    func copyLast() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(lastTranscript, forType: .string) }

    /// The polite activate() is refused while another app is in front, which leaves our windows behind it.
    static func comeForward() { NSApp.activate(ignoringOtherApps: true) }

    private var windows: [String: NSWindow] = [:]
    func showVoices() { Voices.shared.sync(); show("Voices", VoicesView(c: self)) }
    func showHistory() { show("History", HistoryView()) }
    func showVocabulary() { Vocabulary.shared.reload(); show("Vocabulary", VocabularyView()) }
    private func show<V: View>(_ title: String, _ view: V) {
        let w = windows[title] ?? {
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = title; w.styleMask = [.titled, .closable, .resizable]; w.isReleasedWhenClosed = false
            w.collectionBehavior = .moveToActiveSpace
            w.setContentSize(NSSize(width: 480, height: 420)); w.center(); windows[title] = w
            NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: w, queue: .main) { [weak w] _ in
                MainActor.assumeIsolated { w?.level = .normal }
            }
            return w
        }()
        // macOS may keep the app in the background, so the window itself goes on top until the user has been in it and leaves.
        w.level = .floating
        Self.comeForward(); w.makeKeyAndOrderFront(nil); w.orderFrontRegardless()
    }

    // MARK: Recordings

    func chooseFile() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.audio, .mpeg4Movie, .folder]
        p.canChooseDirectories = true; p.allowsMultipleSelection = true; p.message = "Choose recordings or a folder of recordings"
        p.prompt = "Transcribe"
        Self.comeForward()
        if p.runModal() == .OK { transcribe(p.urls) }
    }

    func transcribe(_ urls: [URL]) {
        guard Recordings.shared.progress == nil, !urls.isEmpty else { return overlay.notice("Another recording is still being transcribed") }
        if !Models.shared.hasFull, !Models.shared.isLoadingFull {
            let a = NSAlert()
            a.messageText = "Download the GPU model?"
            a.informativeText = "Recordings are transcribed with the larger model, which also gives every word its time. It needs \(Models.fullSize) of space. The transcription starts when it has arrived."
            a.addButton(withTitle: "Download"); a.addButton(withTitle: "Cancel")
            Self.comeForward()
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        Task {
            guard await Models.shared.getFull() else { return }
            guard Recordings.shared.progress == nil else { return overlay.notice("Another recording is still being transcribed") }
            let r = await Recordings.shared.run(urls, clean: clean)
            if !r.written.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(r.written) }
            if !Recordings.shared.unknown.isEmpty, Set(Recordings.shared.unknown.map(\.label)).count > 1 || !Voices.shared.known.isEmpty { showVoices() }
            guard session == nil else { return }
            if r.stopped { return overlay.notice(r.written.isEmpty ? "Transcription stopped" : "Stopped. \(r.written.count) finished \(r.written.count == 1 ? "transcript stays" : "transcripts stay").") }
            if !r.failures.isEmpty { overlay.notice(r.failures.count == 1 ? r.failures[0] : "\(r.failures.count) recordings could not be transcribed", seconds: 10) }
            else if r.written.isEmpty { overlay.notice(r.skipped > 0 ? "All \(r.skipped) recordings already have a transcript" : "No recordings found") }
        }
    }

    // MARK: Shortcuts

    private func registerShortcuts() {
        let all = [shortcut] + extras
        refused = HotKeys.shared.register(all.filter { $0.press == nil })
        RemoteKeys.shared.onPress = { [weak self] in self?.press() }
        RemoteKeys.shared.listen(for: all.compactMap(\.press))
    }

    /// Adds a shortcut, or replaces the main one.
    func recordShortcut(main: Bool = false) {
        let a = NSAlert()
        a.messageText = main ? "Press the new main shortcut" : "Press the new shortcut"
        a.informativeText = "Press a mouse button, a media key, a function key, or a key together with ⌃ or ⌥."
        a.addButton(withTitle: "Cancel")
        _ = HotKeys.shared.register([]); RemoteKeys.shared.listen(for: [])
        var done = false, new: Shortcut?
        RemoteKeys.shared.record { p in
            guard !done else { return }
            done = true
            new = Shortcut(p)
            NSApp.stopModal(withCode: .OK)
        }
        let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard let s = Shortcut(event: e), !s.isReserved else {
                if e.keyCode == 53 { return e }
                a.informativeText = "That key is needed for typing or in other apps. Try a mouse button, a media key, a function key, or a key with ⌃ or ⌥."
                NSSound.beep(); return nil
            }
            done = true
            new = s
            NSApp.stopModal(withCode: .OK); return nil
        }
        Self.comeForward()
        a.runModal()
        done = true; RemoteKeys.shared.record(nil)
        a.window.orderOut(nil)
        if let monitor { NSEvent.removeMonitor(monitor) }
        guard let new else { return registerShortcuts() }
        if main { return setMain(new) }
        if new != shortcut, !extras.contains(new) { extras.append(new); saveShortcuts() }
        registerShortcuts()
        overlay.notice("Shortcut added: \(new.name)")
    }
    func setMain(_ new: Shortcut) {
        let old = shortcut
        shortcut = new; registerShortcuts()
        if refused.contains(new) { shortcut = old; registerShortcuts(); return overlay.notice("\(new.name) is used by another app") }
        extras.removeAll { $0 == new }; saveShortcuts(); registerShortcuts()
        overlay.notice("Main shortcut: \(new.name)")
    }
    func remove(_ s: Shortcut) { extras.removeAll { $0 == s }; saveShortcuts(); registerShortcuts() }
    private func saveShortcuts() {
        prefs.set(try? JSONEncoder().encode(shortcut), forKey: "mainShortcut")
        prefs.set(try? JSONEncoder().encode(extras), forKey: "extraShortcuts"); prefs.removeObject(forKey: "extraShortcut")
    }
}
