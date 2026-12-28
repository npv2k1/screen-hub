#!/bin/bash
# Builds "dist/Screen Hub.app". Set VERSION to stamp it, UNIVERSAL=1 to include Intel, and
# CODESIGN_IDENTITY to sign with a certificate instead of ad hoc.
set -euo pipefail
cd "$(dirname "$0")/.."

version="${VERSION:-0.0.0}"
app="dist/Screen Hub.app"
args=(-c release)
if [[ "${UNIVERSAL:-0}" == 1 ]]; then args+=(--arch arm64 --arch x86_64); fi

swift build "${args[@]}" --product ScreenHub
bin="$(swift build "${args[@]}" --show-bin-path)"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin/ScreenHub" "$app/Contents/MacOS/ScreenHub"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>ScreenHub</string>
    <key>CFBundleIdentifier</key><string>io.github.npv2k1.screenhub</string>
    <key>CFBundleName</key><string>Screen Hub</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$version</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSLocalNetworkUsageDescription</key><string>Screen Hub streams your virtual display to paired Android devices on your local Wi-Fi network.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_screenhub._tcp</string>
    </array>
    <key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign "${CODESIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
echo "Built $PWD/$app"
