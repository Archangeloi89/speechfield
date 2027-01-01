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
    @Published var glows: Bool { didSet { prefs.set(glows, forKey: "glow"); if !glows { outline.guess = "" } } }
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
    private(set) var session: DictationSession?
    /// Another app that listens through Speechfield, see AppAccess.
    @Published var guest: Guest?
    private var returnKey: ReturnKey?
    var levelTimer: Timer?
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
        glows = prefs.object(forKey: "glow") as? Bool ?? true
        microphoneUID = prefs.string(forKey: "microphone") ?? ""
        func saved<T: Decodable>(_ k: String) -> T? { prefs.data(forKey: k).flatMap { try? JSONDecoder().decode(T.self, from: $0) } }
        shortcut = saved("mainShortcut") ?? .optionSpace
        extras = saved("extraShortcuts") ?? (saved("extraShortcut") as Shortcut?).map { [$0] } ?? []
    }

    func start() {
        HotKeys.shared.onPress = { [weak self] in self?.press(key: $0) }
        HotKeys.shared.onRelease = { [weak self] in self?.notHeld() }
        registerShortcuts(); refresh()
        // On from the first launch, but only once: whoever turns it off is not asked again.
        if !prefs.bool(forKey: "loginSetUp"), Bundle.main.bundlePath.hasPrefix("/Applications/") || Bundle.main.bundlePath.hasPrefix(NSHomeDirectory() + "/Applications/") {
            prefs.set(true, forKey: "loginSetUp")
            if !openAtLogin { openAtLogin = true }
        }
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
        let idle = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { if self?.session == nil, self?.guest == nil { FullModel.shared.unloadIfIdle(for: 600) } }
        }
        idle.tolerance = 30
        Updater.shared.isBusy = { [weak self] in self?.session != nil || self?.guest != nil || Recordings.shared.progress != nil || Enrollment.isRecording }
        Updater.shared.notify = { [weak self] s, button, act in if self?.session == nil { self?.overlay.notice(s, seconds: button == nil ? 4 : 12, button: button, act) } }
        Updater.shared.start()
        AppAccess.shared.start(self)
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
        guard !needsMicrophone, session == nil, guest == nil else { return }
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
    var canRemoveFull: Bool { !dictating && session == nil && guest == nil && recordings.progress == nil }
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

    private var microphoneKey: String { microphoneUID.isEmpty ? "\(InputDevice.standard(input: true))" : microphoneUID }
    var microphoneName: String { microphones.first { $0.uid == microphoneUID }?.name ?? "System default" }

    func openPermission(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")!)
    }

    // MARK: Dictation

    /// The shortcut. Pressed again in another text field, the dictation moves there; anywhere else it ends.
    /// Once it has been stopped, the shortcut always begins a new one.
    /// While another app listens, a tap dictates all the same and the app waits; keeping the shortcut down ends its listening. `key`: the key on the keyboard that was pressed, which may stay down.
    func press(key: UInt32? = nil, since: Date = Date()) {
        notHeld()
        if guest?.isListening == true || guest?.paused == true { return pressBesideGuest(key, since) }
        if let session, dictating, case .field(let f) = FieldTarget.current(), session.move(to: f) { return }
        guard let key, AppAccess.shared.isAwaited else { return toggle() }
        let last = session
        toggle(remembering: true)
        if let s = session, s !== last, dictating { hold(key, since, s) }
    }

    private func pressBesideGuest(_ key: UInt32?, _ since: Date) {
        if let key { waitForHold(key, since) }
        if let session, dictating, case .field(let f) = FieldTarget.current(), session.move(to: f) { return }
        let last = session
        toggle()
        if session !== last { fresh = session }
        resumeGuest()       // only if no dictation has begun
    }
    /// The dictation this very press has begun: a hold takes it back.
    private weak var fresh: DictationSession?
    /// Whether the key stays down is not decided yet.
    private(set) var holdIsOpen = false
    private var holds = 0
    private func waitForHold(_ key: UInt32, _ since: Date) {
        holdIsOpen = true; holds += 1; fresh = nil
        let n = holds
        Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] t in MainActor.assumeIsolated {
            guard let self, self.holds == n else { return t.invalidate() }
            let down = HotKeys.isDown(key)
            guard !down || Date().timeIntervalSince(since) >= 0.5 else { return }
            t.invalidate(); self.holdIsOpen = false
            guard down else { return self.resumeGuest() }
            if let s = self.fresh, self.session === s, s.vanish() { self.release(); self.overlay.close() }
            else if self.dictating { self.toggle() }
            self.endGuest("closed")
        } }
    }

    // An app is waiting to be called: keeping the shortcut down for half a second calls it. The dictation has begun
    // meanwhile, so a tap is as fast as ever.
    private final class Hold { let key: UInt32, since: Date, session: DictationSession; init(_ k: UInt32, _ d: Date, _ s: DictationSession) { key = k; since = d; session = s } }
    private var held: Hold?
    func notHeld() { held?.session.audio.forget(); held = nil }
    private func hold(_ key: UInt32, _ since: Date, _ s: DictationSession) {
        let h = Hold(key, since, s); held = h
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, 0.5 + since.timeIntervalSinceNow)) { [weak self] in MainActor.assumeIsolated {
            guard let self, self.held === h else { return }
            // In a password field the dictation has already ended by itself.
            guard HotKeys.isDown(key), AppAccess.shared.isAwaited, self.guest == nil, self.session == nil || self.session === s && self.dictating, s.vanish() else { return self.notHeld() }
            self.held = nil
            if self.session != nil { self.release(microphoneStays: true) }
            AppAccess.shared.call(sound: s.audio, key: key, since: since)
        } }
    }

    func toggle(remembering: Bool = false) {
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
        // The user's own dictation always comes first.
        pauseGuest()
        // The microphone comes first, so the first word is not lost. The rest follows while the user already speaks.
        let s = DictationSession()
        if remembering { s.audio.remember() }
        setUpMicrophone()
        do { try microphone.start(into: s.audio) } catch { overlay.notice(error.localizedDescription); return resumeGuest() }
        session = s; dictating = true
        overlay.model.shortcut = shortcut.name; overlay.show(); overlay.model.state = .init(searching: true)
        Learner.shared.stop()
        s.onState = { [weak self, weak s] state in
            MainActor.assumeIsolated { if let self, self.session === s { self.overlay.model.state = state; self.returnKey?.pid = state.pid
                self.outline.follow(state.listening ? state.field : nil) } }
        }
        s.onGuess = { [weak self, weak s] g in MainActor.assumeIsolated { if let self, self.session === s { self.outline.guess = self.glows ? g : "" } } }
        s.onEnd = { [weak self, weak s] text, error in
            MainActor.assumeIsolated {
                guard let self, self.session === s else { return }
                self.release()
                if error == nil, !text.isEmpty { Thanks.shared.dictated() }
                if let error = error as? DictationSession.PasswordField { self.overlay.notice(error.localizedDescription) }
                else if let error { self.overlay.notice("Dictation stopped: \(error.localizedDescription)", seconds: 8) }
                else if s?.ending == .kept {
                    self.overlay.notice("Stopped. Your words are in the history.", seconds: 8, button: "Copy") { [weak self] in self?.copyLast(); self?.overlay.close() }
                } else if s?.ending == .page {
                    // Nobody pressed stop or Return. Seen, not heard: a sound would feel like something went wrong.
                    self.overlay.notice("Message sent, dictation ended", seconds: 5)
                } else { self.overlay.close() }
                self.resumeGuest()
            }
        }
        watchLevel(of: s.audio)
        // What happened to the field, never what was said: `log show --predicate 'subsystem == "com.jirirose.sprechfeld"'`
        s.log = { if !$0.hasPrefix("commit"), !$0.hasPrefix("upd ") { Self.diary.notice("\($0, privacy: .public)"); if FieldTarget.testFront != nil { print("   ", $0) } } }
        clicks = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak s] _ in s?.clicked() }
        // Return first completes the text, then sends it.
        let key = ReturnKey { [weak s] flags in s?.returnPressed(held: true, flags) }
        if key.start() { returnKey = key }
        s.run(transcriber, clean: clean, useFull: useFull, allowed: onlyAllowed ? Voices.shared.allowed.flatMap(\.prints) : [], others: Voices.shared.others.flatMap(\.prints),
              languages: languages, playing: cancelsPlayback ? nil : false,
              microphone: microphoneKey)
        DispatchQueue.main.async { self.refresh() }
    }

    func watchLevel(of a: AudioBuffer16k) {
        levelTimer = .scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self, weak a] _ in
            MainActor.assumeIsolated { self?.overlay.model.push(a?.level ?? 0) }
        }
    }

    // For an app that listens through Speechfield: the same microphone, model and settings.
    func startMicrophone(into a: AudioBuffer16k) -> Bool { setUpMicrophone(); return (try? microphone.start(into: a)) != nil }
    func stopMicrophone() { microphone.stop(); levelTimer?.invalidate() }
    func transcribe(_ a: AudioBuffer16k, onPause: @escaping @Sendable (Double, String) -> Void, onUpdate: @escaping @Sendable (LiveTranscriber.Update) -> Void) async throws {
        try await transcriber.run(source: a, clean: clean, useFull: useFull, allowed: onlyAllowed ? Voices.shared.allowed.flatMap(\.prints) : [], others: Voices.shared.others.flatMap(\.prints),
                                  languages: languages, playing: cancelsPlayback ? nil : false, microphone: microphoneKey, onPause: onPause, onUpdate: onUpdate)
    }

    /// Lets go of the dictation and of everything that belongs to it.
    private func release(microphoneStays: Bool = false) {
        if let m = clicks { NSEvent.removeMonitor(m); clicks = nil }
        if !microphoneStays { microphone.stop() }
        levelTimer?.invalidate(); session = nil; dictating = false
        outline.follow(nil); returnKey?.stop(); returnKey = nil
    }

    private var clicks: Any?
    private static let diary = Logger(subsystem: "com.jirirose.sprechfeld", category: "dictation")
    func overlayButton() {
        if guest != nil, session == nil, overlay.model.notice == nil { return endGuest("closed") }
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
        RemoteKeys.shared.onFn = { [weak self] in self?.press(key: $0, since: $1) }
        RemoteKeys.shared.fnHolds = { [weak self] in AppAccess.shared.isAwaited || self?.guest != nil }
        RemoteKeys.shared.listen(for: all.compactMap(\.press))
    }

    /// Adds a shortcut, or replaces the main one.
    func recordShortcut(main: Bool = false) {
        let a = Self.recorder(main: main)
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
                Self.refuse(a, e)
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
        confirm("Shortcut added: \(new.name)", new)
    }
    private static let aboutFn = "Usually only Apple keyboards tell the Mac when fn is pressed. On other keyboards, choose a different key."
    /// Nobody picks a mere typing key, so whoever presses one has most likely held fn on a keyboard that keeps it to itself.
    static func refuse(_ a: NSAlert, _ e: NSEvent) {
        if e.modifierFlags.isDisjoint(with: [.control, .option, .command]) {
            a.informativeText = "Did you hold fn? " + aboutFn
        } else {
            a.informativeText = "Other apps need that shortcut. Try another key, or the same one together with ⌃ or ⌥."
        }
        a.layout()
    }
    /// The window that waits for the new shortcut, with a small info symbol about the fn key.
    static func recorder(main: Bool) -> NSAlert {
        let a = NSAlert()
        a.messageText = main ? "Press the new main shortcut" : "Press the new shortcut"
        a.informativeText = "Press a mouse button, a media key, a function key, or a key together with ⌃, ⌥ or fn. fn alone works, too."
        a.addButton(withTitle: "Cancel")
        let info = NSHostingView(rootView: Label("About the fn key", systemImage: "info.circle").font(.caption).foregroundStyle(.secondary))
        info.toolTip = aboutFn
        info.setFrameSize(info.fittingSize)
        a.accessoryView = info
        return a
    }
    func setMain(_ new: Shortcut) {
        let old = shortcut
        shortcut = new; registerShortcuts()
        if refused.contains(new) { shortcut = old; registerShortcuts(); return confirm("\(new.name) is used by another app", new) }
        extras.removeAll { $0 == new }; saveShortcuts(); registerShortcuts()
        confirm("Main shortcut: \(new.name)", new)
    }
    /// Says what else the shortcut does on this Mac, and opens the place to change it.
    private func confirm(_ text: String, _ new: Shortcut) {
        guard let c = Clash.find(new) else { return overlay.notice(text) }
        overlay.notice(c.text, seconds: 20, button: "Open") { [weak self] in self?.overlay.close(); NSWorkspace.shared.open(c.settings) }
    }
    func remove(_ s: Shortcut) { extras.removeAll { $0 == s }; saveShortcuts(); registerShortcuts() }
    private func saveShortcuts() {
        prefs.set(try? JSONEncoder().encode(shortcut), forKey: "mainShortcut")
        prefs.set(try? JSONEncoder().encode(extras), forKey: "extraShortcuts"); prefs.removeObject(forKey: "extraShortcut")
    }
}
