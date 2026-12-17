import AppKit
import ImageIO

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
func render(_ pixels: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = CGFloat(pixels) / 1024
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: scale, y: scale)
    let outer = NSBezierPath(
        roundedRect: NSRect(x: 70, y: 70, width: 884, height: 884), xRadius: 205, yRadius: 205)
    let background = NSGradient(
        starting: NSColor(calibratedRed: 0.035, green: 0.035, blue: 0.035, alpha: 1),
        ending: NSColor(calibratedRed: 0.07, green: 0.07, blue: 0.07, alpha: 1))!
    background.draw(in: outer, angle: -35)
    let wave = NSBezierPath()
    wave.move(to: NSPoint(x: 240, y: 585))
    wave.curve(
        to: NSPoint(x: 760, y: 585), controlPoint1: NSPoint(x: 400, y: 800),
        controlPoint2: NSPoint(x: 600, y: 370))
    wave.lineWidth = 72
    wave.lineCapStyle = .round
    NSColor(calibratedRed: 1.0, green: 0.82, blue: 0.0, alpha: 1).setStroke()
    wave.stroke()
    let wave2 = NSBezierPath()
    wave2.move(to: NSPoint(x: 240, y: 390))
    wave2.curve(
        to: NSPoint(x: 760, y: 390), controlPoint1: NSPoint(x: 400, y: 605),
        controlPoint2: NSPoint(x: 600, y: 175))
    wave2.lineWidth = 72
    wave2.lineCapStyle = .round
    NSColor(calibratedRed: 1.0, green: 0.82, blue: 0.0, alpha: 1).setStroke()
    wave2.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}
for size in [16, 32, 64, 128, 256, 512, 1024] {
    let data = render(size).representation(using: .png, properties: [:])!
    try data.write(to: folder.appendingPathComponent("icon-\(size).png"))
}
