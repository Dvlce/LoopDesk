import AppKit
import SwiftUI
import UniformTypeIdentifiers

private enum Ink {
    static let background = Color(white: 0.035)
    static let panel = Color(white: 0.075)
    static let accent = Color(red: 1, green: 0.82, blue: 0)
    static let placeholder = Color(white: 0.16)
    static let muted = Color(white: 0.57)
}
final class GalleryState: ObservableObject {
    @Published var section = 0
    @Published var hovering = false
}
struct LibraryView: View {
    @ObservedObject var store: LibraryStore
    @ObservedObject var engine: PlaybackEngine
    @ObservedObject var ui: GalleryState
    let add: () -> Void
    let openFolder: () -> Void
    private func tr(_ key: String) -> String {
        Strings.text(key, language: store.document.preferences.language)
    }
    var body: some View {
        HStack(spacing: 0) {
            sidebar
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    header
                    if let error = store.errorMessage { errorBanner(error) }
                    if store.importing { importBanner }
                    if ui.section == 1 {
                        settings
                    } else if ui.section == 2 {
                        guide
                    } else {
                        if let selected = store.selected { hero(selected) } else { emptyState }
                        if !store.document.wallpapers.isEmpty {
                            HStack {
                                Text(tr("library")).font(.system(size: 18, weight: .semibold))
                                Text("\(store.document.wallpapers.count)").font(.caption.weight(.bold))
                                    .foregroundStyle(Ink.muted)
                                Spacer()
                                Button(tr("openFolder"), action: openFolder).buttonStyle(.plain)
                                    .foregroundStyle(Ink.accent)
                            }
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 16)],
                                spacing: 16
                            ) {
                                ForEach(store.document.wallpapers) { entry in card(entry) }
                            }
                        }
                        dropZone
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "folder").font(.system(size: 10))
                        Text("~/Movies/LoopDesk").font(.system(size: 11))
                        Spacer()
                        Text("LoopDesk").font(.system(size: 11))
                    }.foregroundStyle(Ink.muted)
                }.padding(30)
            }.background(Ink.background)
        }.frame(minWidth: 900, minHeight: 650).foregroundStyle(Color.white).environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
            .onDrop(of: [UTType.fileURL.identifier], isTargeted: $ui.hovering, perform: drop)
            .overlay {
                if ui.hovering {
                    RoundedRectangle(cornerRadius: 20).fill(Ink.accent.opacity(0.10)).overlay(
                        RoundedRectangle(cornerRadius: 20).stroke(
                            Ink.accent, style: StrokeStyle(lineWidth: 2, dash: [8]))
                    ).padding(10).allowsHitTesting(false)
                }
            }
    }
    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 10) {
                brandMark.frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text("LoopDesk").font(.system(size: 20, weight: .bold))
                    Text("GIF · VIDEO").font(.system(size: 10)).foregroundStyle(Ink.muted)
                }
            }.padding(.top, 12)
            VStack(spacing: 7) {
                nav(tr("library"), icon: "square.grid.2x2.fill", tag: 0)
                nav(tr("settings"), icon: "slider.horizontal.3", tag: 1)
                nav(tr("guide"), icon: "questionmark.circle", tag: 2)
            }
            Spacer(minLength: 40)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 7) {
                    Circle().fill(engine.playing ? Ink.accent : Ink.muted).frame(width: 6, height: 6)
                    Text(store.document.preferences.paused ? tr("paused") : tr("playback")).font(
                        .system(size: 11, weight: .medium))
                }
                Text(engine.status).font(.system(size: 10)).foregroundStyle(Ink.muted).fixedSize(
                    horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("FPS").foregroundStyle(Ink.muted)
                        Spacer()
                        fpsPicker(battery: engine.onBattery).labelsHidden().frame(width: 80)
                    }
                    HStack {
                        Text(tr("speed")).foregroundStyle(Ink.muted)
                        Spacer()
                        Menu("\(Int(store.document.preferences.speed * 100))%") {
                            ForEach([1.0, 0.75, 0.5, 0.25], id: \.self) { speed in
                                Button("\(Int(speed * 100))%") { store.setSpeed(speed) }
                            }
                        }.frame(width: 80)
                    }
                    Toggle(
                        tr("hideIcons"),
                        isOn: Binding(get: { store.document.preferences.hideIcons }, set: store.setHideIcons)
                    )
                    .toggleStyle(.checkbox).tint(Ink.accent)
                }.font(.system(size: 10))
                if store.selected != nil {
                    Button(action: store.togglePause) {
                        Label(
                            store.document.preferences.paused ? tr("resume") : tr("pause"),
                            systemImage: store.document.preferences.paused ? "play.fill" : "pause.fill"
                        ).font(.system(size: 11, weight: .semibold)).frame(maxWidth: .infinity).padding(
                            .vertical, 8)
                    }.buttonStyle(.plain).background(
                        .white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                }
            }.padding(14).background(Ink.background.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
            Button(action: openFolder) {
                Label(tr("folder"), systemImage: "folder").font(.system(size: 11))
            }.buttonStyle(.plain).foregroundStyle(Ink.muted)
            Link(destination: URL(string: "https://github.com/Dvlce/LoopDesk")!) {
                Label(tr("github"), systemImage: "arrow.up.right.square").font(.system(size: 11))
            }.foregroundStyle(Ink.muted).padding(.bottom, 5)
        }.padding(20).frame(width: 190).background(Ink.panel)
    }
    private var brandMark: some View {
        RoundedRectangle(cornerRadius: 11).fill(Ink.accent)
            .overlay(
                Image(systemName: "play.fill").font(.system(size: 16, weight: .black)).foregroundStyle(
                    Ink.background))
    }
    private func nav(_ title: String, icon: String, tag: Int) -> some View {
        Button {
            ui.section = tag
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18)
                Text(title).font(.system(size: 12, weight: .medium))
                Spacer()
            }.padding(.horizontal, 12).padding(.vertical, 11).foregroundStyle(
                ui.section == tag ? Ink.accent : Color.white.opacity(0.68)
            ).background(
                ui.section == tag ? Ink.accent.opacity(0.09) : Color.clear,
                in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain)
    }
    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 7) {
                Text(tr(ui.section == 1 ? "settings" : ui.section == 2 ? "guide" : "library")).font(
                    .system(size: 26, weight: .semibold))
                Text("GIF · MOV · MP4").font(.system(size: 12)).foregroundStyle(Ink.muted)
            }
            Spacer()
            Button(action: add) {
                Label(tr("add"), systemImage: "plus").font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 16).padding(.vertical, 11).foregroundStyle(Ink.background)
                    .background(Ink.accent, in: RoundedRectangle(cornerRadius: 11))
            }.buttonStyle(.plain)
        }
    }
    private func hero(_ entry: Wallpaper) -> some View {
        HStack(spacing: 22) {
            ZStack {
                if let image = NSImage(contentsOf: store.thumbnail(entry)) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Ink.placeholder.opacity(0.25)
                }
            }.frame(width: 330, height: 204).clipped().clipShape(RoundedRectangle(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 13) {
                Text(tr("current")).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Ink.accent)
                Text(entry.title).font(.system(size: 24, weight: .bold)).lineLimit(2)
                HStack(spacing: 7) {
                    badge(entry.format)
                    badge(
                        "\(Int(min(entry.fps, Double(engine.onBattery ? store.document.preferences.fpsBattery : store.document.preferences.fpsAC), engine.onBattery && store.document.preferences.batterySaver && entry.batteryFile != nil ? 60 : 120).rounded())) FPS"
                    )
                }
                Text("\(duration(entry.duration)) · \(tr("loop")) · \(tr("muted"))").font(.system(size: 11))
                    .foregroundStyle(Ink.muted)
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Image(systemName: engine.onBattery ? "battery.75percent" : "bolt.fill").foregroundStyle(
                        Ink.accent)
                    Text(engine.onBattery ? tr("battery") : tr("ac")).foregroundStyle(
                        Ink.muted)
                }.font(.system(size: 10))
            }.padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
        }.padding(16).background(
            Ink.panel, in: RoundedRectangle(cornerRadius: 20)
        ).overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.055)))
    }
    private func badge(_ title: String) -> some View {
        Text(title).font(.system(size: 9, weight: .semibold)).padding(.horizontal, 8).padding(.vertical, 5)
            .background(.white.opacity(0.065), in: Capsule()).foregroundStyle(Color.white.opacity(0.75))
    }
    private func card(_ entry: Wallpaper) -> some View {
        let active = store.document.preferences.selected == entry.id
        return Button {
            store.select(entry)
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    if let image = NSImage(contentsOf: store.thumbnail(entry)) {
                        Image(nsImage: image).resizable().aspectRatio(contentMode: .fill).frame(height: 132)
                            .clipped()
                    } else {
                        Ink.placeholder.opacity(0.2).frame(height: 132)
                    }
                    if active {
                        Label(tr("inUse"), systemImage: "checkmark").font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 8).padding(.vertical, 5).background(
                                Ink.accent, in: Capsule()
                            )
                            .foregroundStyle(Ink.background).padding(10)
                    }
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text(entry.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    HStack {
                        Text(entry.format.hasPrefix("GIF") ? "GIF" : "VIDEO HEVC").font(
                            .system(size: 8, weight: .bold)
                        ).tracking(1)
                        Spacer()
                        Text(duration(entry.duration)).font(.system(size: 9))
                    }.foregroundStyle(Ink.muted)
                }.padding(12)
            }.background(Ink.panel, in: RoundedRectangle(cornerRadius: 14)).clipShape(
                RoundedRectangle(cornerRadius: 14)
            ).overlay(
                RoundedRectangle(cornerRadius: 14).stroke(
                    active ? Ink.accent.opacity(0.7) : Color.white.opacity(0.04), lineWidth: active ? 1.5 : 1)
            )
        }.buttonStyle(.plain).contextMenu {
            Button(tr("reveal")) {
                NSWorkspace.shared.activateFileViewerSelecting([
                    store.paths.library.appendingPathComponent(entry.sourceName)
                ])
            }
            Button(tr("trash"), role: .destructive) { store.remove(entry) }
        }
    }
    private var emptyState: some View {
        VStack(spacing: 18) {
            Image(systemName: "photo.on.rectangle").font(.system(size: 48, weight: .light)).foregroundStyle(
                Ink.accent
            ).frame(height: 110)
            Text(tr("emptyTitle")).font(.system(size: 23, weight: .bold))
            Text(tr("emptyBody")).font(
                .system(size: 12)
            ).foregroundStyle(Ink.muted).multilineTextAlignment(.center)
            Button(tr("firstImport"), action: add).buttonStyle(.borderedProminent).tint(Ink.accent)
                .foregroundStyle(Ink.background)
        }.frame(maxWidth: .infinity).padding(.vertical, 35).background(
            Ink.panel, in: RoundedRectangle(cornerRadius: 20))
    }
    private var dropZone: some View {
        Button(action: openFolder) {
            HStack(spacing: 14) {
                Image(systemName: "folder.badge.plus").font(.system(size: 23, weight: .light))
                    .foregroundStyle(Ink.accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("folder")).font(.system(size: 12, weight: .semibold))
                    Text(tr("folderHint")).font(
                        .system(size: 10)
                    ).foregroundStyle(Ink.muted)
                }
                Spacer()
                Image(systemName: "arrow.up.right").foregroundStyle(Ink.muted)
            }.padding(20).frame(maxWidth: .infinity).background(
                Ink.panel.opacity(0.45), in: RoundedRectangle(cornerRadius: 14)
            ).overlay(
                RoundedRectangle(cornerRadius: 14).stroke(
                    .white.opacity(0.10), style: StrokeStyle(lineWidth: 1, dash: [5])))
        }.buttonStyle(.plain)
    }
    private var importBanner: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "arrow.down.doc").foregroundStyle(Ink.accent)
                Text(tr("preparing")).font(.system(size: 12, weight: .semibold))
                Spacer()
                Text("\(Int(store.progress*100))%").font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Ink.muted)
            }
            ProgressView(value: store.progress).tint(Ink.accent)
            Text(store.importName).font(.system(size: 10)).foregroundStyle(Ink.muted).lineLimit(1)
        }.padding(16).background(Ink.accent.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }
    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
            Text(message).font(.system(size: 11)).textSelection(.enabled)
            Spacer()
            Button(tr("retry")) { store.retry() }
            Button {
                store.errorMessage = nil
            } label: {
                Image(systemName: "xmark")
            }.buttonStyle(.plain)
        }.padding(14).background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }
    private var settings: some View {
        VStack(alignment: .leading, spacing: 25) {
            Picker(
                tr("language"),
                selection: Binding(get: { store.document.preferences.language }, set: store.setLanguage)
            ) {
                Text("Italiano").tag("it")
                Text("English").tag("en")
            }.pickerStyle(.menu).frame(maxWidth: 300)
            VStack(alignment: .leading, spacing: 14) {
                Text(tr("speed")).font(.system(size: 17, weight: .semibold))
                Text(tr("speedHint")).font(.system(size: 11)).foregroundStyle(
                    Ink.muted)
                HStack {
                    ForEach([1.0, 0.75, 0.5, 0.25], id: \.self) { rate in
                        Button("\(Int(rate*100))%") { store.setSpeed(rate) }.buttonStyle(.bordered).tint(
                            abs(store.document.preferences.speed - rate) < 0.001 ? Ink.accent : Ink.muted)
                    }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("fps")).font(.system(size: 17, weight: .semibold))
                fpsPicker(battery: false).frame(maxWidth: 350)
                fpsPicker(battery: true).frame(maxWidth: 350)
                Text(tr("fpsHint")).font(.system(size: 11)).foregroundStyle(Ink.muted)
                if store.optimizingFPS {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(tr("preparingFPS")).font(.system(size: 11))
                    }
                }
            }
            Divider().overlay(.white.opacity(0.05))
            VStack(alignment: .leading, spacing: 15) {
                Text(tr("desktop")).font(.system(size: 17, weight: .semibold))
                Toggle(
                    tr("fit"),
                    isOn: Binding(get: { store.document.preferences.fit }, set: store.setFit))
                Toggle(
                    tr("hideIcons"),
                    isOn: Binding(get: { store.document.preferences.hideIcons }, set: store.setHideIcons))
            }.font(.system(size: 12)).tint(Ink.accent)
            Divider().overlay(.white.opacity(0.05))
            VStack(alignment: .leading, spacing: 12) {
                Text(tr("power")).font(.system(size: 17, weight: .semibold))
                Toggle(
                    tr("batterySaver"),
                    isOn: Binding(
                        get: { store.document.preferences.batterySaver }, set: store.setBatterySaver)
                ).font(.system(size: 12)).tint(Ink.accent)
                Toggle(
                    tr("pauseCovered"),
                    isOn: Binding(
                        get: { store.document.preferences.pauseWhenCovered }, set: store.setPauseWhenCovered)
                ).font(.system(size: 12)).tint(Ink.accent)
                Text(
                    tr("pauseHint")
                ).font(.system(size: 11)).foregroundStyle(Ink.muted).fixedSize(
                    horizontal: false, vertical: true)
            }
            Button(tr("restore")) { engine.restore() }.buttonStyle(.bordered)
        }.padding(25).frame(maxWidth: .infinity, alignment: .leading).background(
            Ink.panel, in: RoundedRectangle(cornerRadius: 18))
    }
    private func fpsPicker(battery: Bool) -> some View {
        Picker(
            tr(battery ? "battery" : "ac"),
            selection: Binding(
                get: { battery ? store.document.preferences.fpsBattery : store.document.preferences.fpsAC },
                set: { store.setFPS($0, battery: battery) })
        ) {
            ForEach([15, 24, 30, 60, 120], id: \.self) { fps in Text("\(fps)").tag(fps) }
        }.pickerStyle(.menu)
    }
    private var guide: some View {
        VStack(alignment: .leading, spacing: 26) {
            ForEach(1..<4, id: \.self) { step in
                HStack(alignment: .top, spacing: 18) {
                    Text(String(format: "%02d", step)).font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Ink.accent)
                    VStack(alignment: .leading, spacing: 7) {
                        Text(tr("help\(step)title")).font(.system(size: 16, weight: .semibold))
                        Text(tr("help\(step)body")).font(.system(size: 12)).foregroundStyle(Ink.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }.padding(28).background(Ink.panel, in: RoundedRectangle(cornerRadius: 18))
    }
    private func duration(_ value: Double) -> String {
        value >= 60
            ? "\(Int(value)/60)m \(Int(value)%60)s" : "\(String(format:value<10 ? "%.1f":"%.0f",value))s"
    }
    private func drop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url =
                    (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                if let url { DispatchQueue.main.async { store.enqueue(url) } }
            }
        }
        return !providers.isEmpty
    }
}
