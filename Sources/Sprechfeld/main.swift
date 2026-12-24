import AppKit
import AVFoundation
import FluidAudio

// Test mode: plays a recording into the real pipeline at real speed.
//   Sprechfeld --simulate file.wav [--pid N]
if let i = CommandLine.arguments.firstIndex(of: "--simulate") {
    setvbuf(stdout, nil, _IOLBF, 0)
    let args = CommandLine.arguments
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: args[i + 1]), commonFormat: .pcmFormatFloat32, interleaved: false)
    let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
    try file.read(into: pcm)
    let samples = Array(UnsafeBufferPointer(start: pcm.floatChannelData![0], count: Int(pcm.frameLength)))
    var target: FieldTarget?
    if let p = args.firstIndex(of: "--pid"), let pid = pid_t(args[p + 1]) {
        for _ in 0..<20 { if case .none = FieldTarget.current(pid: pid) { usleep(150_000) } else { break } }
        if args.contains("--back") { print("switch now"); sleep(3) }
        switch FieldTarget.current(pid: pid) {
        case .field(let f): target = f; print("target: \(f.appName)")
        case .password: print("password field, refused"); exit(2)
        case .none: print("no text field found"); exit(3)
        }
    }
    let session = DictationSession(target: target)
    let t0 = Date()
    session.log = { print(String(format: "%5.1fs ", Date().timeIntervalSince(t0)) + $0) }
    session.onEnd = { text, error in print("RESULT: \(text)"); if let error { print("ERROR: \(error)") }; History.shared.flush(); FullModel.shared.shutDown(); exit(error == nil ? 0 : 1) }
    if let v = ProcessInfo.processInfo.environment["SPRECHFELD_VOCABULARY"] { Vocabulary.shared.apply(Vocabulary.parse(try String(contentsOfFile: v, encoding: .utf8))) }
    if target == nil { session.discardOutput() }
    session.run(LiveTranscriber(), clean: true, useFull: !args.contains("--nano"))
    Thread.detachNewThread {
        for s in stride(from: 0, to: samples.count, by: 800) {
            session.audio.append(Array(samples[s..<min(s + 800, samples.count)])); usleep(50_000)
        }
        session.stopListening()
        sleep(12); print("text still waiting after 8 s"); session.abandon()
    }
    RunLoop.main.run()
}

// Test mode: Sprechfeld --file recording.m4a
if let i = CommandLine.arguments.firstIndex(of: "--file") {
    let t = Date()
    let out = try await FileTranscriber.transcribe(URL(fileURLWithPath: CommandLine.arguments[i + 1]), clean: true)
    print(String(format: "%.1fs ", Date().timeIntervalSince(t)) + out.path); FullModel.shared.shutDown(); exit(0)
}

// Build step: Sprechfeld --icon <iconset folder>
if let i = CommandLine.arguments.firstIndex(of: "--icon") {
    for (n, s) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
        let name = "icon_\(n)x\(n)\(s == 2 ? "@2x" : "").png"
        try Mark.appIcon(CGFloat(n * s)).representation(using: .png, properties: [:])!
            .write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]).appendingPathComponent(name))
    }
    exit(0)
}
// Design check: Sprechfeld --render <folder>
if let i = CommandLine.arguments.firstIndex(of: "--render") { try renderViews(to: URL(fileURLWithPath: CommandLine.arguments[i + 1])); exit(0) }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
