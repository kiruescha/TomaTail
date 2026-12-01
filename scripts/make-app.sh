#!/bin/bash
# Builds Gecko.app (menu bar app, no Dock icon) into ./build and ad-hoc signs it.
# Usage: scripts/make-app.sh [debug|release]   then: open build/Gecko.app
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
swift build -c "$CONFIG" --product Gecko
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Gecko"

APP=build/Gecko.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Gecko"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Gecko</string>
  <key>CFBundleDisplayName</key><string>Gecko</string>
  <key>CFBundleIdentifier</key><string>dev.gecko.desktop-companion</string>
  <key>CFBundleExecutable</key><string>Gecko</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
# Ad-hoc signature. Phase 4 (Accessibility) will need a stable signing
# identity, otherwise macOS forgets the permission after every rebuild.
codesign --force --sign - "$APP"
echo "Built $APP"
