import Foundation

enum LoopDesk {
    static let bundleID = "io.github.dvlce.LoopDesk"
    static let providerID = "io.github.dvlce.LoopDesk.Wallpaper"
    static let port: UInt16 = 23917
    static let endpoint = "http://127.0.0.1:\(port)"
    static var nativeStatus: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
            "Library/Containers/\(providerID)/Data/Documents/playback.json")
    }
}
struct Wallpaper: Codable, Identifiable, Equatable {
    var id: UUID
    var title: String
    var sourceName: String
    var fileName: String
    var batteryFile: String?
    var thumbnail: String
    var sourceSignature: String
    var format: String
    var duration: Double
    var fps: Double
    var width: Int
    var height: Int
    var added: Date
}
struct Preferences: Codable {
    var selected: UUID?
    var speed: Double = 1
    var paused = false
    var fit = false
    var batterySaver = true
    var pauseWhenCovered = false
    var hideIcons = false
    var fpsAC = 120
    var fpsBattery = 60
    var language = Locale.preferredLanguages.first?.hasPrefix("it") == true ? "it" : "en"
    init() {}
    private enum CodingKeys: String, CodingKey {
        case selected, speed, paused, fit, batterySaver, pauseWhenCovered, hideIcons, fpsAC, fpsBattery,
            language
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        selected = try c.decodeIfPresent(UUID.self, forKey: .selected)
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        fit = try c.decodeIfPresent(Bool.self, forKey: .fit) ?? false
        batterySaver = try c.decodeIfPresent(Bool.self, forKey: .batterySaver) ?? true
        pauseWhenCovered = try c.decodeIfPresent(Bool.self, forKey: .pauseWhenCovered) ?? false
        hideIcons = try c.decodeIfPresent(Bool.self, forKey: .hideIcons) ?? false
        fpsAC = try c.decodeIfPresent(Int.self, forKey: .fpsAC) ?? 120
        fpsBattery = try c.decodeIfPresent(Int.self, forKey: .fpsBattery) ?? 60
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? language
    }
}
struct LibraryDocument: Codable {
    var version = 1
    var wallpapers: [Wallpaper] = []
    var preferences = Preferences()
}
struct AppPaths {
    let support: URL
    let library: URL
    var cache: URL { support.appendingPathComponent("Media", isDirectory: true) }
    var thumbnails: URL { support.appendingPathComponent("Thumbnails", isDirectory: true) }
    var index: URL { support.appendingPathComponent("library.json") }
    init(root: URL? = nil) {
        let home = FileManager.default.homeDirectoryForCurrentUser
        support =
            root?.appendingPathComponent("Support")
            ?? home.appendingPathComponent("Library/Application Support/LoopDesk")
        library = root?.appendingPathComponent("Wallpapers") ?? home.appendingPathComponent("Movies/LoopDesk")
    }
    func create() throws {
        for folder in [support, library, cache, thumbnails] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let guide = library.appendingPathComponent("README.txt")
        if !FileManager.default.fileExists(atPath: guide.path) {
            try
                "LoopDesk\n\nAdd GIF, MOV or MP4 files here. They will appear in the library automatically.\n\nAggiungi qui file GIF, MOV o MP4. Appariranno automaticamente nella libreria.\n"
                .write(to: guide, atomically: true, encoding: .utf8)
        }
    }
}
func appError(_ message: String) -> NSError {
    NSError(domain: "LoopDesk", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
}
