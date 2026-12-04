#!/bin/bash
# Builds Tomatail.app (menu bar app, no Dock icon) into ./build and signs it.
# Usage: scripts/make-app.sh [debug|release]   then: open build/Tomatail.app
# (The Swift package and its product are still called Gecko inside; the bundle
# identifier stays dev.gecko.desktop-companion so settings, the tray folder and
# the Accessibility grant carry over.)
#
# Optional environment:
#   GECKO_VERSION=1.2.0      version shown in Finder/About (default 0.1.0)
#   GECKO_BUILD=42           build number (default 1)
#   GECKO_UNIVERSAL=1        Apple Silicon + Intel in one binary
#   GECKO_SIGN_IDENTITY=...  codesign identity; "-" for ad-hoc. A "Developer ID
#                            Application" identity also turns on the hardened
#                            runtime, which notarization needs.
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
VERSION="${GECKO_VERSION:-0.1.0}"
BUILD="${GECKO_BUILD:-1}"
if [ "${GECKO_UNIVERSAL:-0}" = "1" ]; then
  ARCHS=(--arch arm64 --arch x86_64)
else
  ARCHS=()
fi
swift build -c "$CONFIG" --product Gecko ${ARCHS[@]+"${ARCHS[@]}"}
BIN="$(swift build -c "$CONFIG" --show-bin-path ${ARCHS[@]+"${ARCHS[@]}"})/Gecko"

APP=build/Tomatail.app
rm -rf "$APP" build/Gecko.app  # old name
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Tomatail"
# App icon: Icon/AppIcon.icns, made from Icon/AppIcon-1024.png by
# scripts/make-icon.sh. Swap the PNG for a new drawing and rerun that script.
cp Icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Painted characters (Art/PaintedPets/<id>/mesh, made by make_painted_pet.py).
mkdir -p "$APP/Contents/Resources/PaintedPets"
for d in Art/PaintedPets/*/mesh; do
    id="$(basename "$(dirname "$d")")"
    cp -R "$d" "$APP/Contents/Resources/PaintedPets/$id"
done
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
  <key>CFBundleName</key><string>Tomatail</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>CFBundleLocalizations</key>
  <array>
$LANGS
  </array>
  <key>CFBundleDisplayName</key><string>Tomatail</string>
  <key>CFBundleIdentifier</key><string>dev.gecko.desktop-companion</string>
  <key>CFBundleExecutable</key><string>Tomatail</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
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
SIGN_OPTS=()
case "$IDENTITY" in "Developer ID Application"*) SIGN_OPTS=(--options runtime --timestamp) ;; esac
if [ -n "$IDENTITY" ] && [ "$IDENTITY" != "-" ] && codesign --force ${SIGN_OPTS[@]+"${SIGN_OPTS[@]}"} --sign "$IDENTITY" "$APP" 2>/dev/null; then
  echo "Signed with: $IDENTITY"
else
  codesign --force --sign - "$APP"
  echo "Signed ad-hoc (Accessibility permission won't survive rebuilds)"
fi
echo "Built $APP"
