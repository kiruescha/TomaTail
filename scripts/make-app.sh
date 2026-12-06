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
#   TOMATAIL_FEED_URL=...    Sparkle update feed (default https://tomatail.app/appcast.xml)
# Updates: the public half of the Sparkle signing key is read from
# Updates/sparkle-public-key.txt; without it the app is built with updates off.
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
BINDIR="$(swift build -c "$CONFIG" --show-bin-path ${ARCHS[@]+"${ARCHS[@]}"})"
BIN="$BINDIR/Gecko"

APP=build/Tomatail.app
rm -rf "$APP" build/Gecko.app  # old name
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Tomatail"
# Sparkle (in-app updates). ditto keeps the framework's symlinks and modes.
mkdir -p "$APP/Contents/Frameworks"
ditto "$BINDIR/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
# Tomatail isn't sandboxed, so Sparkle's XPC services are never used.
rm -rf "$APP/Contents/Frameworks/Sparkle.framework/Versions/B/XPCServices" \
       "$APP/Contents/Frameworks/Sparkle.framework/XPCServices"
FEED_URL="${TOMATAIL_FEED_URL:-https://tomatail.app/appcast.xml}"
PUBLIC_KEY="$(tr -d '[:space:]' < Updates/sparkle-public-key.txt 2>/dev/null || true)"
if [ -n "$PUBLIC_KEY" ]; then
  SPARKLE_KEYS="  <key>SUFeedURL</key><string>$FEED_URL</string>
  <key>SUPublicEDKey</key><string>$PUBLIC_KEY</string>"
else
  SPARKLE_KEYS=""
  echo "Note: no Updates/sparkle-public-key.txt, so this build has in-app updates off" >&2
fi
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
$SPARKLE_KEYS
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
# Inside out: Sparkle's helpers, the framework, then the app.
SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
sign_all() {
  local id="$1"; shift
  local f
  for f in "$SPARKLE/Versions/B/Autoupdate" "$SPARKLE/Versions/B/Updater.app" "$SPARKLE" "$APP"; do
    [ -e "$f" ] || continue
    codesign --force "$@" --sign "$id" "$f" || return 1
  done
}
if [ -n "$IDENTITY" ] && [ "$IDENTITY" != "-" ] && sign_all "$IDENTITY" ${SIGN_OPTS[@]+"${SIGN_OPTS[@]}"} 2>/dev/null; then
  echo "Signed with: $IDENTITY"
else
  sign_all -
  echo "Signed ad-hoc (Accessibility permission won't survive rebuilds)"
fi
echo "Built $APP"
