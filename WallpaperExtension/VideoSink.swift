import AVFoundation
import AppKit
import ObjectiveC

struct SinkRecovery {
    private var blockedSince: TimeInterval?
    private var lastRecovery = -Double.infinity

    mutating func needsRecovery(at now: TimeInterval, ready: Bool, requiresFlush: Bool) -> Bool {
        if ready { blockedSince = nil } else if blockedSince == nil { blockedSince = now }
        let stalled = blockedSince.map { now - $0 >= 0.5 } ?? false
        guard requiresFlush || stalled, now - lastRecovery >= 1 else { return false }
        lastRecovery = now
        blockedSince = nil
        return true
    }
}

/// A bounded, real-time receiver. Recovery preserves the last image and player clock.
final class VideoSink {
    let layer: AVSampleBufferDisplayLayer
    private var health = SinkRecovery()
    private var latest: CMSampleBuffer?
    private var flushing = false
    private var observer: NSObjectProtocol?
    private var enqueued = 0
    private var recoveries = 0
    private var lastEnqueued: TimeInterval?
    private var firstEnqueued: TimeInterval?

    init(layer: AVSampleBufferDisplayLayer = AVSampleBufferDisplayLayer()) {
        self.layer = layer
        layer.isOpaque = true
        // Every input uses DisplayImmediately. Apple explicitly advises against
        // combining that mode with a control timebase or render synchronizer.
        layer.controlTimebase = nil
        // Adapted from Phosphene's MIT-licensed remote layer configuration.
        let selector = NSSelectorFromString("_setDisallowsVideoLayerDisplayCompositing:")
        if layer.responds(to: selector),
            let implementation = class_getMethodImplementation(type(of: layer), selector)
        {
            typealias Setter = @convention(c) (AnyObject, Selector, ObjCBool) -> Void
            unsafeBitCast(implementation, to: Setter.self)(layer, selector, true)
        }
        observer = NotificationCenter.default.addObserver(
            forName: AVSampleBufferVideoRenderer.requiresFlushToResumeDecodingDidChangeNotification,
            object: layer.sampleBufferRenderer, queue: .main
        ) { [weak self] _ in
            guard let self, self.layer.sampleBufferRenderer.requiresFlushToResumeDecoding else { return }
            self.restore()
        }
    }

    func enqueue(_ sample: CMSampleBuffer) {
        latest = sample
        guard !flushing else { return }
        let renderer = layer.sampleBufferRenderer
        let reset = health.needsRecovery(
            at: CACurrentMediaTime(), ready: renderer.isReadyForMoreMediaData,
            requiresFlush: renderer.requiresFlushToResumeDecoding || renderer.status == .failed)
        if reset {
            restore()
            return
        }
        guard renderer.isReadyForMoreMediaData else { return }
        renderer.enqueue(sample)
        enqueued += 1
        lastEnqueued = CACurrentMediaTime()
        if firstEnqueued == nil { firstEnqueued = lastEnqueued }
    }

    func checkHealth() {
        guard !flushing, latest != nil else { return }
        let now = CACurrentMediaTime()
        var empty = false
        if #available(macOS 14.4, *), let firstEnqueued, now - firstEnqueued > 0.5 {
            empty = layer.sampleBufferRenderer.displayedPixelBuffer() == nil
        }
        if health.needsRecovery(
            at: now, ready: layer.sampleBufferRenderer.isReadyForMoreMediaData,
            requiresFlush: empty || layer.sampleBufferRenderer.requiresFlushToResumeDecoding
                || layer.sampleBufferRenderer.status == .failed)
        {
            restore()
        }
    }

    func restore() {
        guard !flushing, latest != nil else { return }
        flushing = true
        recoveries += 1
        layer.sampleBufferRenderer.flush(removingDisplayedImage: false) { [weak self] in
            DispatchQueue.main.async {
                guard let self else { return }
                self.flushing = false
                if let sample = self.latest {
                    self.layer.sampleBufferRenderer.enqueue(sample)
                    self.enqueued += 1
                    self.lastEnqueued = CACurrentMediaTime()
                    if self.firstEnqueued == nil { self.firstEnqueued = self.lastEnqueued }
                    CATransaction.flush()
                }
            }
        }
    }

    var diagnostics: [String: Any] {
        var value: [String: Any] = [
            "enqueued": enqueued, "recoveries": recoveries, "flushing": flushing,
            "ready": layer.sampleBufferRenderer.isReadyForMoreMediaData,
            "requiresFlush": layer.sampleBufferRenderer.requiresFlushToResumeDecoding,
            "lastFrameAge": lastEnqueued.map { CACurrentMediaTime() - $0 } ?? -1,
        ]
        if #available(macOS 14.4, *) {
            value["hasDisplayedImage"] = layer.sampleBufferRenderer.displayedPixelBuffer() != nil
        }
        return value
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
}
