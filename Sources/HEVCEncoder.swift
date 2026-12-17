import AVFoundation
import AppKit
import VideoToolbox

/// Streaming hardware encoder for GIF frames. No array of decoded frames.
final class HEVCEncoder {
    private var session: VTCompressionSession!
    private let sink: Sink
    private let width: Int
    private let height: Int
    private var pool: CVPixelBufferPool!
    private var complete = false
    init(url: URL, width: Int, height: Int, fps: Double) throws {
        self.width = width
        self.height = height
        sink = Sink(url: url)
        guard !FileManager.default.fileExists(atPath: url.path) else {
            throw appError("Output video already exists.")
        }
        let attrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferCGImageCompatibilityKey as String: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:],
        ]
        guard CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool) == kCVReturnSuccess else {
            throw appError("Memoria video non disponibile.")
        }
        let result = VTCompressionSessionCreate(
            allocator: nil, width: Int32(width), height: Int32(height), codecType: kCMVideoCodecType_HEVC,
            encoderSpecification: [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true]
                as CFDictionary, imageBufferAttributes: attrs as CFDictionary, compressedDataAllocator: nil,
            outputCallback: { ref, _, status, _, sample in
                guard let ref else { return }
                Unmanaged<Sink>.fromOpaque(ref).takeUnretainedValue().accept(status, sample)
            }, refcon: Unmanaged.passUnretained(sink).toOpaque(), compressionSessionOut: &session)
        guard result == noErr, session != nil else {
            throw appError("Encoder HEVC hardware non disponibile (\(result)).")
        }
        for (key, value) in [
            (kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_HEVC_Main_AutoLevel as CFTypeRef),
            (kVTCompressionPropertyKey_RealTime, kCFBooleanFalse as CFTypeRef),
            (kVTCompressionPropertyKey_ExpectedFrameRate, NSNumber(value: fps)),
            (kVTCompressionPropertyKey_AverageBitRate, NSNumber(value: 3_000_000)),
            (kVTCompressionPropertyKey_MaxKeyFrameInterval, NSNumber(value: max(1, Int(fps * 2)))),
            (kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanTrue as CFTypeRef),
        ] {
            let code = VTSessionSetProperty(session, key: key, value: value)
            guard code == noErr else { throw appError("Opzione HEVC non supportata (\(code)).") }
        }
        guard VTCompressionSessionPrepareToEncodeFrames(session) == noErr else {
            throw appError("Preparazione HEVC non riuscita.")
        }
    }
    func append(_ image: CGImage, time: Double, duration: Double) throws {
        try sink.check()
        var buffer: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
            throw appError("Buffer video non disponibile.")
        }
        CVPixelBufferLockBaseAddress(buffer, [])
        guard
            let ctx = CGContext(
                data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else {
            CVPixelBufferUnlockBaseAddress(buffer, [])
            throw appError("Impossibile preparare il fotogramma.")
        }
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let result = VTCompressionSessionEncodeFrame(
            session, imageBuffer: buffer,
            presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 60000),
            duration: CMTime(seconds: duration, preferredTimescale: 60000), frameProperties: nil,
            sourceFrameRefcon: nil, infoFlagsOut: nil)
        guard result == noErr else { throw appError("Codifica del fotogramma non riuscita (\(result)).") }
    }
    func finish() throws {
        guard VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid) == noErr
        else { throw appError("Video incompleto.") }
        try sink.finish()
        complete = true
    }
    deinit {
        if let session { VTCompressionSessionInvalidate(session) }
        if !complete, sink.writer != nil {
            sink.writer?.cancelWriting()
            try? FileManager.default.removeItem(at: sink.url)
        }
    }
    private final class Sink {
        let url: URL
        var writer: AVAssetWriter?
        private var input: AVAssetWriterInput?
        private var error: Error?
        private let lock = NSLock()
        init(url: URL) { self.url = url }
        func accept(_ status: OSStatus, _ sample: CMSampleBuffer?) {
            lock.lock()
            defer { lock.unlock() }
            guard error == nil else { return }
            do {
                guard status == noErr, let sample, let format = CMSampleBufferGetFormatDescription(sample)
                else { throw appError("Encoder video non riuscito (\(status)).") }
                if writer == nil {
                    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
                    let input = AVAssetWriterInput(
                        mediaType: .video, outputSettings: nil, sourceFormatHint: format)
                    input.expectsMediaDataInRealTime = false
                    writer.add(input)
                    guard writer.startWriting() else {
                        throw writer.error ?? appError("Scrittura del video non riuscita.")
                    }
                    writer.startSession(atSourceTime: .zero)
                    self.writer = writer
                    self.input = input
                }
                guard let writer, let input else { throw appError("Encoder non pronto.") }
                let until = Date().addingTimeInterval(30)
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing, Date() < until else {
                        throw writer.error ?? appError("Scrittura video interrotta.")
                    }
                    Thread.sleep(forTimeInterval: 0.002)
                }
                guard input.append(sample) else { throw writer.error ?? appError("Fotogramma non salvato.") }
            } catch { self.error = error }
        }
        func check() throws {
            lock.lock()
            defer { lock.unlock() }
            if let error { throw error }
        }
        func finish() throws {
            try check()
            guard let writer, let input else { throw appError("Nessun fotogramma nella GIF.") }
            input.markAsFinished()
            let done = DispatchSemaphore(value: 0)
            writer.finishWriting { done.signal() }
            guard done.wait(timeout: .now() + 60) == .success, writer.status == .completed else {
                throw writer.error ?? appError("Salvataggio del video non riuscito.")
            }
        }
    }
}
