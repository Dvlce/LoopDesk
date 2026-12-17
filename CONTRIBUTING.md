# Contributing to LoopDesk

Build with `./Scripts/build.sh` and run `./Scripts/test.sh` before sending a pull request. Format Swift with `xcrun swift-format format --in-place --recursive Sources WallpaperExtension Tests Scripts`.

For UI work, use `--no-wallpaper --data-root /tmp/loopdesk-demo` and generated fixtures. Keep personal wallpapers, library JSON, video files and machine-specific paths out of commits. Screenshots in the repository must use artwork you can share.

Wallpaper registration must back up the existing store and preserve unrelated later changes on restore. Do not alter authentication, SIP, screen-lock policy or global security settings. Changes involving private APIs should describe the macOS version on which they were tested.

A bug report is most helpful with macOS version, Mac model, file type, reproduction steps and whether the issue occurs on the desktop, lock screen or both. Do not post personal media without checking its contents and redistribution rights.
