import AVFoundation
import AppKit
import ImageIO

struct ImportedMedia {
    let playable: URL
    let battery: URL?
    let thumbnail: URL
    let duration: Double
    let fps: Double
    let width: Int
    let height: Int
    let format: String
}
enum MediaImporter {
    static func cappedVariant(_ source: URL, to destination: URL, fps: Int, maxDimension: Int) throws {
        guard !FileManager.default.fileExists(atPath: destination.path) else { return }
        let temporary = destination.deletingLastPathComponent().appendingPathComponent("\(UUID()).mov")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try export(AVURLAsset(url: source), to: temporary, fps: Double(fps), maxWidth: maxDimension)
        try FileManager.default.moveItem(at: temporary, to: destination)
    }
    static let extensions: Set<String> = ["gif", "mov", "mp4", "m4v", "hevc"]
    static func prepare(
        _ source: URL, id: UUID, paths: AppPaths, battery: URL? = nil, progress: @escaping (Double) -> Void
    ) throws -> ImportedMedia {
        if source.pathExtension.lowercased() == "gif" {
            return try gif(source, id: id, paths: paths, progress: progress)
        }
        let asset = AVURLAsset(url: source)
        guard let track = asset.tracks(withMediaType: .video).first, asset.duration.seconds.isFinite,
            asset.duration.seconds > 0
        else { throw appError("Questo file non contiene un video leggibile. Usa GIF, MOV o MP4.") }
        let format = track.formatDescriptions.first as! CMFormatDescription
        let code = CMFormatDescriptionGetMediaSubType(format)
        let hevc = code == kCMVideoCodecType_HEVC || code == kCMVideoCodecType_HEVCWithAlpha
        var playable = source
        if !hevc {
            playable = paths.cache.appendingPathComponent("\(id)-main.mov")
            try export(
                asset, to: playable, fps: min(120, max(15, Double(track.nominalFrameRate))), maxWidth: 1920)
        }
        var alternate: URL? = nil
        if let battery {
            let dest = paths.cache.appendingPathComponent("\(id)-battery.mov")
            try FileManager.default.copyItem(at: battery, to: dest)
            alternate = dest
        } else if track.nominalFrameRate > 60.1 || track.naturalSize.width > 1920
            || track.naturalSize.height > 1920
        {
            let dest = paths.cache.appendingPathComponent("\(id)-battery.mov")
            try export(asset, to: dest, fps: min(60, max(15, Double(track.nominalFrameRate))), maxWidth: 1280)
            alternate = dest
        }
        let playableAsset = AVURLAsset(url: playable)
        let playableTrack = playableAsset.tracks(withMediaType: .video).first!
        let generator = AVAssetImageGenerator(asset: playableAsset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 900, height: 600)
        let image = try generator.copyCGImage(
            at: CMTime(seconds: min(1, asset.duration.seconds / 3), preferredTimescale: 600), actualTime: nil)
        let thumb = paths.thumbnails.appendingPathComponent("\(id).png")
        try png(image, to: thumb)
        progress(1)
        return ImportedMedia(
            playable: playable, battery: alternate, thumbnail: thumb,
            duration: playableAsset.duration.seconds, fps: Double(playableTrack.nominalFrameRate),
            width: Int(abs(playableTrack.naturalSize.applying(playableTrack.preferredTransform).width)),
            height: Int(abs(playableTrack.naturalSize.applying(playableTrack.preferredTransform).height)),
            format: "HEVC")
    }
    private static func gif(_ source: URL, id: UUID, paths: AppPaths, progress: @escaping (Double) -> Void)
        throws -> ImportedMedia
    {
        guard
            let decoder = CGImageSourceCreateWithURL(
                source as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else {
            throw appError("GIF non leggibile.")
        }
        let count = CGImageSourceGetCount(decoder)
        guard count > 0, let first = CGImageSourceCreateImageAtIndex(decoder, 0, nil) else {
            throw appError("La GIF non contiene fotogrammi.")
        }
        let scale = min(1, 1920 / Double(max(first.width, first.height)))
        let width = max(2, Int(Double(first.width) * scale) / 2 * 2)
        let height = max(2, Int(Double(first.height) * scale) / 2 * 2)
        var delays: [Double] = []
        for index in 0..<count {
            let properties = CGImageSourceCopyPropertiesAtIndex(decoder, index, nil) as? [String: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary as String] as? [String: Any]
            let delay =
                (gif?[kCGImagePropertyGIFUnclampedDelayTime as String] as? NSNumber)?.doubleValue
                ?? (gif?[kCGImagePropertyGIFDelayTime as String] as? NSNumber)?.doubleValue ?? 0.1
            delays.append(max(1.0 / 120, delay > 0 ? delay : 0.1))
        }
        let duration = delays.reduce(0, +)
        let output = paths.cache.appendingPathComponent("\(id)-main.mov")
        let encoder = try HEVCEncoder(
            url: output, width: width, height: height, fps: min(120, Double(count) / duration))
        var time = 0.0
        for index in 0..<count {
            try autoreleasepool {
                guard
                    let image = CGImageSourceCreateImageAtIndex(
                        decoder, index, [kCGImageSourceShouldCache: false] as CFDictionary)
                else {
                    throw appError("Fotogramma GIF danneggiato.")
                }
                try encoder.append(image, time: time, duration: delays[index])
                time += delays[index]
            }
            progress(Double(index + 1) / Double(count))
        }
        try encoder.finish()
        let thumb = paths.thumbnails.appendingPathComponent("\(id).png")
        try png(first, to: thumb)
        return ImportedMedia(
            playable: output, battery: nil, thumbnail: thumb, duration: duration,
            fps: Double(count) / duration, width: width, height: height, format: "GIF → HEVC")
    }
    private static func export(_ asset: AVAsset, to output: URL, fps: Double, maxWidth: Int) throws {
        guard let source = asset.tracks(withMediaType: .video).first else {
            throw appError("Nessun video nel file.")
        }
        let composition = AVMutableComposition()
        let track = composition.addMutableTrack(
            withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)!
        try track.insertTimeRange(source.timeRange, of: source, at: .zero)
        track.preferredTransform = source.preferredTransform
        let video = AVMutableVideoComposition(propertiesOf: composition)
        let size = video.renderSize
        let scale = min(1, Double(maxWidth) / max(size.width, size.height))
        video.renderSize = CGSize(
            width: max(2, floor(size.width * scale / 2) * 2),
            height: max(2, floor(size.height * scale / 2) * 2))
        video.sourceTrackIDForFrameTiming = kCMPersistentTrackID_Invalid
        video.frameDuration = CMTime(seconds: 1 / fps, preferredTimescale: 60000)
        if scale < 1 {
            let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
            layer.setTransform(
                source.preferredTransform.concatenating(CGAffineTransform(scaleX: scale, y: scale)), at: .zero
            )
            let instruction = AVMutableVideoCompositionInstruction()
            instruction.timeRange = CMTimeRange(start: .zero, duration: composition.duration)
            instruction.layerInstructions = [layer]
            video.instructions = [instruction]
        }
        guard
            let exporter = AVAssetExportSession(
                asset: composition, presetName: AVAssetExportPresetHEVCHighestQuality)
        else { throw appError("Conversione HEVC non disponibile.") }
        exporter.videoComposition = video
        exporter.outputURL = output
        exporter.outputFileType = .mov
        let done = DispatchSemaphore(value: 0)
        exporter.exportAsynchronously { done.signal() }
        guard done.wait(timeout: .now() + 600) == .success, exporter.status == .completed else {
            exporter.cancelExport()
            try? FileManager.default.removeItem(at: output)
            throw exporter.error ?? appError("Conversione video interrotta.")
        }
    }
    private static func png(_ image: CGImage, to url: URL) throws {
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw appError("Anteprima non disponibile.")
        }
        try data.write(to: url, options: .atomic)
    }
}
