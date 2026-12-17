import ExtensionFoundation
import Foundation
import os

func extensionLog(_ message: String) {
    Logger(subsystem: LoopDesk.providerID, category: "wallpaper").notice("\(message,privacy:.public)")
}
func traceLog(_ message: String) { extensionLog(message) }
@main final class LoopDeskExtension: NSObject, AppExtension {
    override required init() {
        super.init()
        _ = dlopen(
            "/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit",
            RTLD_LAZY)
        extensionLog("LoopDesk wallpaper provider started")
    }
    var configuration: some AppExtensionConfiguration { WallpaperExtensionConfig() }
}
