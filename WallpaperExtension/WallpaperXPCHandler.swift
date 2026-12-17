import AppKit
import CoreVideo
import Foundation
import IOSurface
import QuartzCore

private func property(_ name: String, in value: Any, depth: Int = 0) -> Any? {
    guard depth < 6 else { return nil }
    for child in Mirror(reflecting: value).children {
        if child.label == name { return child.value }
        if let found = property(name, in: child.value, depth: depth + 1) { return found }
    }
    return nil
}
private func caseName(_ value: Any) -> String {
    let mirror = Mirror(reflecting: value)
    return (mirror.displayStyle == .enum ? mirror.children.first?.label : nil) ?? String(describing: value)
}
private func wallpaperIdentity(_ value: Any?, depth: Int = 0) -> String? {
    guard let value, depth < 8 else { return nil }
    if let id = value as? UUID { return id.uuidString }
    for child in Mirror(reflecting: value).children {
        if let found = wallpaperIdentity(child.value, depth: depth + 1) { return found }
    }
    return nil
}
enum SurfaceState {
    static var locked = false
    static var mode = "default"
    static var observers: [NSObjectProtocol] = []
}
private final class RemoteSurface {
    let context: CAContext
    let root = CALayer()
    let video: VideoSurface
    let session: URLSession
    private var timer: Timer?
    private static var streams: [UInt32: VideoSurface] = [:]
    private static var appContexts: [UInt32: CAContext] = [:]
    init?(size: CGSize, scale: CGFloat, preview: Bool, display: UInt32) {
        guard let context = CAContext.remoteContext() as? CAContext, context.contextId != 0 else {
            return nil
        }
        self.context = context
        root.frame = CGRect(origin: .zero, size: size)
        root.contentsScale = scale
        root.backgroundColor = NSColor.black.cgColor
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 3
        config.httpMaximumConnectionsPerHost = 1
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: config)
        let ownsStream: Bool
        if let shared = Self.streams[display] {
            video = shared
            shared.attach(root: root, contextID: context.contextId)
            ownsStream = false
        } else {
            video = VideoSurface(
                root: root, contextID: context.contextId, session: session, control: ["running": false])
            Self.streams[display] = video
            ownsStream = true
            if let appContext = CAContext.remoteContext() as? CAContext, appContext.contextId != 0 {
                let appRoot = CALayer()
                appRoot.frame = root.bounds
                appRoot.contentsScale = scale
                appRoot.backgroundColor = NSColor.black.cgColor
                video.attach(root: appRoot, contextID: appContext.contextId)
                appContext.layer = appRoot
                Self.appContexts[display] = appContext
                video.desktopContextID = appContext.contextId
            }
        }
        context.layer = root
        CATransaction.flush()
        if ownsStream {
            video.refresh()
            timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                self?.video.refresh()
            }
            timer?.tolerance = 0.3
        }
        if SurfaceState.observers.isEmpty {
            let center = DistributedNotificationCenter.default()
            for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)]
            {
                SurfaceState.observers.append(
                    center.addObserver(forName: NSNotification.Name(name), object: nil, queue: .main) { _ in
                        SurfaceState.locked = locked
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                            WallpaperXPCHandler.refresh()
                        }
                    })
            }
        }
    }
    deinit {
        timer?.invalidate()
        session.invalidateAndCancel()
    }
}
final class WallpaperXPCHandler: NSObject, WallpaperExtensionXPCProtocol {
    var agentProxy: (any WallpaperExtensionProxyXPCProtocol)?
    private static var surfaces: [String: RemoteSurface] = [:]
    private var surface: RemoteSurface?
    static func refresh() { for item in surfaces.values { item.video.refresh() } }
    func acquire(withId id: Any?, request: Any?, reply: @escaping (Any?, Error?) -> Void) {
        DispatchQueue.main.async {
            let size =
                request.flatMap { property("size", in: $0) as? CGSize } ?? NSScreen.main?.frame.size
                ?? CGSize(width: 1920, height: 1080)
            let scale = request.flatMap { property("scaleFactor", in: $0) as? CGFloat } ?? 1
            let display = request.flatMap { property("directDisplayID", in: $0) as? UInt32 } ?? 0
            let preview = request.flatMap { property("isPreview", in: $0) as? Bool } ?? false
            let key = "\(display)-\(preview)-\(wallpaperIdentity(id) ?? "fallback")"
            if let cached = Self.surfaces[key] {
                self.surface = cached
            } else if let created = RemoteSurface(
                size: size, scale: scale, preview: preview, display: display)
            {
                Self.surfaces[key] = created
                self.surface = created
            }
            guard let surface = self.surface,
                let response = createRemoteContextXPC(contextId: surface.context.contextId)
            else {
                reply(nil, appError("Video surface unavailable."))
                return
            }
            reply(response, nil)
        }
    }
    func update(withId id: Any?, request: Any?, reply: @escaping (Error?) -> Void) {
        let mode = request.flatMap { property("presentationMode", in: $0) }.map(caseName)
        DispatchQueue.main.async {
            if let mode, SurfaceState.mode != mode.lowercased() {
                SurfaceState.mode = mode.lowercased()
                for item in Self.surfaces.values { item.video.restoreSurfaces() }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { Self.refresh() }
        }
        reply(nil)
    }
    func invalidate(withId id: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func snapshot(withId id: Any?, reply: @escaping (Any?, Error?) -> Void) {
        DispatchQueue.main.async {
            guard let item = self.surface ?? Self.surfaces.values.first, let image = item.video.snapshot()
            else {
                reply(nil, nil)
                return
            }
            let width = max(2, Int(item.root.bounds.width * item.root.contentsScale))
            let height = max(2, Int(item.root.bounds.height * item.root.contentsScale))
            guard
                let buffer = IOSurface(properties: [
                    .width: width, .height: height, .bytesPerElement: 4,
                    .pixelFormat: kCVPixelFormatType_32BGRA,
                ])
            else {
                reply(nil, nil)
                return
            }
            buffer.lock(options: [], seed: nil)
            if let ctx = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: buffer.bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue)
            {
                ctx.setFillColor(NSColor.black.cgColor)
                ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
                let x = CGFloat(width) / CGFloat(image.width)
                let y = CGFloat(height) / CGFloat(image.height)
                let scale = item.video.fit ? min(x, y) : max(x, y)
                let w = CGFloat(image.width) * scale
                let h = CGFloat(image.height) * scale
                ctx.draw(
                    image,
                    in: CGRect(x: (CGFloat(width) - w) / 2, y: (CGFloat(height) - h) / 2, width: w, height: h)
                )
            }
            buffer.unlock(options: [], seed: nil)
            reply(createSnapshotXPC(surface: buffer), nil)
        }
    }
    func provideSettingsViewModels(withContentTypes types: Any?, reply: @escaping (Any?, Error?) -> Void) {
        reply(makeSettings(), nil)
    }
    func addChoiceRequest(
        withChoiceRequest request: Any?, onBehalfOfProcess process: Any?,
        reply: @escaping (Any?, Error?) -> Void
    ) { reply(nil, nil) }
    func removeChoiceRequest(withChoiceRequest request: Any?, reply: @escaping (Error?) -> Void) {
        reply(nil)
    }
    func selectedChoicesDidChange(for id: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func invokeContextMenuAction(
        withMenuItemID item: Any?, groupItemID group: Any?, reply: @escaping (Error?) -> Void
    ) { reply(nil) }
    func isChoiceDownloaded(with choice: Any?, reply: @escaping (NSNumber?, Error?) -> Void) {
        reply(true, nil)
    }
    func download(withChoiceID choice: Any?, reply: (Error?) -> Void) -> Any? {
        reply(nil)
        return nil
    }
    func pauseDownload(for choice: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func cancelDownload(for choice: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func resumeDownload(for choice: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func removeDownload(for choice: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func migrateSelectedChoice(for id: Any?, reply: @escaping (Any?, Error?) -> Void) { reply(nil, nil) }
    func migrate(from old: Any?, to new: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func skipShuffledContent(withId id: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
    func canSkipShuffledContent(withId id: Any?, reply: @escaping (Bool, Error?) -> Void) {
        reply(false, nil)
    }
    func handleDebugRequest(for request: Any?, reply: @escaping (Any?, Error?) -> Void) { reply(nil, nil) }
    func handleNotification(withNamed name: Any?, reply: @escaping (Error?) -> Void) { reply(nil) }
}
private func makeSettings() -> AnyObject? {
    guard let poster = Bundle.main.url(forResource: "poster", withExtension: "png") else { return nil }
    let provider = ChoiceProviderID(rawValue: LoopDesk.providerID)
    let thumb = Thumbnail.image(url: poster)
    let choice = ChoiceID(
        id: "loopdesk",
        descriptor: ChoiceIDDescriptor(
            provider: provider, identifier: "loopdesk", files: [], configuration: Data("loopdesk".utf8)))
    let descriptor = ChoiceDescriptor(
        id: choice, provider: provider, identifier: "loopdesk", name: "LoopDesk",
        localizedDescription: "GIF and video wallpapers", thumbnail: thumb, isDownloaded: true,
        options: [])
    let item = SettingsItem(
        id: choice, localizedName: "LoopDesk", thumbnail: thumb, choice: descriptor, contentBadge: .video,
        showInTopLevel: true, sortOrder: 0, disposability: .none, contextMenu: nil)
    let group = SettingsGroup(
        id: GroupID(id: "loopdesk"), items: [item], localizedName: "LoopDesk", disposability: .none,
        sortOrder: 0, sortID: nil, allChoiceID: nil, shouldHideItemLabels: false, contextMenu: nil,
        thumbnail: nil)
    let model = SettingsViewModel(groups: [group], refreshPolicy: .default, isModificationDisabled: false)
    let shim = ShimViewModelsXPC(value: SettingsViewModels(desktop: model, screenSaver: model))
    guard let data = try? NSKeyedArchiver.archivedData(withRootObject: shim, requiringSecureCoding: false),
        let real = objc_getClass("WallpaperSettingsViewModelsXPC") as? AnyClass,
        let decoder = try? NSKeyedUnarchiver(forReadingFrom: data)
    else { return nil }
    decoder.requiresSecureCoding = false
    decoder.decodingFailurePolicy = .setErrorAndReturn
    decoder.setClass(real, forClassName: "ShimViewModelsXPC")
    let result = decoder.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
    decoder.finishDecoding()
    return result as AnyObject?
}
