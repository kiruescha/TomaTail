#!/bin/bash
# Writes the Sparkle update feed for one release: build/appcast.xml.
#
#   scripts/make-appcast.sh 0.2.0 42 build/Tomatail.dmg
#     0.2.0  version (the tag without "v"), 42 build number (CFBundleVersion)
#
# Signs the .dmg with the Sparkle EdDSA key: from SPARKLE_PRIVATE_KEY when set
# (GitHub Actions secret), else from the login keychain (generate_keys put it
# there). The feed lists only this release; the app finds it through
#   https://tomatail.app/appcast.xml
#   -> https://github.com/<repo>/releases/latest/download/appcast.xml
# so it goes live when the GitHub release is published. Optional environment:
#   TOMATAIL_REPO   owner/repo for the download link (default: GITHUB_REPOSITORY
#                   or kiruescha/TomaTail)
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:?version, e.g. 0.2.0}"
BUILD="${2:?build number}"
DMG="${3:-build/Tomatail.dmg}"
REPO="${TOMATAIL_REPO:-${GITHUB_REPOSITORY:-kiruescha/TomaTail}}"
TAG="v$VERSION"
SIGN=.build/artifacts/sparkle/Sparkle/bin/sign_update
[ -x "$SIGN" ] || swift package resolve >/dev/null
[ -x "$SIGN" ] || { echo "sign_update not found at $SIGN" >&2; exit 1; }

# Prints: sparkle:edSignature="…" length="…"
if [ -n "${SPARKLE_PRIVATE_KEY:-}" ]; then
  ATTRS="$(printf '%s' "$SPARKLE_PRIVATE_KEY" | "$SIGN" --ed-key-file - "$DMG")"
else
  ATTRS="$("$SIGN" "$DMG")"
fi
case "$ATTRS" in *edSignature=*length=*) ;; *) echo "sign_update failed: $ATTRS" >&2; exit 1 ;; esac

# The private key must belong to the public key the app ships with, or every
# installed copy would refuse the update.
PUBLIC_KEY="$(tr -d '[:space:]' < Updates/sparkle-public-key.txt 2>/dev/null || true)"
[ -n "$PUBLIC_KEY" ] || { echo "Updates/sparkle-public-key.txt is missing" >&2; exit 1; }
if [ -n "${SPARKLE_PRIVATE_KEY:-}" ]; then
  CHECK="$(mktemp -d)/check.swift"
  cat > "$CHECK" <<'SWIFT'
import CryptoKit
import Foundation
let text = String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
let seed = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines))!
print(try! Curve25519.Signing.PrivateKey(rawRepresentation: seed).publicKey.rawRepresentation.base64EncodedString())
SWIFT
  DERIVED="$(printf '%s' "$SPARKLE_PRIVATE_KEY" | swift "$CHECK")"
  rm -rf "$(dirname "$CHECK")"
else
  DERIVED="$(.build/artifacts/sparkle/Sparkle/bin/generate_keys -p | tail -1 | tr -d '[:space:]')"
fi
if [ "$DERIVED" != "$PUBLIC_KEY" ]; then
  echo "The Sparkle private key does not match Updates/sparkle-public-key.txt" >&2
  exit 1
fi

DATE="$(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S +0000')"
mkdir -p build
cat > build/appcast.xml <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Tomatail</title>
    <link>https://tomatail.app</link>
    <item>
      <title>Tomatail $VERSION</title>
      <pubDate>$DATE</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <sparkle:fullReleaseNotesLink>https://github.com/$REPO/releases/tag/$TAG</sparkle:fullReleaseNotesLink>
      <enclosure url="https://github.com/$REPO/releases/download/$TAG/$(basename "$DMG")"
                 type="application/octet-stream"
                 $ATTRS />
    </item>
  </channel>
</rss>
XML
echo "Wrote build/appcast.xml for Tomatail $VERSION (build $BUILD)"
