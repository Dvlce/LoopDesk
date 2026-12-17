import AVFoundation
import AppKit
import CoreVideo

/// Pulls IOSurface-backed frames from one native decoder. No JPEG or pixel-data copies.
final class FramePump {
    var onFrame: ((CMSampleBuffer) -> Void)?
    private var link: CVDisplayLink?
    private var output: AVPlayerItemVideoOutput?
    private weak var item: AVPlayerItem?
    private var observation: NSKeyValueObservation?
    private let lock = NSLock()
    private var scheduled = false
    private var lastScheduled = 0.0
    private var limit = 120.0
    private var active = false
    private(set) var surfaceBacked = false
    init() {
        var link: CVDisplayLink?
        if CVDisplayLinkCreateWithActiveCGDisplays(&link) == kCVReturnSuccess, let link {
            self.link = link
            CVDisplayLinkSetOutputCallback(
                link,
                { _, _, timestamp, _, _, pointer in
                    guard let pointer else { return kCVReturnSuccess }
                    let pump = Unmanaged<FramePump>.fromOpaque(pointer).takeUnretainedValue()
                    pump.schedule(Double(timestamp.pointee.hostTime) / CVGetHostClockFrequency())
                    return kCVReturnSuccess
                }, Unmanaged.passUnretained(self).toOpaque())
        }
    }
    func attach(_ player: AVPlayer) {
        observation?.invalidate()
        observation = player.observe(\.currentItem, options: [.initial, .new]) { [weak self] player, _ in
            DispatchQueue.main.async { [weak self, weak player] in
                guard let self, let player else { return }
                if self.item === player.currentItem, self.output != nil { return }
                if let output = self.output { self.item?.remove(output) }
                self.item = player.currentItem
                let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferIOSurfacePropertiesKey as String: [String: Bool](),
                ])
                output.suppressesPlayerRendering = true
                self.output = output
                self.item?.add(output)
            }
        }
    }
    func setActive(_ value: Bool, fps: Double) {
        lock.lock()
        limit = max(1, min(120, fps))
        lock.unlock()
        guard active != value else { return }
        active = value
        guard let link else { return }
        if value { CVDisplayLinkStart(link) } else { CVDisplayLinkStop(link) }
    }
    private func schedule(_ host: Double) {
        lock.lock()
        guard !scheduled, host - lastScheduled >= 0.95 / limit else {
            lock.unlock()
            return
        }
        scheduled = true
        lastScheduled = host
        lock.unlock()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            defer {
                self.lock.lock()
                self.scheduled = false
                self.lock.unlock()
            }
            guard self.active, let output = self.output else { return }
            let time = output.itemTime(forHostTime: host)
            guard output.hasNewPixelBuffer(forItemTime: time),
                let pixel = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil),
                let sample = Self.sample(pixel)
            else { return }
            self.surfaceBacked = CVPixelBufferGetIOSurface(pixel) != nil
            self.onFrame?(sample)
        }
    }
    static func sample(_ pixel: CVPixelBuffer) -> CMSampleBuffer? {
        var description: CMVideoFormatDescription?
        guard
            CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: kCFAllocatorDefault, imageBuffer: pixel, formatDescriptionOut: &description)
                == noErr,
            let description
        else { return nil }
        var timing = CMSampleTimingInfo(
            duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
            decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard
            CMSampleBufferCreateReadyWithImageBuffer(
                allocator: kCFAllocatorDefault, imageBuffer: pixel, formatDescription: description,
                sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
            let sample,
            let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true)
        else { return nil }
        let dictionary = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
        CFDictionarySetValue(
            dictionary, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
            Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        return sample
    }
    static func sample(_ image: CGImage) -> CMSampleBuffer? {
        var pixel: CVPixelBuffer?
        guard
            CVPixelBufferCreate(
                kCFAllocatorDefault, image.width, image.height, kCVPixelFormatType_32BGRA,
                [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferCGImageCompatibilityKey: true]
                    as CFDictionary, &pixel) == kCVReturnSuccess,
            let pixel
        else { return nil }
        CVPixelBufferLockBaseAddress(pixel, [])
        defer { CVPixelBufferUnlockBaseAddress(pixel, []) }
        guard
            let context = CGContext(
                data: CVPixelBufferGetBaseAddress(pixel), width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixel),
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return sample(pixel)
    }
    deinit {
        if let link { CVDisplayLinkStop(link) }
        observation?.invalidate()
    }
}
