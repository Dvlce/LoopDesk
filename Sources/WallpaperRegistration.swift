import Foundation

final class WallpaperRegistration {
    private let support: URL
    private let store = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
        "Library/Application Support/com.apple.wallpaper/Store/Index.plist")
    private var backup: URL { support.appendingPathComponent("PreviousWallpaper.plist") }
    init(support: URL) { self.support = support }
    func isSelected() -> Bool {
        guard let root = try? read(store), let node = root["SystemDefault"] as? [String: Any] else {
            return false
        }
        return Self.isOurs(node["Linked"]) || Self.isOurs(node["Desktop"])
    }
    func install(completion: @escaping (Result<Void, Error>) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let result = Result { try self.install() }
            DispatchQueue.main.async { completion(result) }
        }
    }
    private func install() throws {
        guard let plugin = Bundle.main.builtInPlugInsURL?.appendingPathComponent("LoopDeskWallpaper.appex"),
            FileManager.default.fileExists(atPath: plugin.path)
        else {
            throw appError("Il componente sfondo non è installato. Ricompila l’app con Scripts/build.sh.")
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/pluginkit")
        task.arguments = ["-a", plugin.path]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            throw appError("Impossibile registrare il componente sfondo.")
        }
        let original = try Data(contentsOf: store)
        let current = try read(store)
        guard current["SystemDefault"] != nil else {
            throw appError("Formato dello sfondo macOS non riconosciuto.")
        }
        let previous = (try? read(backup)) ?? [:]
        let saved = previous.isEmpty ? current : Self.restoring(in: current, saved: previous)
        try PropertyListSerialization.data(fromPropertyList: saved, format: .binary, options: 0).write(
            to: backup, options: .atomic)
        let options = try PropertyListSerialization.data(
            fromPropertyList: ["values": [:]], format: .binary, options: 0)
        let content: [String: Any] = [
            "Content": [
                "Choices": [
                    [
                        "Provider": LoopDesk.providerID, "Configuration": Data("loopdesk".utf8),
                        "Files": [] as [Any],
                    ]
                ], "EncodedOptionValues": options, "Shuffle": "$null",
            ], "LastSet": Date(), "LastUse": Date(),
        ]
        let updated = Self.replacing(in: current, with: content)
        try PropertyListSerialization.data(fromPropertyList: updated, format: .binary, options: 0).write(
            to: store, options: .atomic)
        do { try Self.restart() } catch {
            try? original.write(to: store, options: .atomic)
            throw error
        }
    }
    func restore() throws {
        let current = try read(store)
        let saved = try read(backup)
        let result = Self.restoring(in: current, saved: saved)
        try PropertyListSerialization.data(fromPropertyList: result, format: .binary, options: 0).write(
            to: store, options: .atomic)
        try Self.restart()
    }
    private func read(_ url: URL) throws -> [String: Any] {
        guard
            let value = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
                as? [String: Any]
        else { throw appError("Configurazione dello sfondo non leggibile.") }
        return value
    }
    static func replacing(in node: [String: Any], with content: [String: Any]) -> [String: Any] {
        var result = node
        if let type = node["Type"] as? String, ["linked", "individual", "desktop", "idle"].contains(type) {
            result.removeValue(forKey: "Desktop")
            result.removeValue(forKey: "Idle")
            result["Linked"] = content
            result["Type"] = "linked"
        } else {
            for (key, value) in node {
                if let child = value as? [String: Any] { result[key] = replacing(in: child, with: content) }
            }
        }
        return result
    }
    private static func isOurs(_ value: Any?) -> Bool {
        guard let slot = value as? [String: Any], let content = slot["Content"] as? [String: Any],
            let choices = content["Choices"] as? [[String: Any]]
        else { return false }
        return choices.contains { $0["Provider"] as? String == LoopDesk.providerID }
    }
    static func restoring(in current: [String: Any], saved: [String: Any]) -> [String: Any] {
        let fallback = saved["SystemDefault"] as? [String: Any] ?? [:]
        return restoreNode(current, saved: saved, fallback: fallback)
    }
    private static func restoreNode(_ current: [String: Any], saved: [String: Any], fallback: [String: Any])
        -> [String: Any]
    {
        if current["Type"] != nil {
            let original = saved["Type"] != nil ? saved : fallback
            if isOurs(current["Linked"]) { return original.isEmpty ? current : original }
            var result = current
            var changed = false
            for role in ["Desktop", "Idle"] where isOurs(current[role]) {
                result[role] = original[role] ?? original["Linked"]
                changed = true
            }
            guard changed else { return current }
            if let linked = original["Linked"] as? [String: Any],
                let desktop = result["Desktop"] as? [String: Any],
                let idle = result["Idle"] as? [String: Any],
                NSDictionary(dictionary: linked).isEqual(to: desktop),
                NSDictionary(dictionary: linked).isEqual(to: idle)
            {
                return original
            }
            result["Type"] =
                result["Desktop"] != nil ? (result["Idle"] != nil ? "individual" : "desktop") : "idle"
            return result
        }
        var result = current
        for (key, value) in current {
            if let child = value as? [String: Any] {
                result[key] = restoreNode(
                    child, saved: saved[key] as? [String: Any] ?? [:], fallback: fallback)
            }
        }
        return result
    }
    private static func restart() throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        task.arguments = ["-u", NSUserName(), "WallpaperAgent"]
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
    }
}
