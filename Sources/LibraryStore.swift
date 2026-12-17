import AppKit
import Combine

final class LibraryStore: ObservableObject {
    let paths: AppPaths
    @Published private(set) var document: LibraryDocument
    @Published var importing = false
    @Published var progress = 0.0
    @Published var importName = ""
    @Published var errorMessage: String?
    @Published var optimizingFPS = false
    private var variantsInProgress = Set<String>()
    private var failedVariants = Set<String>()
    private var desiredVariant = ""
    var onChange: (() -> Void)?
    private var watcher: DirectoryWatcher?
    private var pending: [(URL, URL?, String?, Bool)] = []
    private var busy = Set<String>()
    private var failed = Set<String>()
    private let queue = DispatchQueue(label: "LoopDesk.Import", qos: .utility)
    var selected: Wallpaper? { document.wallpapers.first { $0.id == document.preferences.selected } }
    init(paths: AppPaths) throws {
        self.paths = paths
        try paths.create()
        if let data = try? Data(contentsOf: paths.index),
            let saved = try? JSONDecoder().decode(LibraryDocument.self, from: data)
        {
            document = saved
        } else {
            document = LibraryDocument()
        }
    }
    func startWatching() {
        watcher = DirectoryWatcher(url: paths.library) { [weak self] in self?.scan() }
        scan()
    }
    func scan() {
        guard
            let files = try? FileManager.default.contentsOfDirectory(
                at: paths.library, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles])
        else { return }
        if !importing {
            let oldCount = document.wallpapers.count
            document.wallpapers.removeAll {
                !FileManager.default.fileExists(
                    atPath: paths.library.appendingPathComponent($0.sourceName).path)
            }
            if oldCount != document.wallpapers.count {
                if !document.wallpapers.contains(where: { $0.id == document.preferences.selected }) {
                    document.preferences.selected = document.wallpapers.first?.id
                }
                save()
                onChange?()
            }
        }
        for file in files.sorted(by: {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }) where MediaImporter.extensions.contains(file.pathExtension.lowercased()) {
            enqueue(file)
        }
    }
    func retry() {
        failed.removeAll()
        errorMessage = nil
        scan()
    }
    func enqueue(_ file: URL, battery: URL? = nil, title: String? = nil, activate: Bool = false) {
        guard file.isFileURL, MediaImporter.extensions.contains(file.pathExtension.lowercased()) else {
            errorMessage = Strings.error(
                "Scegli una GIF o un video MOV/MP4.", language: document.preferences.language)
            return
        }
        let signature = Self.signature(file)
        guard !busy.contains(file.path), !busy.contains(file.lastPathComponent), !failed.contains(signature)
        else { return }
        if let existing = document.wallpapers.first(where: {
            $0.sourceName == file.lastPathComponent && $0.sourceSignature == signature
        }) {
            if activate { select(existing) }
            return
        }
        busy.insert(file.path)
        busy.insert(file.lastPathComponent)
        pending.append((file, battery, title, activate))
        beginNext()
    }
    private func beginNext() {
        guard !importing, !pending.isEmpty else { return }
        let request = pending.removeFirst()
        let source = request.0
        let id = UUID()
        importing = true
        progress = 0
        importName = source.lastPathComponent
        queue.async {
            var local = source
            do {
                if source.deletingLastPathComponent().standardizedFileURL
                    != self.paths.library.standardizedFileURL
                {
                    let proposedName =
                        request.2.map {
                            $0.replacingOccurrences(of: "/", with: "-") + "." + source.pathExtension
                        } ?? source.lastPathComponent
                    var proposed = self.paths.library.appendingPathComponent(proposedName)
                    if FileManager.default.fileExists(atPath: proposed.path) {
                        proposed = self.paths.library.appendingPathComponent(
                            "\(source.deletingPathExtension().lastPathComponent)-\(id.uuidString.prefix(6)).\(source.pathExtension)"
                        )
                    }
                    try FileManager.default.copyItem(at: source, to: proposed)
                    local = proposed
                }
                let importedURL = local
                DispatchQueue.main.async { self.busy.insert(importedURL.path) }
                let result = try MediaImporter.prepare(local, id: id, paths: self.paths, battery: request.1) {
                    amount in
                    DispatchQueue.main.async { self.progress = amount }
                }
                let entry = Wallpaper(
                    id: id, title: request.2 ?? local.deletingPathExtension().lastPathComponent,
                    sourceName: local.lastPathComponent,
                    fileName: result.playable.deletingLastPathComponent() == self.paths.cache
                        ? "cache/" + result.playable.lastPathComponent : "library/" + local.lastPathComponent,
                    batteryFile: result.battery?.lastPathComponent,
                    thumbnail: result.thumbnail.lastPathComponent, sourceSignature: Self.signature(local),
                    format: result.format, duration: result.duration, fps: result.fps, width: result.width,
                    height: result.height, added: Date())
                DispatchQueue.main.async {
                    let replaced = self.document.wallpapers.first { $0.sourceName == entry.sourceName }?.id
                    self.document.wallpapers.removeAll { $0.sourceName == entry.sourceName }
                    if self.document.preferences.selected == replaced {
                        self.document.preferences.selected = entry.id
                    }
                    self.document.wallpapers.insert(entry, at: 0)
                    if request.3 || self.document.preferences.selected == nil {
                        self.document.preferences.selected = id
                    }
                    self.finishImport(source: source, local: importedURL)
                    self.save()
                    self.onChange?()
                }
            } catch {
                for folder in [self.paths.cache, self.paths.thumbnails] {
                    for file
                        in (try? FileManager.default.contentsOfDirectory(
                            at: folder, includingPropertiesForKeys: nil)) ?? []
                    where file.lastPathComponent.hasPrefix(id.uuidString) {
                        try? FileManager.default.removeItem(at: file)
                    }
                }
                let signature = Self.signature(local)
                DispatchQueue.main.async {
                    self.failed.insert(signature)
                    self.errorMessage =
                        "\(source.lastPathComponent): \(Strings.error(error.localizedDescription,language:self.document.preferences.language))"
                    self.finishImport(source: source, local: local)
                }
            }
        }
    }
    private func finishImport(source: URL, local: URL) {
        busy.remove(source.path)
        busy.remove(source.lastPathComponent)
        busy.remove(local.path)
        importing = false
        progress = 1
        beginNext()
        if !importing { DispatchQueue.main.async { self.scan() } }
    }
    func select(_ entry: Wallpaper) {
        document.preferences.selected = entry.id
        save()
        onChange?()
    }
    func setLanguage(_ language: String) {
        document.preferences.language = language == "it" ? "it" : "en"
        save()
        onChange?()
    }
    func setSpeed(_ value: Double) {
        document.preferences.speed = max(0.25, min(1, value))
        save()
        onChange?()
    }
    func togglePause() {
        document.preferences.paused.toggle()
        save()
        onChange?()
    }
    func setFit(_ value: Bool) {
        document.preferences.fit = value
        save()
        onChange?()
    }
    func setBatterySaver(_ value: Bool) {
        document.preferences.batterySaver = value
        save()
        onChange?()
    }
    func setPauseWhenCovered(_ value: Bool) {
        document.preferences.pauseWhenCovered = value
        save()
        onChange?()
    }
    func setHideIcons(_ value: Bool) {
        document.preferences.hideIcons = value
        save()
        onChange?()
    }
    func setFPS(_ value: Int, battery: Bool) {
        guard [15, 24, 30, 60, 120].contains(value) else { return }
        if battery { document.preferences.fpsBattery = value } else { document.preferences.fpsAC = value }
        save()
        onChange?()
    }
    func remove(_ entry: Wallpaper) {
        let source = paths.library.appendingPathComponent(entry.sourceName)
        NSWorkspace.shared.recycle([source]) { [weak self] _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error {
                    self.errorMessage = error.localizedDescription
                    return
                }
                self.document.wallpapers.removeAll { $0.id == entry.id }
                if self.document.preferences.selected == entry.id {
                    self.document.preferences.selected = self.document.wallpapers.first?.id
                }
                self.save()
                self.onChange?()
            }
        }
    }
    func playable(_ entry: Wallpaper, battery: Bool, maxFPS: Int? = nil) -> URL {
        let source = originalPlayable(entry, battery: battery)
        guard let maxFPS,
            Double(maxFPS) + 0.1 < (battery && entry.batteryFile != nil ? min(60, entry.fps) : entry.fps)
        else {
            desiredVariant = ""
            return source
        }
        let name = "\(entry.id.uuidString)-cap-\(maxFPS)-\(battery ? "battery" : "main").mov"
        let destination = paths.cache.appendingPathComponent(name)
        desiredVariant = name
        if FileManager.default.fileExists(atPath: destination.path) { return destination }
        if !variantsInProgress.contains(name), !failedVariants.contains(name) {
            variantsInProgress.insert(name)
            optimizingFPS = true
            queue.asyncAfter(deadline: .now() + 0.8) {
                let wanted = DispatchQueue.main.sync { self.desiredVariant == name }
                var failure: Error?
                if wanted {
                    do {
                        try MediaImporter.cappedVariant(
                            source, to: destination, fps: maxFPS, maxDimension: max(entry.width, entry.height)
                        )
                    } catch { failure = error }
                }
                DispatchQueue.main.async {
                    self.variantsInProgress.remove(name)
                    self.optimizingFPS = !self.variantsInProgress.isEmpty
                    if let failure {
                        self.failedVariants.insert(name)
                        self.errorMessage = Strings.error(
                            failure.localizedDescription, language: self.document.preferences.language)
                    }
                    self.onChange?()
                }
            }
        }
        return source
    }
    private func originalPlayable(_ entry: Wallpaper, battery: Bool) -> URL {
        if battery, let file = entry.batteryFile { return paths.cache.appendingPathComponent(file) }
        if entry.fileName.hasPrefix("cache/") {
            return paths.cache.appendingPathComponent(String(entry.fileName.dropFirst(6)))
        }
        return paths.library.appendingPathComponent(entry.sourceName)
    }
    func thumbnail(_ entry: Wallpaper) -> URL { paths.thumbnails.appendingPathComponent(entry.thumbnail) }
    func save() {
        do { try JSONEncoder().encode(document).write(to: paths.index, options: .atomic) } catch {
            errorMessage = error.localizedDescription
        }
    }
    static func signature(_ file: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: file.path)
        return
            "\(file.lastPathComponent):\(attrs?[.size] ?? 0):\((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)"
    }
}
final class DirectoryWatcher {
    private var source: DispatchSourceFileSystemObject?
    private var pending: DispatchWorkItem?
    init(url: URL, changed: @escaping () -> Void) {
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .extend], queue: .main)
        source.setEventHandler { [weak self] in
            self?.pending?.cancel()
            let item = DispatchWorkItem(block: changed)
            self?.pending = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: item)
        }
        source.setCancelHandler { close(fd) }
        self.source = source
        source.resume()
    }
    deinit {
        pending?.cancel()
        source?.cancel()
    }
}
