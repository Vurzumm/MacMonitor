#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/ModuleCache"
app="$PWD/.build/Screen Tile.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>ScreenTile</string>
<key>CFBundleIdentifier</key><string>local.macmonitor.screentile</string>
<key>CFBundleName</key><string>Screen Tile</string>
<key>CFBundleDisplayName</key><string>Screen Tile</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSScreenCaptureUsageDescription</key><string>Test capture of a solid color tile in this app only.</string>
</dict></plist>
EOF
xcrun swiftc -parse-as-library Tests/Fixtures/ScreenTile.swift -o "$app/Contents/MacOS/ScreenTile"
cp "$app/Contents/MacOS/ScreenTile" "$app/Contents/MacOS/ScreenTileHelper"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"
