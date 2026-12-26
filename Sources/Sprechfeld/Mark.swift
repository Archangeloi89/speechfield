import AppKit

/// The app's mark: a text cursor with sound on both sides. The same outline as the website's icon, on a grid of 32.
enum Mark {
    /// `unit` is the size of one grid step.
    static func draw(at c: NSPoint, unit u: CGFloat, color: NSColor) {
        func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: c.x + x * u, y: c.y + y * u) }
        let cursor = NSBezierPath()
        // One continuous shape: the round ends of both serifs, and soft corners where they meet the stem.
        cursor.move(to: p(-3, 9))
        cursor.line(to: p(3, 9)); cursor.appendArc(withCenter: p(3, 8), radius: u, startAngle: 90, endAngle: -90, clockwise: true)
        cursor.line(to: p(2.6, 7)); cursor.appendArc(withCenter: p(2.6, 5.4), radius: 1.6 * u, startAngle: 90, endAngle: 180)
        cursor.line(to: p(1, -5.4)); cursor.appendArc(withCenter: p(2.6, -5.4), radius: 1.6 * u, startAngle: 180, endAngle: 270)
        cursor.line(to: p(3, -7)); cursor.appendArc(withCenter: p(3, -8), radius: u, startAngle: 90, endAngle: -90, clockwise: true)
        cursor.line(to: p(-3, -9)); cursor.appendArc(withCenter: p(-3, -8), radius: u, startAngle: 270, endAngle: 90, clockwise: true)
        cursor.line(to: p(-2.6, -7)); cursor.appendArc(withCenter: p(-2.6, -5.4), radius: 1.6 * u, startAngle: 270, endAngle: 0)
        cursor.line(to: p(-1, 5.4)); cursor.appendArc(withCenter: p(-2.6, 5.4), radius: 1.6 * u, startAngle: 0, endAngle: 90)
        cursor.line(to: p(-3, 7)); cursor.appendArc(withCenter: p(-3, 8), radius: u, startAngle: 270, endAngle: 90, clockwise: true)
        cursor.close()
        color.setFill(); cursor.fill()
        for (x, h) in [(-8.0, 4.0), (-4, 9), (4, 9), (8, 4)] {
            NSBezierPath(roundedRect: NSRect(origin: p(x - 1, -h / 2), size: NSSize(width: 2 * u, height: h * u)), xRadius: u, yRadius: u).fill()
        }
    }
    /// Red while dictating. Not a tinted template: macOS draws those black on a dark menu bar.
    static func menuBar(recording: Bool = false, update: Bool = false) -> NSImage {
        let i = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { draw(at: NSPoint(x: $0.midX, y: $0.midY), unit: 0.875, color: recording ? .systemRed : .black); if update { (recording ? NSColor.systemRed : .black).setFill(); NSBezierPath(ovalIn: NSRect(x: 13.5, y: 0, width: 4.5, height: 4.5)).fill() }; return true }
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
        draw(at: NSPoint(x: box.midX, y: box.midY), unit: box.width / 32, color: NSColor(srgbRed: 0.96, green: 0.97, blue: 0.94, alpha: 1))
        NSGraphicsContext.restoreGraphicsState()
        return rep
    }
}
