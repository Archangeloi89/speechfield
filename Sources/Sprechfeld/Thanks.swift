import AppKit
import SwiftUI

/// Asks for support as Less Pull does: only inside the panel, when the user opens it, and only after some time of real use.
@MainActor final class Thanks: ObservableObject {
    static let shared = Thanks()
    static let page = URL(string: "https://speechfield.app/#support")!
    @Published private(set) var isShown = false
    private let prefs: UserDefaults
    private static let day = 86_400.0

    init(_ prefs: UserDefaults = .standard) { self.prefs = prefs }

    /// The first dictation begins the two weeks.
    func dictated(now: Date = Date()) {
        if prefs.object(forKey: "thanksSince") == nil { prefs.set(now, forKey: "thanksSince") }
        let n = prefs.integer(forKey: "dictations"); if n < 20 { prefs.set(n + 1, forKey: "dictations") }
    }

    /// The panel opens. Something more important in it, and the question waits.
    func panelOpens(quiet: Bool, now: Date = Date()) {
        isShown = quiet && isDue(now)
        guard isShown else { return }
        // Left unanswered three times is an answer, too.
        let seen = prefs.integer(forKey: "thanksSeen") + 1; prefs.set(seen, forKey: "thanksSeen")
        if seen >= 3 { postpone(now) }
    }
    private func isDue(_ now: Date) -> Bool {
        guard !prefs.bool(forKey: "thanksNever"), prefs.integer(forKey: "dictations") >= 20, let since = prefs.object(forKey: "thanksSince") as? Date else { return false }
        return now >= prefs.object(forKey: "thanksNext") as? Date ?? since + 14 * Self.day
    }
    /// A month, three, six, then once a year.
    private func postpone(_ now: Date) {
        let n = prefs.integer(forKey: "thanksLater"), days = [30.0, 90, 180, 365]
        prefs.set(now + days[min(n, 3)] * Self.day, forKey: "thanksNext"); prefs.set(n + 1, forKey: "thanksLater"); prefs.set(0, forKey: "thanksSeen")
    }

    func later(now: Date = Date()) {
        // The third look has already postponed it.
        if prefs.integer(forKey: "thanksSeen") > 0 { postpone(now) }
        isShown = false
    }
    func never() { prefs.set(true, forKey: "thanksNever"); isShown = false }
    func support(now: Date = Date(), open: Bool = true) {
        prefs.set(max(now + 180 * Self.day, prefs.object(forKey: "thanksNext") as? Date ?? now), forKey: "thanksNext"); prefs.set(0, forKey: "thanksSeen")
        isShown = false
        if open { NSWorkspace.shared.open(Self.page) }
    }
    /// For the design check.
    func preview() { isShown = true }
}

struct ThanksCard: View {
    @ObservedObject var thanks = Thanks.shared
    var close: () -> Void
    private let ember = Color(red: 0.93, green: 0.55, blue: 0.28)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Do you like Speechfield?").fontWeight(.semibold)
            Text("It is free, and it stays free. If it saves you some typing, you can support my work.\n— Jiri")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button { close(); thanks.support() } label: {
                    Label("Support", systemImage: "heart.fill").font(.callout.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).frame(height: 24).background(Color(red: 0.76, green: 0.36, blue: 0.12), in: RoundedRectangle(cornerRadius: 6)).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Opens speechfield.app")
                Button("Remind me later") { thanks.later() }
                Spacer(minLength: 0)
            }
            Button("Don’t show this again") { thanks.never() }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(ember.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(ember.opacity(0.25)))
    }
}
