import AppKit
import SwiftUI

/// Draws the interface into PNG files, so the design can be checked without clicking through the app.
@MainActor func renderViews(to folder: URL) throws {
    _ = NSApplication.shared
    let c = Controller(); c.refresh()
    let m = OverlayModel(); m.levels = [0.02, 0.06, 0.1, 0.05, 0.03]
    m.state = .init(target: "Mail", tentative: "und ich bringe die Unterlagen mit")
    let k = OverlayModel(); k.levels = m.levels; k.shortcut = "⌥Space"; k.state = .init(target: "Claude", waiting: 40, lost: true)
    let n = OverlayModel(); n.notice = "Build 4 is available"; n.button = "Install"
    // Only invented content; run it with SPRECHFELD_HISTORY and SPRECHFELD_PROFILES set, so nobody's own data is drawn.
    let e = ProcessInfo.processInfo.environment
    guard e["SPRECHFELD_HISTORY"] != nil, e["SPRECHFELD_PROFILES"] != nil, e["SPRECHFELD_VOCABULARY"] != nil else { print("Set SPRECHFELD_HISTORY, SPRECHFELD_PROFILES and SPRECHFELD_VOCABULARY"); exit(1) }
    History.shared.record(UUID(), app: "Pages", text: "The garden project starts in March. First we clear the beds, then we plant the beans.")
    History.shared.record(UUID(), app: "Messages", text: "Ich bin um halb acht da, see you at the station.")
    History.shared.record(UUID(), app: "Notes", text: "Please check the latest draft before lunch.")
    History.shared.record(UUID(), app: "Mail", text: "Guten Morgen. Können wir das Treffen auf Donnerstag um halb vier verschieben?")
    for dark in [false, true] {
        for (name, view) in [("panel", AnyView(PanelView(c: c) {})), ("thanks", AnyView(PanelView(c: c) {})), ("overlay", AnyView(OverlayView(model: m) {}.padding(12))), ("kept", AnyView(OverlayView(model: k) {}.padding(12))), ("notice", AnyView(OverlayView(model: n) {}.padding(12))), ("voices", AnyView(VoicesView(c: c).frame(width: 500, height: 420))), ("history", AnyView(HistoryView().frame(width: 460, height: 380))), ("vocabulary", AnyView(VocabularyView().frame(width: 460, height: 360))), ("words", AnyView(VocabularyView(offer: WordList.read("```\nSpeechfield = speech field, speech shield\nOmarchy = oh marchy\nSiobhan\n```", into: Vocabulary.shared)).frame(width: 460, height: 360)))] {
            if name == "thanks" { Thanks.shared.preview() } else { Thanks.shared.panelOpens(quiet: false) }
            let host = NSHostingView(rootView: view.background(dark ? Color(white: 0.16) : Color(white: 0.96)))
            let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = host
            w.orderFrontRegardless(); RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            // Twice the size in points, sharp on every display.
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width * 2), pixelsHigh: Int(host.bounds.height * 2), bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            rep.size = host.bounds.size
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
            w.orderOut(nil)
        }
    }
}
