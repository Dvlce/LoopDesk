import AVFoundation
import AppKit
import QuartzCore

/// Native playback on the remote surface hosted by macOS.
/// The presentation mode never resets or seeks this player.
final class VideoSurface {
    private let root: CALayer
    private let contextID: UInt32
    private let session: URLSession
    private let videoLayer = AVPlayerLayer()
    private let transitionCover = CALayer()
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var localVideo: URL?
    private var identity = ""
    private var downloading = false
    private var pending = false
    private var lastControl: [String: Any] = [:]
    private var missed = 0
    private var readyObservation: NSKeyValueObservation?
    private var itemObservation: NSKeyValueObservation?
    private var queueObservation: NSKeyValueObservation?
    private var switching = false
    private var generator: AVAssetImageGenerator?
    init(root: CALayer, contextID: UInt32, session: URLSession, control: [String: Any]) {
        self.root = root
        self.contextID = contextID
        self.session = session
        videoLayer.frame = root.bounds
        videoLayer.contentsScale = root.contentsScale
        videoLayer.videoGravity = .resizeAspectFill
        root.addSublayer(videoLayer)
        transitionCover.frame = root.bounds
        transitionCover.contentsGravity = .resizeAspectFill
        transitionCover.isHidden = true
        root.addSublayer(transitionCover)
        apply(control)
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
                    if self.missed > 2 { self.player?.pause() }
                    self.publish()
                }
            }
        }.resume()
    }
    private func apply(_ state: [String: Any]) {
        lastControl = state
        let fit = state["fit"] as? Bool ?? false
        videoLayer.videoGravity = fit ? .resizeAspect : .resizeAspectFill
        transitionCover.contentsGravity = fit ? .resizeAspect : .resizeAspectFill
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
        publish()
    }
    private func load(_ file: URL, identity: String) {
        let oldTime = player?.currentTime().seconds ?? 0
        let phase = oldTime.isFinite ? oldTime : 0
        if let still = snapshot() {
            transitionCover.contents = still
            transitionCover.isHidden = false
        }
        self.identity = identity
        localVideo = file
        switching = true
        player?.pause()
        readyObservation?.invalidate()
        itemObservation?.invalidate()
        queueObservation?.invalidate()
        let queue = AVQueuePlayer()
        queue.isMuted = true
        queue.preventsDisplaySleepDuringVideoPlayback = false
        let source = AVPlayerItem(url: file)
        source.preferredForwardBufferDuration = 3
        looper = AVPlayerLooper(player: queue, templateItem: source)
        player = queue
        videoLayer.player = queue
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
                            if self.videoLayer.isReadyForDisplay { self.transitionCover.isHidden = true }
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
        readyObservation = videoLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) {
            [weak self] _, _ in
            DispatchQueue.main.async {
                if let self, !self.switching && self.videoLayer.isReadyForDisplay {
                    self.transitionCover.isHidden = true
                }
                self?.publish()
            }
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
            "pid": getpid(), "contextID": contextID, "presentationMode": SurfaceState.mode,
            "identity": identity,
            "videoReady": videoLayer.isReadyForDisplay, "playerSeconds": current.isFinite ? current : 0,
            "playbackRate": player?.rate ?? 0, "requestedPlaybackRate": lastControl["playbackRate"] ?? 1,
            "playing": (player?.rate ?? 0) > 0, "timeControlStatus": player?.timeControlStatus.rawValue ?? 0,
            "waitReason": player?.reasonForWaitingToPlay?.rawValue ?? "",
            "locked": lastControl["locked"] as? Bool ?? SurfaceState.locked,
            "surfaceWidth": root.bounds.width, "surfaceHeight": root.bounds.height,
            "videoFrame": NSStringFromRect(videoLayer.frame),
            "videoRect": NSStringFromRect(videoLayer.videoRect),
            "videoHidden": videoLayer.isHidden, "videoOpacity": videoLayer.opacity,
            "videoAttached": videoLayer.superlayer === root,
            "coverHidden": transitionCover.isHidden,
            "fit": lastControl["fit"] as? Bool ?? false, "asleep": CGDisplayIsAsleep(CGMainDisplayID()) != 0,
            "updated": Date().timeIntervalSince1970,
            "duration": player?.currentItem?.duration.seconds.isFinite == true
                ? player!.currentItem!.duration.seconds : 0,
            "errors": [player?.error?.localizedDescription, looper?.error?.localizedDescription].compactMap {
                $0
            },
        ]
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) {
            let folder = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            try? data.write(to: folder.appendingPathComponent("playback.json"), options: .atomic)
        }
    }
    deinit {
        player?.pause()
        readyObservation?.invalidate()
        itemObservation?.invalidate()
        queueObservation?.invalidate()
        videoLayer.removeFromSuperlayer()
    }
}
