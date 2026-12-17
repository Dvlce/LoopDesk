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
    private var desktop: NSWindow?
    private var hostedLayer: CALayer?
    private var hostedContextID: UInt32 = 0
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
        NotificationCenter.default.addObserver(
            self, selector: #selector(layout), name: NSApplication.didChangeScreenParametersNotification,
            object: nil)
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
        let legacyRenderer = !native.isEmpty && native["rendererVersion"] as? Int != 3
        guard !noWallpaper, store.selected != nil, !registration.isSelected() || legacyRenderer, !installing
        else { return }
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
        let visible = !pref.pauseWhenCovered || !desktopCovered()
        var assets: [String: URL] = [:]
        var control: [String: Any] = [
            "running": !stopped && store.selected != nil, "globalPause": pause, "desktopActive": visible,
            "locked": locked, "playbackRate": pref.speed, "fit": pref.fit,
            "maxFPS": onBattery ? pref.fpsBattery : pref.fpsAC,
        ]
        if let entry = store.selected {
            let variant = onBattery && pref.batterySaver && entry.batteryFile != nil
            let cap = onBattery ? pref.fpsBattery : pref.fpsAC
            let video = store.playable(entry, battery: variant, maxFPS: cap)
            let capped = video.lastPathComponent.hasPrefix(entry.id.uuidString + "-cap-")
            let token = "\(entry.id.uuidString)-\(variant ? "battery":"main")" + (capped ? "-fps\(cap)" : "")
            let path = "/media/\(token).mov"
            assets[path] = video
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
            let fresh = Date().timeIntervalSince1970 - (value["updated"] as? Double ?? 0) < 10
            let alive = (value["pid"] as? Int32).map { kill($0, 0) == 0 } ?? false
            let nextReady = fresh && alive && (value["videoReady"] as? Bool ?? false)
            let nextPlaying = nextReady && (value["playing"] as? Bool ?? false)
            if ready != nextReady { ready = nextReady }
            if playing != nextPlaying { playing = nextPlaying }
            if ready, let id = value["desktopContextID"] as? NSNumber, contextID != id.uint32Value {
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
        if !noWallpaper, !stopped, let selected = store.selected {
            attachDesktop(poster: store.thumbnail(selected))
            // Keep the icon cover ordered during the transition. macOS hides user-session
            // windows at lock completion; ordering it out early exposes Finder's icons.
            if !locked { layout() }
        }
    }
    func stop() {
        stopped = true
        server.update(control: ["running": false, "globalPause": true], assets: [:])
        desktop?.orderOut(nil)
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
    private func attachDesktop(poster: URL) {
        if desktop == nil {
            let window = NSWindow(
                contentRect: NSScreen.main!.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = NSView()
            window.contentView?.wantsLayer = true
            window.isReleasedWhenClosed = false
            window.isOpaque = true
            window.backgroundColor = .black
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            desktop = window
            NotificationCenter.default.addObserver(
                self, selector: #selector(desktopVisibilityChanged),
                name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        if ready, contextID != 0, let type = NSClassFromString("CALayerHost") as? CALayer.Type {
            if hostedContextID != contextID {
                let layer = hostedLayer ?? type.init()
                layer.setValue(NSNumber(value: contextID), forKey: "contextId")
                layer.frame = desktop?.contentView?.bounds ?? .zero
                layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
                if layer.superlayer == nil { desktop?.contentView?.layer?.addSublayer(layer) }
                hostedLayer = layer
                hostedContextID = contextID
            }
            hostedLayer?.isHidden = false
        } else if let image = NSImage(contentsOf: poster) {
            hostedLayer?.isHidden = true
            desktop?.contentView?.layer?.contentsGravity = .resizeAspectFill
            desktop?.contentView?.layer?.contents = image.cgImage(
                forProposedRect: nil, context: nil, hints: nil)
        }
    }
    @objc private func layout() {
        guard let desktop, !locked, !stopped else { return }
        let key: CGWindowLevelKey = store.document.preferences.hideIcons ? .desktopIconWindow : .desktopWindow
        desktop.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(key)) + 1)
        desktop.setFrame(NSScreen.main!.frame, display: true)
        hostedLayer?.frame = desktop.contentView?.bounds ?? .zero
        desktop.orderBack(nil)
    }
    var hostDiagnostics: [String: Any] {
        [
            "bounds": NSStringFromRect(hostedLayer?.bounds ?? .zero),
            "frame": NSStringFromRect(hostedLayer?.frame ?? .zero),
            "contextID": hostedContextID, "visible": desktop?.isVisible ?? false,
        ]
    }
    private func refreshHost() {
        guard !locked, let hostedLayer, hostedContextID != 0, !hostedLayer.isHidden else { return }
        hostedLayer.setValue(NSNumber(value: 0), forKey: "contextId")
        CATransaction.flush()
        hostedLayer.setValue(NSNumber(value: hostedContextID), forKey: "contextId")
        hostedLayer.setNeedsDisplay()
        CATransaction.flush()
    }
    @objc private func desktopVisibilityChanged() {
        if desktop?.occlusionState.contains(.visible) == true { refreshHost() }
    }
    @objc private func screenLock() {
        locked = true
        update()
    }
    @objc private func screenUnlock() {
        locked = false
        update()
        refreshHost()
    }
    @objc private func sleep() {
        sleeping = true
        update()
    }
    @objc private func wake() {
        sleeping = false
        update()
        refreshHost()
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
