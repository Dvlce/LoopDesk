import AVFoundation
import AppKit
import ObjectiveC
import QuartzCore

// Adapted from Phosphene's MIT-licensed remote video layer setup.
private func configureRemoteVideo(_ layer: AVSampleBufferDisplayLayer) {
    layer.isOpaque = true
    let selector = NSSelectorFromString("_setDisallowsVideoLayerDisplayCompositing:")
    if layer.responds(to: selector),
        let implementation = class_getMethodImplementation(type(of: layer), selector)
    {
        typealias Setter = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
        unsafeBitCast(implementation, to: Setter.self)(layer, selector, true)
    }
    var timebase: CMTimebase?
    if CMTimebaseCreateWithSourceClock(
        allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &timebase)
        == noErr, let timebase
    {
        CMTimebaseSetTime(timebase, time: CMClockGetTime(CMClockGetHostTimeClock()))
        CMTimebaseSetRate(timebase, rate: 1)
        layer.controlTimebase = timebase
    }
}

/// Native playback on the remote surface hosted by macOS.
/// The presentation mode never resets or seeks this player.
final class VideoSurface {
    private let root: CALayer
    private let contextID: UInt32
    private let session: URLSession
    private let videoLayer = AVSampleBufferDisplayLayer()
    private var layers: [UInt32: AVSampleBufferDisplayLayer] = [:]
    private let pump = FramePump()
    private var frameReady = false
    private var renderedFrames = 0
    private var recentSamples: [CMSampleBuffer] = []
    var desktopContextID: UInt32 = 0
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var localVideo: URL?
    private var identity = ""
    private var downloading = false
    private var pending = false
    private var lastControl: [String: Any] = [:]
    private var missed = 0
    private var itemObservation: NSKeyValueObservation?
    private var queueObservation: NSKeyValueObservation?
    private var switching = false
    private var generator: AVAssetImageGenerator?
    init(root: CALayer, contextID: UInt32, session: URLSession, control: [String: Any]) {
        self.root = root
        self.contextID = contextID
        self.session = session
        configureRemoteVideo(videoLayer)
        videoLayer.frame = root.bounds
        videoLayer.contentsScale = root.contentsScale
        videoLayer.videoGravity = .resizeAspectFill
        root.addSublayer(videoLayer)
        layers[contextID] = videoLayer
        pump.onFrame = { [weak self] sample in self?.display(sample) }
        apply(control)
    }
    func attach(root: CALayer, contextID: UInt32) {
        let layer = AVSampleBufferDisplayLayer()
        configureRemoteVideo(layer)
        layer.frame = root.bounds
        layer.contentsScale = root.contentsScale
        layer.videoGravity = fit ? .resizeAspect : .resizeAspectFill
        root.addSublayer(layer)
        layers[contextID] = layer
        if let sample = recentSamples.last { layer.enqueue(sample) }
    }
    private func display(_ sample: CMSampleBuffer) {
        recentSamples.append(sample)
        if recentSamples.count > 3 { recentSamples.removeFirst() }
        frameReady = true
        renderedFrames += 1
        for layer in layers.values {
            if layer.status == .failed { layer.flush() }
            if layer.isReadyForMoreMediaData { layer.enqueue(sample) }
        }
    }
    func refresh() {
        guard !pending else { return }
        pending = true
        session.dataTask(with: URL(string: LoopDesk.endpoint + "/control")!) { [weak self] data, _, _ in
            let state = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            DispatchQueue.main.async {
                guard let self else { return }
                self.pending = false
                if let state, state["running"] as? Bool != nil {
                    self.missed = 0
                    self.apply(state)
                } else {
                    self.missed += 1
                    if self.missed > 2 {
                        self.player?.pause()
                        self.pump.setActive(false, fps: 120)
                    }
                    self.publish()
                }
            }
        }.resume()
    }
    private func apply(_ state: [String: Any]) {
        lastControl = state
        let fit = state["fit"] as? Bool ?? false
        for layer in layers.values { layer.videoGravity = fit ? .resizeAspect : .resizeAspectFill }
        if let next = state["identity"] as? String, next != identity, !downloading,
            let text = state["videoURL"] as? String, let url = URL(string: text), url.host == "127.0.0.1",
            url.port == Int(LoopDesk.port)
        {
            let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("LoopDesk", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent(URL(fileURLWithPath: next).lastPathComponent)
            if FileManager.default.fileExists(atPath: file.path) {
                load(file, identity: next)
            } else {
                downloading = true
                session.downloadTask(with: url) { [weak self] temp, response, error in
                    var saved: URL?
                    if error == nil, (response as? HTTPURLResponse)?.statusCode == 200, let temp {
                        do {
                            try FileManager.default.moveItem(at: temp, to: file)
                            saved = file
                        } catch { extensionLog("Cached download save: \(error.localizedDescription)") }
                    }
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.downloading = false
                        if let saved {
                            self.load(saved, identity: next)
                            self.apply(self.lastControl)
                        } else {
                            extensionLog(
                                "Cached download failed: \(error?.localizedDescription ?? "HTTP response")")
                        }
                    }
                }.resume()
            }
        }
        // The sandbox can lose CGSession's lock key after the transition.
        // Use the host's latched lock/unlock notifications as the authority.
        let sessionLocked =
            (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool
            ?? false
        let locked =
            (state["locked"] as? Bool ?? false) || SurfaceState.locked || sessionLocked
            || ["locked", "idle"].contains(SurfaceState.mode)
        let asleep = CGDisplayIsAsleep(CGMainDisplayID()) != 0
        let active =
            state["running"] as? Bool == true && state["globalPause"] as? Bool != true && !asleep
            && (locked || state["desktopActive"] as? Bool == true)
        let requested = (state["playbackRate"] as? NSNumber)?.floatValue ?? 1
        let rate: Float = requested.isFinite ? max(0.25, min(1, requested)) : 1
        if active, !switching, let player, abs(player.rate - rate) > 0.001 { player.rate = rate }
        if !active, player?.rate != 0 { player?.pause() }
        pump.setActive(active && !switching, fps: (state["maxFPS"] as? Double) ?? 120)
        publish()
    }
    private func load(_ file: URL, identity: String) {
        let oldTime = player?.currentTime().seconds ?? 0
        let phase = oldTime.isFinite ? oldTime : 0
        self.identity = identity
        localVideo = file
        switching = true
        player?.pause()
        itemObservation?.invalidate()
        queueObservation?.invalidate()
        let queue = AVQueuePlayer()
        queue.isMuted = true
        queue.preventsDisplaySleepDuringVideoPlayback = false
        let source = AVPlayerItem(url: file)
        source.preferredForwardBufferDuration = 3
        looper = AVPlayerLooper(player: queue, templateItem: source)
        player = queue
        pump.attach(queue)
        queueObservation = queue.observe(\.currentItem, options: [.initial, .new]) {
            [weak self] observed, _ in
            guard let self, let item = observed.currentItem else { return }
            self.itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                guard item.status == .readyToPlay else { return }
                DispatchQueue.main.async {
                    guard let self, self.identity == identity else { return }
                    self.itemObservation?.invalidate()
                    self.itemObservation = nil
                    self.queueObservation?.invalidate()
                    self.queueObservation = nil
                    let duration = item.duration.seconds
                    let time =
                        duration.isFinite && duration > 0
                        ? phase.truncatingRemainder(dividingBy: duration) : 0
                    queue.seek(
                        to: CMTime(seconds: time, preferredTimescale: 120), toleranceBefore: .zero,
                        toleranceAfter: .zero
                    ) { _ in
                        DispatchQueue.main.async {
                            guard self.identity == identity else { return }
                            self.switching = false
                            self.apply(self.lastControl)
                        }
                    }
                }
            }
        }
        generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        generator?.appliesPreferredTrackTransform = true
        generator?.requestedTimeToleranceBefore = .zero
        generator?.requestedTimeToleranceAfter = .zero
        generator?.maximumSize = CGSize(width: 1280, height: 1280)
        if recentSamples.isEmpty, let image = snapshot(), let sample = FramePump.sample(image) {
            display(sample)
        }
        extensionLog("CACHED player created pid=\(getpid()) context=\(contextID) identity=\(identity)")
    }
    var fit: Bool { lastControl["fit"] as? Bool ?? false }
    func snapshot() -> CGImage? {
        guard let player, let generator else { return nil }
        let wanted = player.currentTime()
        var actual = CMTime.invalid
        let image = try? generator.copyCGImage(at: wanted, actualTime: &actual)
        extensionLog(
            "CACHED snapshot requested=\(wanted.seconds) actual=\(actual.seconds) context=\(contextID)")
        return image
    }
    private func publish() {
        let current = player?.currentTime().seconds ?? 0
        let value: [String: Any] = [
            "rendererVersion": 2,
            "pid": getpid(), "contextID": contextID, "desktopContextID": desktopContextID,
            "frameCount": renderedFrames, "presentationMode": SurfaceState.mode,
            "identity": identity,
            "videoReady": frameReady, "playerSeconds": current.isFinite ? current : 0,
            "playbackRate": player?.rate ?? 0, "requestedPlaybackRate": lastControl["playbackRate"] ?? 1,
            "playing": (player?.rate ?? 0) > 0, "timeControlStatus": player?.timeControlStatus.rawValue ?? 0,
            "waitReason": player?.reasonForWaitingToPlay?.rawValue ?? "",
            "locked": lastControl["locked"] as? Bool ?? SurfaceState.locked,
            "surfaceWidth": root.bounds.width, "surfaceHeight": root.bounds.height,
            "videoFrame": NSStringFromRect(videoLayer.frame),
            "videoHidden": videoLayer.isHidden, "videoOpacity": videoLayer.opacity,
            "videoAttached": videoLayer.superlayer === root,
            "fit": lastControl["fit"] as? Bool ?? false, "asleep": CGDisplayIsAsleep(CGMainDisplayID()) != 0,
            "updated": Date().timeIntervalSince1970,
            "duration": player?.currentItem?.duration.seconds.isFinite == true
                ? player!.currentItem!.duration.seconds : 0,
            "errors": [player?.error?.localizedDescription, looper?.error?.localizedDescription].compactMap {
                $0
            } + layers.values.compactMap { $0.error?.localizedDescription },
            "layerStatuses": layers.mapValues { $0.status.rawValue }.reduce(into: [String: Int]()) {
                $0[String($1.key)] = $1.value
            },
            "sourceIOSurface": pump.surfaceBacked,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) {
            let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try? data.write(to: folder.appendingPathComponent("playback.json"), options: .atomic)
        }
    }
    deinit {
        pump.setActive(false, fps: 120)
        player?.pause()
        itemObservation?.invalidate()
        queueObservation?.invalidate()
        videoLayer.removeFromSuperlayer()
    }
}
