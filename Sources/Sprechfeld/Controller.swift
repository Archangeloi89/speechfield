import AppKit
import AVFoundation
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
    @Published private(set) var needsMicrophone = AVCaptureDevice.authorizationStatus(for: .audio) != .authorized
    @Published var useFull: Bool { didSet { prefs.set(useFull, forKey: "useFull"); if useFull { warmUp() } else { FullModel.shared.unloadIfIdle(for: 0) } } }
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
    private lazy var overlay = Overlay { [weak self] in self?.overlayButton() }

    init() {
        useFull = prefs.object(forKey: "useFull") as? Bool ?? true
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
        Updater.shared.notify = { [weak self] s in if self?.session == nil { self?.overlay.notice(s) } }
        Updater.shared.start()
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
            if !FullModel.isInstalled { preparing = false; await Models.shared.get("full") }
            if useFull { try? await FullModel.shared.load() }
            preparing = false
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

    private func warmUp() { Task { try? await FullModel.shared.load() } }

    func refresh() {
        microphones = InputDevice.all
        Vocabulary.shared.reload()
        needsAccessibility = !AXIsProcessTrusted()
        needsMicrophone = AVCaptureDevice.authorizationStatus(for: .audio) != .authorized
        readyMicrophone()
    }

    var microphoneName: String { microphones.first { $0.uid == microphoneUID }?.name ?? "System default" }

    func openPermission(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")!)
    }

    // MARK: Dictation

    /// The shortcut. Pressed again in another text field, the dictation moves there; anywhere else it ends.
    func press() {
        if let session, case .field(let f) = FieldTarget.current(), session.move(to: f) { return }
        toggle()
    }

    func toggle() {
        if let session { microphone.stop(); session.stopListening(); dictating = false; return }
        needsAccessibility = !AXIsProcessTrusted()
        needsMicrophone = AVCaptureDevice.authorizationStatus(for: .audio) != .authorized
        if needsAccessibility { overlay.notice("Allow Speechfield under Accessibility first", seconds: 8); return openPermission("Accessibility") }
        if needsMicrophone { overlay.notice("Allow Speechfield to use the microphone first", seconds: 8); return openPermission("Microphone") }
        guard LiveTranscriber.isInstalled else { return overlay.notice(Models.shared.status ?? "The speech model is still downloading", seconds: 6) }
        // The microphone comes first, so the first word is not lost. The rest follows while the user already speaks.
        let s = DictationSession()
        setUpMicrophone()
        do { try microphone.start(into: s.audio) } catch { return overlay.notice(error.localizedDescription) }
        session = s; dictating = true
        overlay.show(); overlay.model.state = .init(searching: true)
        Learner.shared.stop()
        s.onState = { [weak self, weak s] state in
            MainActor.assumeIsolated { if let self, self.session === s { self.overlay.model.state = state; self.returnKey?.pid = state.pid
                self.outline.follow(state.listening ? state.field : nil) } }
        }
        s.onEnd = { [weak self, weak s] text, error in
            MainActor.assumeIsolated {
                guard let self, self.session === s else { return }
                self.microphone.stop(); self.levelTimer?.invalidate(); self.session = nil; self.dictating = false
                self.outline.follow(nil)
                self.returnKey?.stop(); self.returnKey = nil
                if let error = error as? DictationSession.PasswordField { self.overlay.notice(error.localizedDescription) }
                else if let error { self.overlay.notice("Dictation stopped: \(error.localizedDescription)", seconds: 8) } else { self.overlay.close() }
            }
        }
        levelTimer = .scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self, weak s] _ in
            MainActor.assumeIsolated { self?.overlay.model.push(s?.audio.level ?? 0) }
        }
        // Return first completes the text, then sends it.
        let key = ReturnKey { [weak s] flags in s?.returnPressed(held: true, flags) }
        if key.start() { returnKey = key }
        s.run(transcriber, clean: clean, useFull: useFull, allowed: onlyAllowed ? Voices.shared.allowed.map(\.print) : [])
        DispatchQueue.main.async { self.refresh() }
    }

    private func overlayButton() {
        guard let session else { return overlay.close() }
        if dictating { toggle() } else { session.abandon() }
    }

    func copyLast() { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(lastTranscript, forType: .string) }

    /// The polite activate() is refused while another app is in front, which leaves our windows behind it.
    static func comeForward() { NSApp.activate(ignoringOtherApps: true) }

    private var windows: [String: NSWindow] = [:]
    func showVoices() { show("Voices", VoicesView(c: self)) }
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
        Task {
            let r = await Recordings.shared.run(urls, clean: clean)
            if !r.written.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(r.written) }
            if !Recordings.shared.unknown.isEmpty, Set(Recordings.shared.unknown.map(\.label)).count > 1 || !Voices.shared.known.isEmpty { showVoices() }
            guard session == nil else { return }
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
        a.informativeText = "Press a mouse button, any button on your Ulanzi, a function key, or a key together with ⌃ or ⌥."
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
                a.informativeText = "That key is needed for typing or in other apps. Try a mouse button, a button on your Ulanzi, a function key, or a key with ⌃ or ⌥."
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
