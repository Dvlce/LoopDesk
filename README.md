# LoopDesk

Native GIF and HEVC wallpapers for macOS.

Import a file, select it in the library, and use it as your wallpaper.

![LoopDesk library](Resources/loopdesk.png)

## What it does

- A simple gallery with thumbnails, drag and drop, an import button and menu bar controls.
- Creates `~/Movies/LoopDesk` automatically and watches it for new GIFs and videos.
- Prepares GIFs as local HEVC video once, preserving their frame delays.
- Plays HEVC directly and prepares other supported MOV/MP4 videos for native playback.
- Uses one native decoder per display, with separate remote surfaces for the desktop and lock screen.
- Offers pause, speed controls, fill/fit, hidden desktop icons and launch at login.
- Selectable 15, 24, 30, 60 or 120 FPS limits for power adapter and battery. Lower limits prepare reusable HEVC variants without changing playback speed or the original file.
- FPS, speed, pause and desktop icon controls are available in the left sidebar.
- Creates a lower-load version for high-frame-rate or large videos, capped at 60 FPS for battery use.
- Pauses when asleep, too hot or in macOS Low Power Mode. Pausing when covered is optional in Settings and off by default. The library uses static previews.
- Keeps your files and library on your Mac. No accounts, analytics or cloud rendering.

The interface supports **English and Italian**. Choose the language in Settings. [Italian settings screenshot](Resources/loopdesk-it.png).

## Download

[LoopDesk 0.1.3 for Apple Silicon](https://github.com/Dvlce/LoopDesk/releases/download/v0.1.3/LoopDesk-0.1.3-macOS-arm64.zip)

This is an experimental, ad-hoc-signed build, without Developer ID notarization. macOS may block a downloaded copy; building from source is recommended. Intel Macs can build from source, but have not been tested.

## Build and run

Requires macOS, Xcode Command Line Tools and Python 3. No package manager or external Swift packages are needed.

```sh
git clone https://github.com/Dvlce/LoopDesk.git
cd LoopDesk
./Scripts/build.sh --install
open "$HOME/Applications/LoopDesk.app"
```

The build script creates an ad-hoc-signed app with its embedded wallpaper extension. Media conversion uses VideoToolbox, preferring hardware acceleration. Local build is recommended for the first release; downloadable builds are not Developer ID notarized.

The deployment target is macOS 14. The wallpaper integration is experimental and tested on macOS 27 with an Apple Silicon Mac. It uses private WallpaperExtensionKit/Core Animation interfaces, so future macOS updates may require maintenance. No authentication or password settings are changed. This is not a Mac App Store build.

## Use it

1. Open **LoopDesk** and click **Add wallpaper**, or drag a GIF/video into its window.
2. Click a thumbnail to apply it.
3. Use **Wallpaper folder** from the menu bar to find `~/Movies/LoopDesk`. Files added there appear in the library automatically.
4. Open **Settings** for speed, fit/fill and battery settings. Close the library window to leave the wallpaper running.

The app keeps its index, derived HEVC files, thumbnails and previous-wallpaper backup in `~/Library/Application Support/LoopDesk`. The sandboxed extension keeps a local playback cache in its own container. Imported files are copied into the library; moving one to the Trash from LoopDesk removes that library copy, not an external original.

Existing HEVC video is reused. Conversion and creation of a battery variant can take a little time for large files. GIFs retain their original timing; LoopDesk does not invent additional motion frames. Animation always costs more than a static image, even with hardware video playback.

## Architecture

- `Sources/LibraryStore.swift`: persistent library and folder watcher.
- `Sources/MediaImporter.swift` and `HEVCEncoder.swift`: GIF/video preparation and thumbnails.
- `Sources/LibraryView.swift`: SwiftUI gallery hosted by an AppKit menu bar app.
- `Sources/PlaybackEngine.swift`: pause policy, media selection and provider registration.
- `Sources/LocalServer.swift`: loopback-only control and an explicit allowlist of local media routes.
- `WallpaperExtension/`: sandboxed native provider and one video decoder per display.

The provider downloads a selected file over loopback once and then plays its local copy. A small control request is polled every few seconds; there is no stream of JPEG screenshots or continuously running 3D engine. The wallpaper store is backed up before selection changes, and restore preserves unrelated later choices.

Video sinks use immediate presentation without a separate control timebase. Interrupted or blocked render queues recover while retaining the last image and playback position. Returning to the desktop also reconnects the existing host layer.

Each remote context has one host. The extension decodes a frame once into an IOSurface-backed pixel buffer and feeds separate sample-buffer display layers for the wallpaper provider and desktop window. The desktop window uses an explicitly sized child layer and can cover Finder's icons without changing Finder preferences. It remains ordered during the lock transition so icons do not flash before macOS hides user-session windows. The library uses static previews.

## Tests

```sh
./Scripts/test.sh
```

Tests generate original GIF/HEVC fixtures locally. They check GIF timing, thumbnails, HEVC passthrough, battery frame-rate reduction, invalid-file handling, folder watching, duplicate prevention, persistence and safe wallpaper-store transforms. They do not change the current system wallpaper.

The native renderer test briefly shows a small temporary preview. It runs repeated loops, hides and restores the preview, purges the displayed image while paused, and verifies that colored pixels return before playback resumes. It skips this GUI check when no WindowServer display is available.

For an isolated UI preview:

```sh
open -n dist/LoopDesk.app --args \
  --no-wallpaper --data-root /tmp/loopdesk-demo \
  --import "$PWD/.build/Fixtures/Aurora.gif"
```

An isolated preview with both flags can run alongside the regular app without changing its wallpaper or library.

## Contributing

Small, focused pull requests are welcome. Keep normal playback native and inexpensive, preserve user media and previous wallpaper choices, and add meaningful tests for import or persistence changes. Please avoid adding telemetry or bundled third-party wallpapers.

See [CONTRIBUTING.md](CONTRIBUTING.md), [THIRD_PARTY.md](THIRD_PARTY.md) and the [MIT license](LICENSE).
