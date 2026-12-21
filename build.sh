#!/bin/bash
# Builds build/MissionKeyControl.app (needs Xcode or the Command Line Tools: xcode-select --install)
set -euo pipefail
cd "$(dirname "$0")"

APP="build/MissionKeyControl.app"
BUNDLE_ID="dev.missionkeycontrol.MissionKeyControl"

rm -rf build
mkdir -p "$APP/Contents/MacOS"

echo "Compiling…"
swiftc -O -swift-version 5 Sources/main.swift -o "$APP/Contents/MacOS/MissionKeyControl"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>               <string>MissionKeyControl</string>
    <key>CFBundleDisplayName</key>        <string>MissionKeyControl</string>
    <key>CFBundleIdentifier</key>         <string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key>         <string>MissionKeyControl</string>
    <key>CFBundlePackageType</key>        <string>APPL</string>
    <key>CFBundleShortVersionString</key> <string>0.1.0</string>
    <key>CFBundleVersion</key>            <string>1</string>
    <key>LSMinimumSystemVersion</key>     <string>12.0</string>
    <key>LSUIElement</key>                <true/>
    <key>NSHighResolutionCapable</key>    <true/>
</dict>
</plist>
EOF

echo "Signing (ad-hoc)…"
codesign --force --sign - "$APP"

echo
echo "Built $APP"
echo "Install:  cp -R $APP /Applications/ && open /Applications/MissionKeyControl.app"
echo "After a rebuild, reset the permission if keys stop working:"
echo "  tccutil reset Accessibility ${BUNDLE_ID}"
