#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/Fixtures
COMMON=(Sources/Shared.swift Sources/Strings.swift Sources/HEVCEncoder.swift Sources/MediaImporter.swift)
FRAMEWORKS=(-framework AppKit -framework AVFoundation -framework VideoToolbox -framework ImageIO)
xcrun swiftc "${COMMON[@]}" Tests/MakeFixtures.swift "${FRAMEWORKS[@]}" -o .build/make-fixtures
.build/make-fixtures .build/Fixtures
xcrun swiftc "${COMMON[@]}" Sources/LibraryStore.swift Sources/WallpaperRegistration.swift WallpaperExtension/VideoSink.swift Tests/Tests.swift "${FRAMEWORKS[@]}" -framework Combine -o .build/tests
.build/tests .build/Fixtures
xcrun swiftc WallpaperExtension/FramePump.swift WallpaperExtension/VideoSink.swift Tests/RendererSmoke.swift "${FRAMEWORKS[@]}" -framework CoreVideo -framework CoreImage -o .build/renderer-smoke
.build/renderer-smoke .build/Fixtures/Motion120.mov
