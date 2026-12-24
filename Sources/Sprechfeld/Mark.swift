import AppKit

/// The app's mark: a text cursor with sound on both sides.
enum Mark {
    static func draw(in r: NSRect, color: NSColor) {
        color.setFill()
        let u = r.width / 18
        func bar(_ x: CGFloat, _ h: CGFloat, _ w: CGFloat = 1.7) {
            NSBezierPath(roundedRect: NSRect(x: r.midX + x * u - w * u / 2, y: r.midY - h * u / 2, width: w * u, height: h * u),
                         xRadius: w * u / 2, yRadius: w * u / 2).fill()
        }
        bar(0, 14, 1.6)
        for y: CGFloat in [-7, 7] {
            NSBezierPath(roundedRect: NSRect(x: r.midX - 2.4 * u, y: r.midY + (y > 0 ? 5.6 : -7) * u, width: 4.8 * u, height: 1.4 * u),
                         xRadius: 0.7 * u, yRadius: 0.7 * u).fill()
        }
        for s: CGFloat in [-1, 1] { bar(s * 4.4, 7); bar(s * 7.4, 3.4) }
    }
    /// Red while dictating. Not a tinted template: macOS draws those black on a dark menu bar.
    static func menuBar(recording: Bool = false, update: Bool = false) -> NSImage {
        let i = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { draw(in: $0, color: recording ? .systemRed : .black); if update { (recording ? NSColor.systemRed : .black).setFill(); NSBezierPath(ovalIn: NSRect(x: 13.5, y: 0, width: 4.5, height: 4.5)).fill() }; return true }
        i.isTemplate = !recording; i.accessibilityDescription = update ? "Speechfield, update available" : "Speechfield"; return i
    }
    static func appIcon(_ side: CGFloat) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(side), pixelsHigh: Int(side), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let box = NSRect(x: 0, y: 0, width: side, height: side).insetBy(dx: side * 0.098, dy: side * 0.098)
        let shape = NSBezierPath(roundedRect: box, xRadius: box.width * 0.225, yRadius: box.width * 0.225)
        NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.38, blue: 0.40, alpha: 1),
                   ending: NSColor(srgbRed: 0.05, green: 0.22, blue: 0.27, alpha: 1))!.draw(in: shape, angle: -90)
        draw(in: box.insetBy(dx: box.width * 0.2, dy: box.width * 0.2), color: NSColor(srgbRed: 0.96, green: 0.97, blue: 0.94, alpha: 1))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
}
