import AVFoundation

final class Microphone {
    private var engine: AVAudioEngine?
    private var observer: NSObjectProtocol?
    private var buffer: AudioBuffer16k?
    /// Chosen microphone; nil or an unplugged one means the system default.
    var deviceUID: String?
    /// Removes whatever this Mac is playing from the microphone signal, as video calls do.
    var cancelsPlayback = true

    static func requestAccess() async -> Bool { await AVCaptureDevice.requestAccess(for: .audio) }

    func start(into buffer: AudioBuffer16k) throws {
        self.buffer = buffer
        try open()
    }

    private func open() throws {
        guard let buffer else { return }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        if cancelsPlayback, (try? input.setVoiceProcessingEnabled(true)) != nil {
            // Other apps keep playing at (almost) full volume.
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        if let deviceUID, var id = InputDevice.all.first(where: { $0.uid == deviceUID })?.id, let unit = input.audioUnit {
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &id, UInt32(MemoryLayout<AudioDeviceID>.size))
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false),
              let single = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: single, to: mono)
        else { throw NSError(domain: "Speechfield", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone found."]) }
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
                buffer.append(Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength))))
            }
        }
        engine.prepare()
        try engine.start()
        self.engine = engine
        // A headset was plugged in or removed: carry on with the new default microphone.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            self?.close(); try? self?.open()
        }
    }

    private static func firstChannel(_ b: AVAudioPCMBuffer, _ f: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let from = b.floatChannelData, let out = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: b.frameLength) else { return nil }
        out.frameLength = b.frameLength
        let step = b.stride
        for i in 0..<Int(b.frameLength) { out.floatChannelData![0][i] = from[0][i * step] }
        return out
    }

    private func close() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop(); engine = nil
    }

    func stop() { close(); buffer?.finish(); buffer = nil }
}
