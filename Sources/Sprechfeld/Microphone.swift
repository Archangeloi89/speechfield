import Accelerate
import AppKit
import AVFoundation
import CoreAudio

/// Setting up the sound cancelling takes one to two seconds, so it is done ahead of time. The microphone itself
/// stays off until `start`, which then only needs a few hundredths of a second. Main thread only.
final class Microphone {
    /// Everything a prepared engine depends on.
    private struct Setup: Equatable { var input: AudioDeviceID, chosen: Bool, output: AudioDeviceID, cancels: Bool }
    private final class Sink: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer: AudioBuffer16k?, arrived = false
        var hasSound: Bool { lock.withLock { arrived } }
        func open(_ b: AudioBuffer16k?) { lock.withLock { buffer = b; arrived = false } }
        /// Within the lock: once another buffer is open, nothing more reaches the old one.
        func append(_ s: [Float]) { lock.withLock { arrived = true; buffer?.append(s) } }
    }
    private let sink = Sink()
    private var engine: AVAudioEngine? {                      // running
        didSet { if let o = oldValue, o !== engine, o !== ready?.engine { Self.retire(o) } }
    }
    private var ready: (engine: AVAudioEngine, setup: Setup)? { // set up, microphone off
        didSet { if let o = oldValue?.engine, o !== engine, o !== ready?.engine { Self.retire(o) } }
    }
    /// While the sound devices change, macOS adjusts every engine by itself. Letting go of one in that moment crashes inside
    /// AVFAudio, and setting up a second sound cancelling beside it makes both wait for each other forever. So old engines are
    /// kept, switched off, until the devices have been calm for three seconds. Then they go first, and only after that a new
    /// one is set up. All of it away from the main thread: whatever macOS does there, the app stays usable.
    private static let works = DispatchQueue(label: "sprechfeld.microphone", qos: .userInitiated)
    private final class Old: @unchecked Sendable { var engines: [AVAudioEngine] = [] }
    private static var retired = Old(), changed = Date.distantPast, clearing = 0
    private static weak var shared: Microphone?
    init() { Self.shared = self }
    private static func retire(_ e: AVAudioEngine) {
        retired.engines.append(e); changed = Date()
        DispatchQueue.main.async { shared?.settle() }
    }
    /// Nobody else may be adjusting or going away while the sound cancelling is set up.
    private static var isCalm: Bool { retired.engines.isEmpty && clearing == 0 && Date().timeIntervalSince(changed) >= 3 }
    private var settling: DispatchWorkItem?
    private func settle() {
        settling?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.settled() }
        settling = w; DispatchQueue.main.asyncAfter(deadline: .now() + max(0, 3 - Date().timeIntervalSince(Self.changed)), execute: w)
    }
    private func settled() {
        guard Date().timeIntervalSince(Self.changed) >= 2.99 else { return settle() }
        settling = nil
        // A dictation is running: a new engine is set up once it has ended.
        if engine != nil { preparing = nil }
        let old = Self.retired; Self.retired = Old()
        let setup = building ? nil : preparing
        guard setup != nil || !old.engines.isEmpty else { return }
        Self.clearing += 1; building = building || setup != nil
        Self.works.async { [sink] in
            old.engines = []
            let e = setup.flatMap { try? Self.build($0, sink) }
            DispatchQueue.main.async {
                Self.clearing -= 1
                guard let setup else { return }
                self.building = false
                if self.preparing == setup { self.preparing = nil; if let e { self.ready = (e, setup) }; return }
                // Something else is wanted by now.
                if let e { Self.retire(e) } else if self.preparing != nil { self.settle() }
            }
        }
    }
    private var building = false
    private var preparing: Setup?
    private var keepsReady = false
    private var observer: NSObjectProtocol?
    private var buffer: AudioBuffer16k?
    /// Chosen microphone; nil or an unplugged one means the system default.
    var deviceUID: String?
    /// Removes whatever this Mac is playing from the microphone signal, as video calls do.
    var cancelsPlayback = true

    /// Tests listen to a file instead of the room.
    nonisolated(unsafe) static var testSound: [Float]?, testRun = 0

    static var isAllowed: Bool { testSound != nil || AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }
    static func requestAccess() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

    private var wanted: Setup {
        let chosen = deviceUID.flatMap { uid in InputDevice.all.first { $0.uid == uid }?.id }
        return Setup(input: chosen ?? InputDevice.standard(input: true), chosen: chosen != nil,
                     output: InputDevice.standard(input: false), cancels: cancelsPlayback)
    }

    /// What the running engine was set up for.
    private var current: Setup?, format: AVAudioFormat?

    /// Keeps an engine set up from now on, also after the sound devices change or the Mac wakes up.
    func keepReady() {
        guard Self.testSound == nil else { return }
        if !keepsReady {
            keepsReady = true
            InputDevice.onStandardChange { [weak self] in Self.changed = Date(); self?.prepare(); self?.settle() }
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.ready = nil; self?.prepare() }
            }
        }
        prepare()
    }

    private func prepare() {
        let setup = wanted
        guard keepsReady, engine == nil, preparing != setup, ready?.setup != setup else { return }
        ready = nil; preparing = setup; settle()
    }

    func start(into buffer: AudioBuffer16k) throws {
        if let s = Self.testSound {
            // It changes hands as the real one does.
            let old = self.buffer; self.buffer = buffer; sink.open(buffer)
            if let old { return old.finish() }
            let n = Self.testRun + 1; Self.testRun = n
            return Thread.detachNewThread { [sink] in for i in stride(from: 0, to: s.count, by: 800) where Self.testRun == n { sink.append(Array(s[i..<min(i + 800, s.count)])); usleep(50_000) } }
        }
        // Already running for another app: the sound changes hands without a gap.
        if engine != nil, current == wanted, let old = self.buffer { self.buffer = buffer; sink.open(buffer); return old.finish() }
        if self.buffer != nil { stop() }
        self.buffer = buffer; sink.open(buffer)
        var setup = wanted
        if let r = ready, r.setup == setup, (try? r.engine.start()) != nil { run(r.engine); current = setup; return check() }
        ready = nil
        // Pressed before the set-up was done: speech matters more than the sound cancelling.
        if preparing != nil || !Self.isCalm { setup.cancels = false }
        // A Mac on which the sound cancelling does not start still has to hear every word.
        do { try open(setup) } catch where setup.cancels { setup.cancels = false; try open(setup) }
        check()
    }

    private func open(_ setup: Setup) throws {
        let e = try Self.build(setup, sink)
        try e.start(); run(e); current = setup
        if keepsReady, setup.cancels == cancelsPlayback { ready = (e, setup) }
    }

    private func run(_ e: AVAudioEngine) {
        engine = e; format = e.inputNode.outputFormat(forBus: 0)
        // A headset was plugged in or removed: carry on with the new default microphone.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: e, queue: .main) { [weak self] _ in self?.reopen() }
    }

    private func reopen(restarts: Bool = true) {
        guard let e = engine else { return }
        // The same devices as before: the engine only has to go on.
        if restarts, current == wanted || current?.cancels == false && current?.input == wanted.input, format == e.inputNode.outputFormat(forBus: 0),
           e.isRunning || (try? e.start()) != nil { sink.open(buffer); return check() }
        close(); ready = nil; Self.changed = Date(); settle()
        // Without sound cancelling for the rest of this dictation, because the old one is still adjusting.
        var setup = wanted; setup.cancels = false
        try? open(setup)
    }

    /// A prepared engine that went stale delivers nothing; then a fresh one takes over.
    private func check() {
        let e = engine
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, let e, self.engine === e, !self.sink.hasSound else { return }
            self.reopen(restarts: false)
        }
    }

    private static func build(_ setup: Setup, _ sink: Sink) throws -> AVAudioEngine {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if setup.cancels, (try? input.setVoiceProcessingEnabled(true)) != nil {
            // Other apps keep playing at (almost) full volume.
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        if setup.chosen, let unit = input.audioUnit {
            var id = setup.input
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
              let single = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: single, to: mono)
        else { DispatchQueue.main.async { retire(engine) }; throw NSError(domain: "Speechfield", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone found."]) }
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { pcm, _ in
            // Voice processing can deliver several channels; the first one is the cleaned voice.
            guard let pcm = Self.firstChannel(pcm, single) else { return }
            let capacity = AVAudioFrameCount(Double(pcm.frameLength) * 16000 / format.sampleRate) + 64
            guard let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: capacity) else { return }
            var given = false
            converter.convert(to: out, error: nil) { _, status in
                if given { status.pointee = .noDataNow; return nil }
                given = true; status.pointee = .haveData; return pcm
            }
            if out.frameLength > 0 {
                sink.append(Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength))))
            }
        }
        engine.prepare()
        return engine
    }

    private static func firstChannel(_ b: AVAudioPCMBuffer, _ f: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let from = b.floatChannelData, let out = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: b.frameLength) else { return nil }
        out.frameLength = b.frameLength
        let step = b.stride
        cblas_scopy(Int32(b.frameLength), from[0], Int32(step), out.floatChannelData![0], 1)
        return out
    }

    private func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.stop()
        if let engine, engine !== ready?.engine { engine.inputNode.removeTap(onBus: 0) }
        engine = nil
    }

    func stop() {
        Self.testRun += 1
        guard buffer != nil else { return }
        close(); sink.open(nil); buffer?.finish(); buffer = nil
        ready?.engine.prepare(); prepare()
    }
}
