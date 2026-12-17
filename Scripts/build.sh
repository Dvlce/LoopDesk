#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$PWD/dist/LoopDesk.app"
EXT="$APP/Contents/PlugIns/LoopDeskWallpaper.appex"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$EXT/Contents/MacOS" "$EXT/Contents/Resources" .build
swift Scripts/make-icon.swift .build/icons
mkdir -p .build/LoopDesk.iconset
for size in 16 32 128 256 512; do
  cp ".build/icons/icon-$size.png" ".build/LoopDesk.iconset/icon_${size}x${size}.png"
  double=$((size*2))
  cp ".build/icons/icon-$double.png" ".build/LoopDesk.iconset/icon_${size}x${size}@2x.png"
done
iconutil -c icns .build/LoopDesk.iconset -o "$APP/Contents/Resources/LoopDesk.icns"
cp .build/icons/icon-512.png "$EXT/Contents/Resources/poster.png"
xcrun swiftc -O -target "$(uname -m)-apple-macos14.0" -swift-version 5 -framework AppKit -framework SwiftUI -framework AVFoundation -framework VideoToolbox -framework ImageIO -framework Network -framework IOKit -framework ServiceManagement Sources/*.swift -o "$APP/Contents/MacOS/LoopDesk"
xcrun swiftc -O -target "$(uname -m)-apple-macos14.0" -swift-version 5 -parse-as-library -application-extension -Xlinker -e -Xlinker _NSExtensionMain -framework ExtensionFoundation -framework AppKit -framework QuartzCore -framework IOSurface -framework Security -framework CoreVideo -framework AVFoundation -import-objc-header WallpaperExtension/Reference/WallpaperExtension-Bridging-Header.h Sources/Shared.swift WallpaperExtension/*.swift WallpaperExtension/Reference/*.swift -o "$EXT/Contents/MacOS/LoopDeskWallpaper"
python3 - "$APP" "$EXT" <<'PY'
import plistlib,sys
from pathlib import Path
app,ext=map(Path,sys.argv[1:])
base={'CFBundleInfoDictionaryVersion':'6.0','CFBundleVersion':'2','CFBundleShortVersionString':'0.1.1','LSMinimumSystemVersion':'14.0'}
(app/'Contents/Info.plist').write_bytes(plistlib.dumps(dict(base,CFBundleIdentifier='io.github.dvlce.LoopDesk',CFBundleName='LoopDesk',CFBundleDisplayName='LoopDesk',CFBundleExecutable='LoopDesk',CFBundlePackageType='APPL',CFBundleIconFile='LoopDesk',LSUIElement=True,NSHighResolutionCapable=True,NSAppTransportSecurity={'NSAllowsLocalNetworking':True},NSHumanReadableCopyright='LoopDesk contributors · MIT License')))
(ext/'Contents/Info.plist').write_bytes(plistlib.dumps(dict(base,CFBundleIdentifier='io.github.dvlce.LoopDesk.Wallpaper',CFBundleName='LoopDesk Wallpaper',CFBundleExecutable='LoopDeskWallpaper',CFBundlePackageType='XPC!',NSAppTransportSecurity={'NSAllowsLocalNetworking':True},EXAppExtensionAttributes={'EXExtensionPointIdentifier':'com.apple.wallpaper'})))
Path('.build/Extension.entitlements').write_bytes(plistlib.dumps({'com.apple.security.app-sandbox':True,'com.apple.security.network.client':True}))
PY
cp WallpaperExtension/PHOSPHENE-LICENSE "$EXT/Contents/Resources/"
[[ ! -f LICENSE ]] || cp LICENSE "$APP/Contents/Resources/"
codesign --force --sign - --entitlements .build/Extension.entitlements "$EXT"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
if [[ "${1:-}" == "--install" ]]; then
  mkdir -p "$HOME/Applications"
  ditto "$APP" "$HOME/Applications/LoopDesk.app"
  /usr/bin/pluginkit -a "$HOME/Applications/LoopDesk.app/Contents/PlugIns/LoopDeskWallpaper.appex"
  printf '%s\n' "$HOME/Applications/LoopDesk.app"
else
  printf '%s\n' "$APP"
fi
