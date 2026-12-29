import AppKit
import Combine
import SwiftUI

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let controller = Controller()
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private let clickAway = ClickAway()
    private var watch: AnyCancellable?

    func applicationDidFinishLaunching(_ n: Notification) {
        if Installation.settle() { return }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Mark.menuBar()
        item.button?.toolTip = "Speechfield"
        item.button?.target = self; item.button?.action = #selector(clicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        popover.behavior = .transient; popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: PanelView(c: controller) { [weak self] in self?.popover.performClose(nil) })
        (popover.contentViewController as? NSHostingController<PanelView>)?.sizingOptions = .preferredContentSize
        watch = controller.$dictating.combineLatest(Updater.shared.$available, controller.$guest).sink { [weak self] on, update, guest in self?.item.button?.image = Mark.menuBar(recording: on || guest != nil, update: update != nil) }
        controller.start()
    }

    func applicationWillTerminate(_ n: Notification) { History.shared.flush(); FullModel.shared.shutDown(); Updater.shared.discard() }

    func application(_ application: NSApplication, open urls: [URL]) {
        let files = urls.filter(\.isFileURL)
        if !files.isEmpty { controller.transcribe(files) }
        for u in urls { if u.host == "toggle" { controller.press() } }
    }

    @objc private func clicked() {
        controller.refresh()
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.modifierFlags.contains(.control) == true { return showMenu() }
        guard let b = item.button else { return }
        if popover.isShown { popover.performClose(nil) } else {
            Thanks.shared.panelOpens(quiet: !controller.dictating && !controller.needsAccessibility && !controller.needsMicrophone && Updater.shared.available == nil && Recordings.shared.progress == nil)
            popover.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            clickAway.start(icon: { [weak b] in b?.window?.frame }) { [weak self] in self?.popover.close() }
        }
    }

    func popoverDidClose(_ n: Notification) { clickAway.stop() }

    // MARK: Quick menu (right-click)

    private final class Action: NSObject {
        let run: () -> Void
        init(_ f: @escaping () -> Void) { run = f }
        @objc func fire() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: run) }
    }

    private func showMenu() {
        popover.performClose(nil)
        let c = controller, menu = NSMenu()
        func add(_ title: String, _ icon: String? = nil, on: Bool = false, enabled: Bool = true, to m: NSMenu? = nil, _ f: @escaping () -> Void) {
            let a = Action(f), i = NSMenuItem(title: title, action: enabled ? #selector(Action.fire) : nil, keyEquivalent: "")
            i.target = a; i.representedObject = a; i.state = on ? .on : .off
            if let icon { i.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil) }
            (m ?? menu).addItem(i)
        }
        func sub(_ title: String, _ icon: String) -> NSMenu {
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""), m = NSMenu()
            i.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil); i.submenu = m; menu.addItem(i); return m
        }
        if let r = Updater.shared.available {
            let u = Updater.shared
            add(u.status ?? (u.waiting ? "Update installs after this dictation" : "Install update (build \(r.build))"), "arrow.down.circle.fill", enabled: !u.isWorking && !u.waiting) { u.install() }
            menu.addItem(.separator())
        }
        add(c.dictating ? "Stop dictation" : "Start dictation", c.dictating ? "stop.fill" : "mic.fill") { c.toggle() }
        add("Copy last dictation", "doc.on.doc", enabled: !c.lastTranscript.isEmpty) { c.copyLast() }
        add("Transcribe recordings…", "waveform", enabled: Recordings.shared.progress == nil) { c.chooseFile() }
        menu.addItem(.separator())
        add(Models.shared.hasFull ? "GPU, best accuracy" : Models.shared.percent["full"].map { "GPU, downloading \($0)%" } ?? "GPU, best accuracy (\(Models.fullSize) download)", on: c.useFull) { c.useFull = true }
        add("Neural Engine, faster, low power", on: !c.useFull) { c.useFull = false }
        menu.addItem(.separator())
        let m = sub("Microphone", "mic")
        add("System default", on: c.microphoneName == "System default", to: m) { c.microphoneUID = "" }
        for d in c.microphones { add(d.name, on: d.uid == c.microphoneUID, to: m) { c.microphoneUID = d.uid } }
        add("History…", "clock") { c.showHistory() }
        add("Voices…", "person.wave.2") { c.showVoices() }
        add("Vocabulary…", "character.book.closed") { c.showVocabulary() }
        menu.addItem(.separator())
        add("Support my work…", "heart") { Thanks.shared.support() }
        add("Quit Speechfield") { NSApp.terminate(nil) }
        item.menu = menu; item.button?.performClick(nil); item.menu = nil
    }
}
