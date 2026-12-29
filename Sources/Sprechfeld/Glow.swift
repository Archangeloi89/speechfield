import AppKit
import ApplicationServices

/// A soft blue shimmer over the words that may still change. It fades away once they are certain.
@MainActor final class Glow {
    let layer = CALayer()
    private let light = CAGradientLayer(), mask = CALayer()
    private var spots: [(rect: CGRect, layer: CALayer)] = []
    private var moving = false
    /// The app's own green blue, a clear blue and a breath of violet.
    private static let wave = [(0.12, 0.42, 1.0, 0.5), (0.2, 0.68, 0.95, 0.34), (0.3, 0.6, 1.0, 0.26), (0.42, 0.42, 1.0, 0.4)].map { NSColor(srgbRed: $0.0, green: $0.1, blue: $0.2, alpha: $0.3).cgColor }

    init() {
        light.startPoint = CGPoint(x: 0, y: 0.5); light.endPoint = CGPoint(x: 1, y: 0.5)
        light.mask = mask; layer.addSublayer(light); layer.masksToBounds = true
    }

    /// `rects` lie in a layer of this size, counted from its lower left corner.
    func show(_ rects: [CGRect], in size: CGSize) {
        CATransaction.begin(); CATransaction.setDisableActions(true); defer { CATransaction.commit() }
        if layer.bounds.size != size {
            layer.frame = CGRect(origin: .zero, size: size); mask.frame = layer.bounds
            // One wave is about as wide as a few words, however wide the field is.
            let wide = max(1, (size.width / 240).rounded(.up)) * 240
            light.frame = layer.bounds; light.colors = (0...Int(wide / 60)).map { Self.wave[$0 % 4] }
            light.startPoint = .init(x: 0, y: 0.5); light.endPoint = CGPoint(x: wide / max(1, size.width), y: 0.5); moving = false; light.removeAllAnimations()
        }
        var old = spots; spots = []
        for (k, r) in rects.enumerated() {
            // The newest word is the least certain and glows the most.
            let strength = Float(max(0.45, 1 - 0.2 * Double(rects.count - 1 - k)))
            if let i = old.firstIndex(where: { abs($0.rect.minX - r.minX) < 2 && abs($0.rect.midY - r.midY) < 3 }) {
                let s = old.remove(at: i).layer; fade(s, from: s.presentation()?.opacity ?? s.opacity, to: strength, 0.35); s.opacity = strength
                s.frame = r; s.shadowPath = Self.shape(s.bounds); spots.append((r, s))
            } else {
                let s = CALayer(); s.frame = r; s.opacity = strength
                s.shadowColor = .white; s.shadowOpacity = 1; s.shadowRadius = 3.5; s.shadowOffset = .zero; s.shadowPath = Self.shape(s.bounds)
                mask.addSublayer(s); fade(s, from: 0, to: strength, 0.18); spots.append((r, s))
            }
        }
        for (_, s) in old {
            fade(s, from: s.presentation()?.opacity ?? 1, to: 0, 0.55); s.opacity = 0
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { s.removeFromSuperlayer() }
        }
        move(!spots.isEmpty)
    }
    /// At once, for when the field has moved or is gone.
    func clear() { spots = []; mask.sublayers?.forEach { $0.removeFromSuperlayer() }; move(false) }

    /// Only the blur is drawn, so there is no edge anywhere and neighbours melt into one band.
    private static func shape(_ b: CGRect) -> CGPath { CGPath(rect: b.insetBy(dx: -1.5, dy: min(3, b.height / 5)), transform: nil) }
    private func fade(_ l: CALayer, from: Float, to: Float, _ seconds: Double) {
        let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = from; a.toValue = to; a.duration = seconds; a.timingFunction = .init(name: .easeOut); l.add(a, forKey: "fade")
    }
    private func move(_ on: Bool) {
        guard on != moving, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        moving = on
        guard on else { return DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { if !self.moving { self.light.removeAllAnimations() } } }
        let w = 240 / max(1, layer.bounds.width)
        for (key, p) in [("startPoint", light.startPoint), ("endPoint", light.endPoint)] {
            let a = CABasicAnimation(keyPath: key); a.fromValue = CGPoint(x: p.x - w, y: p.y); a.toValue = p; a.duration = 2.4; a.repeatCount = .infinity; light.add(a, forKey: key)
        }
    }
}

extension FieldTarget {
    /// Where the last words of the text stand on the screen, line by line. Empty where the app does not tell.
    func places(of end: String) -> [CGRect] {
        guard !end.isEmpty, let (holder, base) = holder(of: end) else { return [] }
        var words: [CGRect] = [], at = 0
        for part in end.split(separator: " ", omittingEmptySubsequences: false) {
            let n = part.utf16.count
            if n > 0, let r = Self.bounds(holder, base + at, n) { words.append(r) }
            at += n + 1
        }
        // Neighbours on the same line belong together.
        for i in words.indices.dropLast() where abs(words[i].midY - words[i + 1].midY) < 3 && words[i + 1].minX > words[i].maxX && words[i + 1].minX - words[i].maxX < 24 {
            words[i].size.width = words[i + 1].minX - words[i].minX
        }
        return words
    }
    private static func bounds(_ e: AXUIElement, _ from: Int, _ n: Int) -> CGRect? {
        var r = CFRange(location: from, length: n), v: CFTypeRef?, b = CGRect.zero
        guard AXUIElementCopyParameterizedAttributeValue(e, kAXBoundsForRangeParameterizedAttribute as CFString, AXValueCreate(.cfRange, &r)!, &v) == .success,
              let v, CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetValue(v as! AXValue, .cgRect, &b), b.width > 1, b.height > 4, b.height < 120 else { return nil }
        return b
    }
    /// Editors on web pages, such as Claude's, know the places only for the single pieces of text inside them.
    private func holder(of end: String) -> (AXUIElement, Int)? {
        let n = end.utf16.count
        if ends(with: end, within: 0), let v = Self.value(element, kAXSelectedTextRangeAttribute) {
            var c = CFRange()
            if AXValueGetValue(v as! AXValue, .cfRange, &c), Self.bounds(element, c.location - 1, 1) != nil { return (element, c.location - n) }
        }
        func length(_ e: AXUIElement) -> Int? {
            guard let t = Self.value(e, kAXValueAttribute) as? String, Self.alike(t).hasSuffix(Self.alike(end)) else { return nil }
            return t.utf16.count
        }
        if let p = piece, let l = length(p) { return (p, l - n) }
        var level = [element], seen = 0
        while !level.isEmpty, seen < 1500 {
            for e in level.reversed() where Self.value(e, kAXRoleAttribute) as? String == kAXStaticTextRole { if let l = length(e) { piece = e; return (e, l - n) } }
            seen += level.count
            level = level.flatMap { Self.value($0, kAXChildrenAttribute) as? [AXUIElement] ?? [] }
        }
        return nil
    }
}
