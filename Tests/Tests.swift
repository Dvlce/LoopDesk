import AVFoundation
import AppKit

@main struct Tests {
    static func main() throws {
        var healthy = SinkRecovery()
        for frame in 0..<1200 {
            precondition(!healthy.needsRecovery(at: Double(frame) / 120, ready: true, requiresFlush: false))
        }
        var blocked = SinkRecovery()
        var resets = 0
        for frame in 0..<360 {
            if blocked.needsRecovery(at: Double(frame) / 120, ready: false, requiresFlush: false) {
                resets += 1
            }
        }
        precondition(resets >= 2 && resets <= 3, "Backpressure must recover without a per-frame flush loop")
        var interrupted = SinkRecovery()
        precondition(interrupted.needsRecovery(at: 0, ready: true, requiresFlush: true))
        precondition(!interrupted.needsRecovery(at: 0.1, ready: true, requiresFlush: true))
        precondition(interrupted.needsRecovery(at: 1.1, ready: true, requiresFlush: true))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "LoopDeskTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        try paths.create()
        let fixtures = URL(fileURLWithPath: CommandLine.arguments[1])
        try restoration()
        let oldPreferences = try JSONDecoder().decode(
            Preferences.self, from: Data("{\"speed\":0.5,\"paused\":true}".utf8))
        precondition(
            oldPreferences.speed == 0.5 && oldPreferences.paused && oldPreferences.batterySaver,
            "Adding language must preserve earlier saved preferences")
        precondition(!oldPreferences.pauseWhenCovered, "Existing users must get visible desktop playback")
        let coveredPreferences = try JSONDecoder().decode(
            Preferences.self, from: Data("{\"pauseWhenCovered\":true}".utf8))
        precondition(coveredPreferences.pauseWhenCovered, "Explicit coverage pause preference must persist")
        precondition(
            Strings.text("library", language: "en") == "Library"
                && Strings.text("library", language: "it") == "Libreria")
        precondition(
            Strings.values.values.allSatisfy { !$0.0.isEmpty && !$0.1.isEmpty },
            "Every interface key needs both languages")
        let gif = fixtures.appendingPathComponent("Aurora.gif")
        let media = try MediaImporter.prepare(gif, id: UUID(), paths: paths) { _ in }
        let asset = AVURLAsset(url: media.playable)
        precondition(abs(asset.duration.seconds - 2) < 0.02, "GIF frame timing must be preserved")
        precondition(asset.tracks(withMediaType: .audio).isEmpty, "Converted GIF must not contain audio")
        let format =
            asset.tracks(withMediaType: .video).first!.formatDescriptions.first as! CMFormatDescription
        precondition(
            CMFormatDescriptionGetMediaSubType(format) == kCMVideoCodecType_HEVC, "GIF must use HEVC")
        precondition(
            FileManager.default.fileExists(atPath: media.thumbnail.path), "Thumbnail must be generated")
        let movie = fixtures.appendingPathComponent("Motion120.mov")
        let video = try MediaImporter.prepare(movie, id: UUID(), paths: paths) { _ in }
        precondition(video.playable == movie, "Existing HEVC must not be needlessly re-encoded")
        precondition(video.battery != nil, "High-FPS video must get an economical variant")
        let battery = AVURLAsset(url: video.battery!)
        precondition(abs(battery.duration.seconds - 1) < 0.02)
        precondition(battery.tracks(withMediaType: .video).first!.nominalFrameRate <= 60.1)
        let cappedURL = paths.cache.appendingPathComponent("cap-24.mov")
        try MediaImporter.cappedVariant(movie, to: cappedURL, fps: 24, maxDimension: 640)
        let capped = AVURLAsset(url: cappedURL)
        precondition(abs(capped.duration.seconds - 1) < 0.02, "Changing FPS must preserve playback duration")
        precondition(abs(capped.tracks(withMediaType: .video).first!.nominalFrameRate - 24) < 0.1)
        let cappedBytes = try Data(contentsOf: cappedURL)
        try MediaImporter.cappedVariant(movie, to: cappedURL, fps: 24, maxDimension: 640)
        let reusedBytes = try Data(contentsOf: cappedURL)
        precondition(reusedBytes == cappedBytes, "Prepared FPS variants must be reused")
        let invalid = paths.library.appendingPathComponent("invalid.gif")
        try Data("not a GIF".utf8).write(to: invalid)
        do {
            _ = try MediaImporter.prepare(invalid, id: UUID(), paths: paths) { _ in }
            preconditionFailure("Broken GIF must be rejected")
        } catch {}
        try FileManager.default.removeItem(at: invalid)
        let library = try LibraryStore(paths: paths)
        library.startWatching()
        library.enqueue(gif)
        try wait { !library.importing && library.document.wallpapers.count == 1 }
        let selected = library.selected!.id
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        precondition(
            library.document.wallpapers.count == 1, "Folder watcher must not duplicate a copied import")
        precondition(library.selected?.id == selected, "Automatic rescan must preserve selection")
        let current = library.selected!
        let originalURL = library.playable(current, battery: false)
        let originalBytes = try Data(contentsOf: originalURL)
        _ = library.playable(current, battery: false, maxFPS: 15)
        try wait { !library.optimizingFPS }
        let optimizedURL = library.playable(current, battery: false, maxFPS: 15)
        precondition(optimizedURL != originalURL, "Choosing lower FPS must prepare a separate variant")
        let optimizedAsset = AVURLAsset(url: optimizedURL)
        precondition(optimizedAsset.tracks(withMediaType: .video).first!.nominalFrameRate <= 15.1)
        precondition(abs(optimizedAsset.duration.seconds - current.duration) < 0.02)
        let untouchedBytes = try Data(contentsOf: originalURL)
        precondition(originalBytes == untouchedBytes, "FPS conversion must preserve the original")
        try FileManager.default.copyItem(
            at: fixtures.appendingPathComponent("Iris.gif"),
            to: paths.library.appendingPathComponent("Iris.gif"))
        try wait { !library.importing && library.document.wallpapers.count == 2 }
        precondition(
            library.selected?.id == selected, "Adding another file must preserve the current wallpaper")
        let reloaded = try LibraryStore(paths: paths)
        library.setFPS(24, battery: false)
        library.setFPS(30, battery: true)
        library.setHideIcons(true)
        let changed = try LibraryStore(paths: paths).document.preferences
        precondition(
            changed.fpsAC == 24 && changed.fpsBattery == 30 && changed.hideIcons,
            "FPS and icon settings must persist")
        precondition(
            reloaded.document.wallpapers.count == 2 && reloaded.selected?.id == selected,
            "Library and selection must persist")
        print(
            "PASS: GIF timing/HEVC, thumbnail, HEVC passthrough, 60 FPS variant, invalid file, folder watcher, deduplication, persistence"
        )
    }
    static func wait(_ condition: () -> Bool) throws {
        let until = Date().addingTimeInterval(30)
        while Date() < until {
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        throw appError("Timed out waiting for library import")
    }
    static func restoration() throws {
        let ours: [String: Any] = ["Content": ["Choices": [["Provider": LoopDesk.providerID]]]]
        let original: [String: Any] = [
            "SystemDefault": ["Type": "linked", "Linked": ["value": "original"]],
            "Displays": [
                "A": ["Type": "individual", "Desktop": ["value": "desktop"], "Idle": ["value": "idle"]]
            ],
        ]
        let installed = WallpaperRegistration.replacing(in: original, with: ours)
        precondition(
            NSDictionary(dictionary: original).isEqual(
                to: WallpaperRegistration.restoring(in: installed, saved: original)))
        let unrelated: [String: Any] = [
            "Type": "linked", "Linked": ["Content": ["Choices": [["Provider": "other"]]]],
        ]
        precondition(
            NSDictionary(dictionary: unrelated).isEqual(
                to: WallpaperRegistration.restoring(in: unrelated, saved: original)),
            "Unrelated later wallpaper choices must survive")
        var added = installed
        var displays = added["Displays"] as! [String: Any]
        displays["B"] = ["Type": "linked", "Linked": ours]
        added["Displays"] = displays
        let restored = WallpaperRegistration.restoring(in: added, saved: original)
        let b = (restored["Displays"] as! [String: Any])["B"] as! [String: Any]
        precondition(
            NSDictionary(dictionary: b).isEqual(to: original["SystemDefault"] as! [String: Any]),
            "New display should recover the original default")
        print("PASS: shared wallpaper restore, unrelated choices preserved, added display fallback")
    }
}
