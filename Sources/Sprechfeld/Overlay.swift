import AppKit
import SwiftUI

final class OverlayModel: ObservableObject {
    @Published var state = DictationSession.State()
    @Published var levels = [Float](repeating: 0, count: 5)
    @Published var notice: String?
    func push(_ l: Float) { levels = Array(levels.dropFirst()) + [l] }
}

/// A small pill. It only grows when something needs the user's attention.
struct OverlayView: View {
    @ObservedObject var model: OverlayModel
    var stop: () -> Void
    private var needsAttention: Bool { model.notice != nil || model.state.target == nil || model.state.waiting > 0 }
    private var title: String {
        if let n = model.notice { return n }
        guard let t = model.state.target else { return "Click into a text field" }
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
                }.frame(height: 14).animation(.easeOut(duration: 0.09), value: model.levels).accessibilityHidden(true)
            }
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(needsAttention ? .primary : .secondary)
                .lineLimit(needsAttention ? 2 : 1).truncationMode(.tail).frame(maxWidth: needsAttention ? 260 : 110).fixedSize()
            if model.notice == nil {
                Button(action: stop) { Image(systemName: model.state.listening ? "stop.fill" : "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.borderless).help(model.state.listening ? "Stop dictation" : "Discard the waiting text")
                    .accessibilityLabel(model.state.listening ? "Stop dictation" : "Discard the waiting text")
            }
        }
        .padding(.horizontal, 11).frame(minHeight: 26).background(.regularMaterial, in: Capsule())
    }
}

/// Sits under the menu bar, or wherever it was dragged, and never takes the keyboard from the text field.
final class Overlay {
    let model = OverlayModel()
    private let panel: NSPanel
    private let host: NSHostingView<OverlayView>
    private var hide: DispatchWorkItem?
    private var watch: [Any] = []
    private var placing = false
    private let key = "pillPosition"

    init(stop: @escaping () -> Void) {
        host = NSHostingView(rootView: OverlayView(model: model, stop: stop))
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 140, height: 26),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.hasShadow = true
        panel.becomesKeyOnlyIfNeeded = true; panel.isMovableByWindowBackground = true
        panel.contentView = host
        watch.append(NotificationCenter.default.addObserver(forName: .init("NSWindowDidMoveNotification"), object: panel, queue: .main) { [weak self] _ in
            guard let self, !self.placing, NSEvent.pressedMouseButtons != 0 else { return }
            UserDefaults.standard.set(NSStringFromPoint(NSPoint(x: self.panel.frame.maxX, y: self.panel.frame.maxY)), forKey: self.key)
        })
        watch.append(model.objectWillChange.sink { [weak self] in DispatchQueue.main.async { self?.fit() } })
    }

    /// The top right corner stays put while the pill changes its width.
    private func fit() {
        let size = host.fittingSize
        guard panel.isVisible, size != panel.frame.size, NSEvent.pressedMouseButtons == 0 else { return }
        place(size, corner: NSPoint(x: panel.frame.maxX, y: panel.frame.maxY))
    }
    private func place(_ size: NSSize, corner: NSPoint) {
        placing = true
        panel.setFrame(NSRect(x: corner.x - size.width, y: corner.y - size.height, width: size.width, height: size.height), display: true)
        panel.invalidateShadow(); placing = false
    }

    func show() {
        hide?.cancel(); model.notice = nil
        if !panel.isVisible, let f = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame {
            var corner = NSPoint(x: f.maxX - 12, y: f.maxY - 8)
            if let s = UserDefaults.standard.string(forKey: key) {
                let p = NSPointFromString(s)
                if NSScreen.screens.contains(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(NSPoint(x: p.x - 20, y: p.y - 13)) }) { corner = p }
            }
            place(host.fittingSize, corner: corner)
        }
        panel.orderFrontRegardless()
    }
    func close() { hide?.cancel(); panel.orderOut(nil) }
    func notice(_ text: String, seconds: Double = 4) {
        show(); model.state = .init(listening: false); model.notice = text
        let w = DispatchWorkItem { [weak self] in self?.panel.orderOut(nil) }
        hide = w; DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }
}
