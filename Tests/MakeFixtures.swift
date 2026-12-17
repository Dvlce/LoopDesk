import AVFoundation
import AppKit
import ImageIO
import UniformTypeIdentifiers

func makeFrame(_ index: Int, count: Int, width: Int, height: Int, palette: Int = 0) -> CGImage {
    let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let t = Double(index) / Double(count) * Double.pi * 2
    let palettes: [[CGFloat]] = [
        [0.07, 0.12, 0.22, 1, 0.18, 0.31, 0.43, 1, 0.32, 0.24, 0.48, 1],
        [0.16, 0.08, 0.23, 1, 0.38, 0.22, 0.43, 1, 0.50, 0.32, 0.42, 1],
        [0.04, 0.18, 0.17, 1, 0.15, 0.33, 0.27, 1, 0.31, 0.38, 0.30, 1],
    ]
    let colors = palettes[palette % 3]
    let gradient = CGGradient(
        colorSpace: CGColorSpaceCreateDeviceRGB(), colorComponents: colors, locations: [0, 0.5, 1], count: 3)!
    context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
    let x = Double(width) * 0.45 + cos(t) * Double(width) * 0.14
    let y = Double(height) * 0.50 + sin(t) * Double(height) * 0.12
    context.setShadow(
        offset: .zero, blur: 60,
        color: NSColor(calibratedRed: 0.65, green: 0.92, blue: 0.83, alpha: 0.35).cgColor)
    context.setFillColor(NSColor(calibratedRed: 0.68, green: 0.94, blue: 0.83, alpha: 0.7).cgColor)
    context.fillEllipse(in: CGRect(x: x - 50, y: y - 50, width: 100, height: 100))
    context.setFillColor(NSColor(calibratedRed: 0.76, green: 0.70, blue: 0.98, alpha: 0.55).cgColor)
    context.fillEllipse(
        in: CGRect(
            x: Double(width) * 0.72 + sin(t) * 20 - 35, y: Double(height) * 0.32 + cos(t) * 12 - 35,
            width: 70, height: 70))
    return context.makeImage()!
}
func makeGIF(_ url: URL, palette: Int) throws {
    let count = 40
    guard
        let dest = CGImageDestinationCreateWithURL(
            url as CFURL, UTType.gif.identifier as CFString, count, nil)
    else { throw appError("GIF fixture unavailable") }
    CGImageDestinationSetProperties(
        dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
    for i in 0..<count {
        CGImageDestinationAddImage(
            dest, makeFrame(i, count: count, width: 640, height: 400, palette: palette),
            [
                kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFDelayTime: 0.05, kCGImagePropertyGIFUnclampedDelayTime: 0.05,
                ]
            ] as CFDictionary)
    }
    guard CGImageDestinationFinalize(dest) else { throw appError("GIF fixture failed") }
}
@main struct Fixtures {
    static func main() throws {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (i, name) in ["Aurora", "Iris", "Menta"].enumerated() {
            try makeGIF(folder.appendingPathComponent(name + ".gif"), palette: i)
        }
        let high = folder.appendingPathComponent("Motion120.mov")
        if FileManager.default.fileExists(atPath: high.path) { try FileManager.default.removeItem(at: high) }
        let encoder = try HEVCEncoder(url: high, width: 320, height: 200, fps: 120)
        for i in 0..<120 {
            try encoder.append(
                makeFrame(i, count: 120, width: 320, height: 200), time: Double(i) / 120, duration: 1.0 / 120)
        }
        try encoder.finish()
        print(folder.path)
    }
}
