#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/swift build -c release
bin="$(Scripts/swift build -c release --show-bin-path)"
app="$PWD/dist/MacMonitor.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp "$bin/MacMonitor" "$app/Contents/MacOS/MacMonitor"
if [[ ! -f "$app/Contents/Resources/MacMonitor.icns" || Scripts/Icon.swift -nt "$app/Contents/Resources/MacMonitor.icns" ]]; then
   CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache" xcrun swift Scripts/Icon.swift "$PWD/.build/MacMonitor.iconset"
   iconutil -c icns .build/MacMonitor.iconset -o "$app/Contents/Resources/MacMonitor.icns"
fi
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
ditto -c -k --keepParent "$app" "$PWD/dist/MacMonitor.zip"
echo "$app"
