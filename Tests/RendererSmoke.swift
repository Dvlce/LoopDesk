import AVFoundation
import AppKit
import CoreImage

final class RendererProbe: NSObject, NSApplicationDelegate {
    private let pump = FramePump()
    private let sink = VideoSink()
    private let player = AVQueuePlayer()
    private var looper: AVPlayerLooper!
    private var window: NSWindow!
    private var observation: NSKeyValueObservation?
    private var frames = 0
    private var loops = 0
    private var restoredPausedImage = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 160, height: 100),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.ignoresMouseEvents = true
        window.contentView?.wantsLayer = true
        sink.layer.frame = window.contentView!.bounds
        window.contentView?.layer?.addSublayer(sink.layer)
        precondition(sink.layer.controlTimebase == nil, "Immediate frames must not use a second clock")
        window.orderFrontRegardless()
        let item = AVPlayerItem(url: URL(fileURLWithPath: CommandLine.arguments[1]))
        looper = AVPlayerLooper(player: player, templateItem: item)
        player.isMuted = true
        player.preventsDisplaySleepDuringVideoPlayback = false
        observation = player.observe(\.currentItem, options: [.initial, .new]) { [weak self] player, _ in
            guard player.currentItem != nil else { return }
            DispatchQueue.main.async { self?.loops += 1 }
        }
        pump.onFrame = { [weak self] sample in
            self?.frames += 1
            self?.sink.enqueue(sample)
        }
        pump.attach(player)
        player.play()
        pump.setActive(true, fps: 120)
        after(2) { self.window.orderOut(nil) }
        after(3) {
            self.window.orderFrontRegardless()
            self.sink.restore()
        }
        after(4) {
            self.player.pause()
            self.pump.setActive(false, fps: 120)
            self.sink.layer.sampleBufferRenderer.flush(removingDisplayedImage: true) {
                DispatchQueue.main.async { self.sink.checkHealth() }
            }
        }
        after(4.7) { self.restoredPausedImage = self.hasVisibleImage() }
        after(5) {
            self.player.play()
            self.pump.setActive(true, fps: 120)
        }
        after(8) {
            precondition(self.frames > 100 && self.loops >= 4, "Native playback must survive repeated loops")
            precondition(
                self.restoredPausedImage, "A paused image must recover after its render surface is purged")
            precondition(self.hasVisibleImage(), "Renderer must still display colored pixels after resume")
            precondition(self.sink.layer.status != .failed)
            print(
                "PASS: native renderer \(self.frames) frames, \(self.loops) loops, occlusion, image purge, paused recovery and resume"
            )
            self.player.pause()
            self.pump.setActive(false, fps: 120)
            self.window.orderOut(nil)
            NSApp.terminate(nil)
        }
        after(20) {
            fputs("Renderer probe timed out\n", stderr)
            exit(1)
        }
    }
    private func after(_ seconds: Double, _ action: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: action)
    }
    private func hasVisibleImage() -> Bool {
        if #available(macOS 14.4, *) {
            guard let pixel = sink.layer.sampleBufferRenderer.displayedPixelBuffer() else { return false }
            let image = CIImage(cvPixelBuffer: pixel)
            guard let cg = CIContext().createCGImage(image, from: image.extent) else { return false }
            let bitmap = NSBitmapImageRep(cgImage: cg)
            guard
                let color = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)?
                    .usingColorSpace(.deviceRGB)
            else { return false }
            return color.redComponent + color.greenComponent + color.blueComponent > 0.05
        }
        return sink.layer.status == .rendering
    }
}
@main struct RendererSmoke {
    static func main() {
        guard CGMainDisplayID() != 0, NSScreen.main != nil else {
            print("SKIP: native renderer needs a WindowServer display")
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = RendererProbe()
        app.delegate = delegate
        app.run()
    }
}
