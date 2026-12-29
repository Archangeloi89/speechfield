import AppKit
import Combine
import SwiftUI

final class OverlayModel: ObservableObject {
    @Published var state = DictationSession.State()
    @Published var levels = [Float](repeating: 0, count: 5)
    @Published var notice: String?
    /// The app that is listening through Speechfield.
    @Published var guest: String?
    @Published var button: String?
    /// The main shortcut, for the hint on how to go on.
    var shortcut = ""
    var act: () -> Void = {}
    func push(_ l: Float) { levels = Array(levels.dropFirst()) + [l] }
}

/// A small pill. It only grows when something needs the user's attention.
struct OverlayView: View {
    @ObservedObject var model: OverlayModel
    var stop: () -> Void
    private var needsAttention: Bool { model.notice != nil || model.guest == nil && (model.state.target == nil && !model.state.searching || model.state.waiting > 0 || model.state.lost) }
    private var title: String {
        if let n = model.notice { return n }
        if let g = model.guest { return "Listening for \(g)" }
        guard let t = model.state.target else { return model.state.searching ? "Listening" : "Click into a text field" }
        if model.state.lost { return model.state.listening ? "Still listening, nothing is lost. Click back into the field, or press \(model.shortcut) in another one." : "Your words are kept. Click back into the field to insert them." }
        return model.state.waiting > 0 ? "Click back into \(t) to insert the text" : t
    }
    var body: some View {
        HStack(spacing: 8) {
            if model.notice == nil {
                HStack(spacing: 2) {
                    ForEach(0..<5, id: \.self) { i in
                        Capsule().fill(model.state.listening ? Color.red : Color.secondary)
                            .frame(width: 2.5, height: 3 + CGFloat(min(model.levels[i] * 120, 11)))
                    }
                }.frame(height: 14).animation(.easeOut(duration: 0.09), value: model.levels).accessibilityHidden(true).allowsHitTesting(false)
            }
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(needsAttention ? .primary : .secondary)
                .lineLimit(needsAttention ? 2 : 1).truncationMode(.tail).frame(maxWidth: needsAttention || model.guest != nil ? 260 : 110).fixedSize().allowsHitTesting(false)
            if model.notice != nil, let b = model.button { Button(b) { model.act() }.controlSize(.small) }
            if model.notice == nil {
                Button(action: stop) { Image(systemName: model.state.listening ? "stop.fill" : "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.borderless).help(model.guest != nil ? "Stop listening" : model.state.listening ? "Stop dictation" : "Discard the waiting text")
                    .accessibilityLabel(model.guest != nil ? "Stop listening" : model.state.listening ? "Stop dictation" : "Discard the waiting text")
            }
        }
        .padding(.horizontal, 11).frame(minHeight: 26).background(DragArea()).background(.regularMaterial, in: Capsule()).help("Drag to move")
    }
}

/// Everything on the pill except its button moves it.
struct DragArea: NSViewRepresentable {
    static var onDrop: (() -> Void)?
    final class Area: NSView {
        private var from: (mouse: NSPoint, origin: NSPoint)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
        private func mouse(_ e: NSEvent) -> NSPoint { window!.convertPoint(toScreen: e.locationInWindow) }
        override func mouseDown(with e: NSEvent) { from = (mouse(e), window!.frame.origin); NSCursor.closedHand.push() }
        override func mouseDragged(with e: NSEvent) {
            guard let f = from else { return }
            let m = mouse(e); window!.setFrameOrigin(NSPoint(x: f.origin.x + m.x - f.mouse.x, y: f.origin.y + m.y - f.mouse.y))
        }
        override func mouseUp(with e: NSEvent) { guard from != nil else { return }; from = nil; NSCursor.pop(); DragArea.onDrop?() }
    }
    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ v: Area, context: Context) {}
}

/// Sits centred under the menu bar, or wherever it was dragged, and never takes the keyboard from the text field.
final class Overlay {
    let model = OverlayModel()
    let panel: NSPanel
    private let host: NSHostingView<OverlayView>
    private var anchor = NSPoint.zero      // middle of the top edge
    private var hide: DispatchWorkItem?
    private var watch: [Any] = []
    /// While another app listens, the pill never goes away: after a notice it shows that again.
    var guest: (() -> Void)?
    private let key = "pillTopCenter"

    init(stop: @escaping () -> Void) {
        host = NSHostingView(rootView: OverlayView(model: model, stop: stop))
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 140, height: 26),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.becomesKeyOnlyIfNeeded = true; panel.isMovableByWindowBackground = false
        host.sizingOptions = .intrinsicContentSize
        panel.contentView = host
        DragArea.onDrop = { [weak self] in
            guard let self else { return }
            self.anchor = NSPoint(x: self.panel.frame.midX, y: self.panel.frame.maxY)
            UserDefaults.standard.set(NSStringFromPoint(self.anchor), forKey: self.key)
        }
        watch.append(model.$state.map { _ in }.merge(with: model.$notice.map { _ in }, model.$guest.map { _ in }).sink { [weak self] in for wait in [0, 0.06] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self?.fit() } } })
    }

    /// The middle of the top edge stays put while the pill changes its width.
    private func fit() {
        let size = host.fittingSize
        guard panel.isVisible, size != panel.frame.size || abs(panel.frame.midX - anchor.x) > 1, NSEvent.pressedMouseButtons == 0 else { return }
        place(size, top: anchor)
    }
    private func place(_ size: NSSize, top: NSPoint) {
        anchor = top
        panel.setFrame(NSRect(x: (top.x - size.width / 2).rounded(), y: top.y - size.height, width: size.width, height: size.height), display: true)
        panel.invalidateShadow()
    }

    func show() {
        hide?.cancel(); model.notice = nil; model.button = nil
        if !panel.isVisible, let f = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            var top = NSPoint(x: f.midX, y: f.maxY - 8)
            if let s = UserDefaults.standard.string(forKey: key) {
                let p = NSPointFromString(s)
                if NSScreen.screens.contains(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(NSPoint(x: p.x, y: p.y - 13)) }) { top = p }
            }
            place(host.fittingSize, top: top)
        }
        if FieldTarget.testFront != nil { panel.alphaValue = 0; panel.ignoresMouseEvents = true }      // tests disturb nobody
        panel.orderFrontRegardless()
    }
    func close() { hide?.cancel(); if let guest { show(); guest() } else { panel.orderOut(nil) } }
    func notice(_ text: String, seconds: Double = 4, button: String? = nil, _ act: @escaping () -> Void = {}) {
        show(); model.act = act; model.button = button; model.state = .init(listening: false); model.notice = text
        let w = DispatchWorkItem { [weak self] in self?.close() }
        hide = w; DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }
}
