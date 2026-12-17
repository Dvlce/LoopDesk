import AppKit
import Combine
import IOKit.ps

final class PlaybackEngine: ObservableObject {
    @Published var contextID: UInt32 = 0
    @Published var ready = false
    @Published var status = Strings.text("ready")
    @Published var onBattery = false
    @Published var playing = false
    private func tr(_ key: String) -> String {
        Strings.text(key, language: store.document.preferences.language)
    }
    let noWallpaper: Bool
    private let store: LibraryStore
    private let server = LocalServer()
    private let registration: WallpaperRegistration
    private var timer: Timer?
    private var locked = false
    private var sleeping = false
    private var installing = false
    private var stopped = false
    private var native: [String: Any] = [:]
    init(store: LibraryStore, noWallpaper: Bool = false) {
        self.store = store
        self.noWallpaper = noWallpaper
        registration = WallpaperRegistration(support: store.paths.support)
        locked =
            (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool
            ?? false
    }
    func start() {
        server.failure = { [weak self] error in self?.store.errorMessage = error.localizedDescription }
        if !noWallpaper {
            do { try server.start() } catch { store.errorMessage = error.localizedDescription }
        }
        let center = DistributedNotificationCenter.default()
        center.addObserver(
            self, selector: #selector(screenLock), name: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil)
        center.addObserver(
            self, selector: #selector(screenUnlock), name: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(
            self, selector: #selector(sleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(
            self, selector: #selector(wake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        workspace.addObserver(
            self, selector: #selector(sleep), name: NSWorkspace.willSleepNotification, object: nil)
        workspace.addObserver(
            self, selector: #selector(wake), name: NSWorkspace.didWakeNotification, object: nil)
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.update() }
        timer?.tolerance = 0.5
        if let timer { RunLoop.main.add(timer, forMode: .common) }
        update()
    }
    func activateSelection() {
        if store.selected == nil {
            if !noWallpaper, registration.isSelected() { restore() } else { update() }
            return
        }
        stopped = false
        update()
        guard !noWallpaper, store.selected != nil, !registration.isSelected(), !installing else { return }
        installing = true
        status = tr("connecting")
        registration.install { [weak self] result in
            guard let self else { return }
            self.installing = false
            if case .failure(let error) = result {
                self.store.errorMessage = Strings.error(
                    error.localizedDescription, language: self.store.document.preferences.language)
            }
            self.update()
        }
    }
    func update() {
        let battery = Self.batteryPower()
        if onBattery != battery { onBattery = battery }
        let pref = store.document.preferences
        let thermal = ProcessInfo.processInfo.thermalState
        let pause =
            pref.paused || sleeping || ProcessInfo.processInfo.isLowPowerModeEnabled || thermal == .serious
            || thermal == .critical
        let visible = !desktopCovered()
        var assets: [String: URL] = [:]
        var control: [String: Any] = [
            "running": !stopped && store.selected != nil, "globalPause": pause, "desktopActive": visible,
            "locked": locked, "playbackRate": pref.speed, "fit": pref.fit,
        ]
        if let entry = store.selected {
            let variant = onBattery && pref.batterySaver && entry.batteryFile != nil
            let token = "\(entry.id.uuidString)-\(variant ? "battery":"main")"
            let path = "/media/\(token).mov"
            assets[path] = store.playable(entry, battery: variant)
            let poster = "/poster/\(entry.id.uuidString).png"
            assets[poster] = store.thumbnail(entry)
            control["identity"] = token + ".mov"
            control["videoURL"] = LoopDesk.endpoint + path
            control["posterURL"] = LoopDesk.endpoint + poster
            control["title"] = entry.title
        }
        server.update(control: control, assets: assets)
        if !noWallpaper, let data = try? Data(contentsOf: LoopDesk.nativeStatus),
            let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            native = value
            let nextReady = value["videoReady"] as? Bool ?? false
            let nextPlaying = value["playing"] as? Bool ?? false
            if ready != nextReady { ready = nextReady }
            if playing != nextPlaying { playing = nextPlaying }
            if ready, let id = value["contextID"] as? NSNumber, contextID != id.uint32Value {
                contextID = id.uint32Value
            }
            if let errors = value["errors"] as? [String], !errors.isEmpty {
                store.errorMessage = errors.joined(separator: "\n")
            }
        }
        let nextStatus: String
        if noWallpaper {
            nextStatus = tr("preview")
        } else if stopped {
            nextStatus = tr("restored")
        } else if store.selected == nil {
            nextStatus = tr("emptyStatus")
        } else if pref.paused {
            nextStatus = tr("paused")
        } else if sleeping {
            nextStatus = tr("screenOff")
        } else if pause {
            nextStatus = tr("powerPause")
        } else if locked {
            nextStatus = tr("locked")
        } else if !visible {
            nextStatus = tr("covered")
        } else {
            nextStatus = tr("playing")
        }
        if status != nextStatus { status = nextStatus }
    }
    func stop() {
        stopped = true
        server.update(control: ["running": false, "globalPause": true], assets: [:])
    }
    func restore() {
        do {
            try registration.restore()
            stop()
            status = tr("restored")
        } catch {
            store.errorMessage = Strings.error(
                error.localizedDescription, language: store.document.preferences.language)
        }
    }
    @objc private func screenLock() {
        locked = true
        update()
    }
    @objc private func screenUnlock() {
        locked = false
        update()
    }
    @objc private func sleep() {
        sleeping = true
        update()
    }
    @objc private func wake() {
        sleeping = false
        update()
    }
    static func batteryPower() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue()
        else { return true }
        return type as String != kIOPSACPowerValue
    }
    private func desktopCovered() -> Bool {
        guard let screen = NSScreen.main,
            let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
            let rows = CGWindowListCopyWindowInfo(
                [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let display = CGDisplayBounds(id.uint32Value)
        var remaining = [display]
        for row in rows {
            guard row[kCGWindowOwnerPID as String] as? Int32 != getpid(),
                row[kCGWindowLayer as String] as? Int == 0,
                (row[kCGWindowAlpha as String] as? Double ?? 1) > 0.95,
                let bounds = row[kCGWindowBounds as String] as? [String: Any],
                let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary), rect.width > 100,
                rect.height > 100
            else { continue }
            remaining = remaining.flatMap { r -> [CGRect] in
                let o = r.intersection(rect)
                if o.isNull || o.isEmpty { return [r] }
                return [
                    CGRect(x: r.minX, y: r.minY, width: r.width, height: o.minY - r.minY),
                    CGRect(x: r.minX, y: o.maxY, width: r.width, height: r.maxY - o.maxY),
                    CGRect(x: r.minX, y: o.minY, width: o.minX - r.minX, height: o.height),
                    CGRect(x: o.maxX, y: o.minY, width: r.maxX - o.maxX, height: o.height),
                ].filter { $0.width > 0 && $0.height > 0 }
            }
            if remaining.reduce(0, { $0 + $1.width * $1.height }) < display.width * display.height * 0.08 {
                return true
            }
        }
        return false
    }
}
