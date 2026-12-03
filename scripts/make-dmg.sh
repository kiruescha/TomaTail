#!/bin/bash
# Builds Tomatail.app and packs it into build/Tomatail.dmg: a window with the app
# and an Applications shortcut to drag it onto.
#
#   scripts/make-dmg.sh                 # build, sign, pack
#   GECKO_VERSION=1.2.0 scripts/make-dmg.sh
#
# Needs create-dmg (brew install create-dmg). Optional environment:
#   GECKO_VERSION, GECKO_BUILD, GECKO_UNIVERSAL  passed on to make-app.sh
#                                    (universal is on by default here)
#   GECKO_SIGN_IDENTITY              codesign identity; default: a "Developer ID
#                                    Application" certificate if the keychain has
#                                    one, else what make-app.sh picks
#   GECKO_DMG_PLAIN=1                skip the Finder window layout (no AppleScript;
#                                    for headless machines)
# Notarization runs only when a Developer ID identity signed the app and one of
# these is set (otherwise the .dmg is unsigned/ad-hoc and that is fine):
#   NOTARY_PROFILE                   a notarytool keychain profile name
#                                    (xcrun notarytool store-credentials)
#   APPLE_ID + APPLE_TEAM_ID + APPLE_APP_PASSWORD   (app-specific password)
set -euo pipefail
cd "$(dirname "$0")/.."
command -v create-dmg >/dev/null || { echo "create-dmg not found: brew install create-dmg" >&2; exit 1; }

if [ -z "${GECKO_SIGN_IDENTITY:-}" ]; then
  DEVID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Developer ID Application/ {print $2; exit}')"
  [ -n "$DEVID" ] && export GECKO_SIGN_IDENTITY="$DEVID"
fi
export GECKO_UNIVERSAL="${GECKO_UNIVERSAL:-1}"
scripts/make-app.sh release

APP=build/Tomatail.app
DMG=build/Tomatail.dmg
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
rm -f "$DMG"

ARGS=(
  --volname "Tomatail"
  --volicon Icon/AppIcon.icns
  --window-pos 200 120
  --window-size 540 360
  --icon-size 112
  --icon "Tomatail.app" 140 170
  --hide-extension "Tomatail.app"
  --app-drop-link 400 170
  --no-internet-enable
)
[ "${GECKO_DMG_PLAIN:-0}" = "1" ] && ARGS+=(--skip-jenkins)
# Finder's layout step talks to Finder over AppleScript and sometimes times
# out on CI machines; try once more without it rather than fail the build.
if ! create-dmg "${ARGS[@]}" "$DMG" "$STAGE"; then
  echo "create-dmg failed; retrying without the Finder layout" >&2
  rm -f "$DMG" build/rw.*.dmg
  create-dmg "${ARGS[@]}" --skip-jenkins "$DMG" "$STAGE"
fi

IDENTITY="${GECKO_SIGN_IDENTITY:-}"
case "$IDENTITY" in
  "Developer ID Application"*)
    codesign --force --timestamp --sign "$IDENTITY" "$DMG"
    NOTARY=()
    if [ -n "${NOTARY_PROFILE:-}" ]; then
      NOTARY=(--keychain-profile "$NOTARY_PROFILE")
    elif [ -n "${APPLE_ID:-}" ] && [ -n "${APPLE_TEAM_ID:-}" ] && [ -n "${APPLE_APP_PASSWORD:-}" ]; then
      NOTARY=(--apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" --password "$APPLE_APP_PASSWORD")
    fi
    if [ ${#NOTARY[@]} -gt 0 ]; then
      echo "Notarizing (this takes a few minutes)…"
      xcrun notarytool submit "$DMG" "${NOTARY[@]}" --wait
      xcrun stapler staple "$DMG"
      echo "Notarized and stapled."
    else
      echo "Signed with Developer ID, not notarized (no notary credentials set)."
    fi
    ;;
  *) echo "Not notarized: no Developer ID identity. Users open it with right-click > Open, or System Settings > Privacy & Security > Open Anyway." ;;
esac
echo "Built $DMG ($(du -h "$DMG" | cut -f1))"
