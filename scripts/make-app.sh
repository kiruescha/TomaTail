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
# Languages: the String Catalog compiles into one <lang>.lproj per language
# (Localizable.strings + .stringsdict for plurals). macOS picks the language
# from the user's list, or from System Settings > General > Language & Region
# > Applications. Keep the catalog current with scripts/sync-strings.sh.
xcrun xcstringstool compile Localization/Localizable.xcstrings --output-directory "$APP/Contents/Resources"
LANGS="$(cd "$APP/Contents/Resources" && for d in *.lproj; do printf '    <string>%s</string>\n' "${d%.lproj}"; done)"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Gecko</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key>
  <array>
$LANGS
  </array>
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
# Sign with a stable identity when there is one (an "Apple Development"
# certificate from Xcode): macOS ties the Accessibility permission ("Live
# Window Tracking") to the signature, and with an ad-hoc signature it forgets
# the grant after every rebuild. Override with GECKO_SIGN_IDENTITY=- for ad-hoc.
IDENTITY="${GECKO_SIGN_IDENTITY:-$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')}"
if [ -n "$IDENTITY" ] && [ "$IDENTITY" != "-" ] && codesign --force --sign "$IDENTITY" "$APP" 2>/dev/null; then
  echo "Signed with: $IDENTITY"
else
  codesign --force --sign - "$APP"
  echo "Signed ad-hoc (Accessibility permission won't survive rebuilds)"
fi
echo "Built $APP"
