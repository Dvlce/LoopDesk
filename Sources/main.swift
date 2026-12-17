import AppKit
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

func argument(_ name: String) -> String? {
    guard let i = CommandLine.arguments.firstIndex(of: name), i + 1 < CommandLine.arguments.count else {
        return nil
    }
    return CommandLine.arguments[i + 1]
}
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var store: LibraryStore!
    private var engine: PlaybackEngine!
    private var window: NSWindow?
    private var statusItem: NSStatusItem!
    private var menuTimer: Timer?
    private var snapshotTimer: Timer?
    private var didSnapshot = false
    private var restoring = false
    private var menuLanguage = ""
    private func tr(_ key: String) -> String {
        Strings.text(key, language: store.document.preferences.language)
    }
    private let galleryState = GalleryState()
    private var rootView: LibraryView {
        LibraryView(
            store: store, engine: engine, ui: galleryState, add: { [weak self] in self?.importFiles() },
            openFolder: { [weak self] in self?.openFolder() })
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        NSApp.setActivationPolicy(.accessory)
        do {
            let root = argument("--data-root").map { URL(fileURLWithPath: $0) }
            store = try LibraryStore(paths: AppPaths(root: root))
        } catch {
            let alert = NSAlert()
            alert.messageText = "LoopDesk"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        if let language = argument("--language") { store.setLanguage(language) }
        if CommandLine.arguments.contains("--enable-login") {
            do { try SMAppService.mainApp.register() } catch {
                store.errorMessage = error.localizedDescription
            }
        }
        engine = PlaybackEngine(store: store, noWallpaper: CommandLine.arguments.contains("--no-wallpaper"))
        store.onChange = { [weak self] in
            guard let self else { return }
            self.engine.activateSelection()
            self.updateMenu()
        }
        if let section = argument("--section").flatMap(Int.init) {
            galleryState.section = max(0, min(2, section))
        }
        makeMenu()
        makeApplicationMenu()
        engine.start()
        if let source = argument("--import") {
            let battery = argument("--battery").map { URL(fileURLWithPath: $0) }
            store.enqueue(
                URL(fileURLWithPath: source), battery: battery, title: argument("--title"), activate: true)
        } else if store.selected != nil {
            engine.activateSelection()
        }
        store.startWatching()
        if !CommandLine.arguments.contains("--background") { showLibrary() }
        menuTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            self?.updateMenu()
            self?.writeVerification()
        }
        menuTimer?.tolerance = 0.5
        if let path = argument("--screenshot") {
            snapshotTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                guard let self, !self.didSnapshot, !self.store.importing else { return }
                self.didSnapshot = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    self.capture(URL(fileURLWithPath: path))
                }
            }
        }
        if let seconds = argument("--quit-after").flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { NSApp.terminate(nil) }
        }
    }
    func applicationWillTerminate(_ notification: Notification) { engine?.stop() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showLibrary()
        return true
    }
    private func makeApplicationMenu() {
        let bar = NSMenu()
        let root = NSMenuItem()
        let menu = NSMenu()
        root.submenu = menu
        bar.addItem(root)
        add(menu, tr("openLibrary"), #selector(showLibrary), key: "l")
        add(menu, tr("addMenu"), #selector(importFiles), key: "o")
        menu.addItem(.separator())
        add(menu, tr("quit"), #selector(quit), key: "q")
        NSApp.mainMenu = bar
    }
    private func makeMenu() {
        menuLanguage = store.document.preferences.language
        if statusItem == nil {
            statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            statusItem.button?.image = NSImage(
                systemSymbolName: "play.rectangle.on.rectangle", accessibilityDescription: "LoopDesk")
        }
        let menu = NSMenu()
        menu.autoenablesItems = false
        let state = NSMenuItem(title: "LoopDesk", action: nil, keyEquivalent: "")
        state.tag = 100
        state.isEnabled = false
        menu.addItem(state)
        menu.addItem(.separator())
        add(menu, tr("openLibrary"), #selector(showLibrary), key: "l")
        add(menu, tr("addMenu"), #selector(importFiles), key: "o")
        add(menu, tr("folder"), #selector(openFolder))
        menu.addItem(.separator())
        add(menu, tr("pause"), #selector(pause), key: "p").tag = 101
        let speed = NSMenuItem(title: tr("speed"), action: nil, keyEquivalent: "")
        let choices = NSMenu()
        for percent in [100, 75, 50, 25] {
            let entry = add(choices, "\(percent)%", #selector(speed(_:)))
            entry.tag = percent
        }
        speed.submenu = choices
        menu.addItem(speed)
        add(menu, tr("login"), #selector(startup(_:))).tag = 102
        add(menu, tr("restore"), #selector(restore))
        menu.addItem(.separator())
        add(menu, tr("github"), #selector(github))
        add(menu, tr("quit"), #selector(quit), key: "q")
        statusItem.menu = menu
        updateMenu()
    }
    @discardableResult private func add(_ menu: NSMenu, _ title: String, _ action: Selector, key: String = "")
        -> NSMenuItem
    {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }
    private func updateMenu() {
        guard let menu = statusItem?.menu, store != nil, engine != nil else { return }
        if menuLanguage != store.document.preferences.language {
            makeApplicationMenu()
            makeMenu()
            return
        }
        menu.item(withTag: 100)?.title = engine.status
        menu.item(withTag: 101)?.title = store.document.preferences.paused ? tr("resume") : tr("pause")
        menu.item(withTag: 101)?.state = store.document.preferences.paused ? .on : .off
        menu.item(withTag: 102)?.state = SMAppService.mainApp.status == .enabled ? .on : .off
        if let speeds = menu.items.first(where: { $0.title == tr("speed") })?.submenu {
            for item in speeds.items {
                item.state =
                    abs(Double(item.tag) / 100 - store.document.preferences.speed) < 0.001 ? .on : .off
            }
        }
        statusItem.button?.toolTip = "LoopDesk · \(engine.status)"
    }
    @objc private func showLibrary() {
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1120, height: 760),
                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                backing: .buffered, defer: false)
            window.title = "LoopDesk"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.backgroundColor = NSColor(white: 0.035, alpha: 1)
            window.isReleasedWhenClosed = false
            window.minSize = NSSize(width: 930, height: 680)
            window.delegate = self
            window.contentView = NSHostingView(rootView: rootView)
            window.center()
            self.window = window
        }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        engine.update()
    }
    func windowWillClose(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        DispatchQueue.main.async { self.engine.update() }
    }
    @objc private func importFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.gif, .movie]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = tr("selectFiles")
        if panel.runModal() == .OK { for url in panel.urls { store.enqueue(url) } }
    }
    @objc private func openFolder() { NSWorkspace.shared.open(store.paths.library) }
    @objc private func pause() { store.togglePause() }
    @objc private func speed(_ sender: NSMenuItem) { store.setSpeed(Double(sender.tag) / 100) }
    @objc private func startup(_ sender: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
            updateMenu()
        } catch { store.errorMessage = error.localizedDescription }
    }
    @objc private func restore() { engine.restore() }
    @objc private func github() { NSWorkspace.shared.open(URL(string: "https://github.com/Dvlce/LoopDesk")!) }
    @objc private func quit() { NSApp.terminate(nil) }
    @MainActor private func capture(_ path: URL) {
        guard let view = window?.contentView else { return }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        if let png = bitmap.representation(using: .png, properties: [:]) { try? png.write(to: path) }
    }
    private func writeVerification() {
        guard let folder = argument("--verify").map({ URL(fileURLWithPath: $0) }) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let value: [String: Any] = [
            "pid": getpid(), "entries": store.document.wallpapers.count, "importing": store.importing,
            "progress": store.progress, "selected": store.selected?.title ?? "",
            "error": store.errorMessage ?? "", "noWallpaper": engine.noWallpaper, "ready": engine.ready,
            "contextID": engine.contextID, "playing": engine.playing, "library": store.paths.library.path,
            "status": engine.status, "desktopHost": engine.hostDiagnostics,
        ]
        if let data = try? JSONSerialization.data(
            withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
        {
            try? data.write(to: folder.appendingPathComponent("status.json"), options: .atomic)
        }
    }
}
let application = NSApplication.shared
let isolatedPreview = CommandLine.arguments.contains("--no-wallpaper") && argument("--data-root") != nil
if !isolatedPreview
    && NSRunningApplication.runningApplications(withBundleIdentifier: LoopDesk.bundleID).contains(where: {
        $0.processIdentifier != getpid() && kill($0.processIdentifier, 0) == 0
    })
{
    NSWorkspace.shared.openApplication(
        at: Bundle.main.bundleURL, configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    exit(0)
}
let delegate = AppDelegate()
application.delegate = delegate
application.run()
