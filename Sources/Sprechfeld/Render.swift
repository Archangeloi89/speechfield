import AppKit
import SwiftUI

/// Draws the interface into PNG files, so the design can be checked without clicking through the app.
@MainActor func renderViews(to folder: URL) throws {
    _ = NSApplication.shared
    let c = Controller(); c.refresh()
    let m = OverlayModel(); m.levels = [0.02, 0.06, 0.1, 0.05, 0.03]
    m.state = .init(target: "Mail", tentative: "und ich bringe die Unterlagen mit")
    Vocabulary.shared.apply(Vocabulary.parse("Less Pull = Les Paul\nTAIS = Thais\nOmarchy"))
    History.shared.record(UUID(), app: "Notes", text: "Please check the latest build before lunch.")
    History.shared.record(UUID(), app: "Mail", text: "Guten Morgen. Können wir das Treffen auf Donnerstag um halb vier verschieben?")
    for dark in [false, true] {
        for (name, view) in [("panel", AnyView(PanelView(c: c) {})), ("overlay", AnyView(OverlayView(model: m) {}.padding(12))), ("voices", AnyView(VoicesView(c: c).frame(width: 500, height: 420))), ("history", AnyView(HistoryView().frame(width: 460, height: 380))), ("vocabulary", AnyView(VocabularyView().frame(width: 460, height: 360)))] {
            let host = NSHostingView(rootView: view.background(dark ? Color(white: 0.16) : Color(white: 0.96)))
            let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: host.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
            w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = host
            w.orderFrontRegardless(); RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
            w.orderOut(nil)
        }
    }
}
