#!/bin/bash
# Brings Localization/Localizable.xcstrings up to date with the code, the way
# Xcode does on build: the Swift compiler lists every localizable string
# (Text("…"), String(localized:), LocalizedStringResource, .help(Text(…))),
# and xcstringstool merges them into the String Catalog. New strings appear
# untranslated, strings no longer in the code are marked stale.
# Then it prints what is still missing per language.
#
# Usage: scripts/sync-strings.sh
# Translate in Xcode (open Localization/Localizable.xcstrings) or by editing
# the JSON. Adding a language: add it in Xcode's catalog editor (or add its
# "localizations" entries), translate, rebuild with scripts/make-app.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
CATALOG=Localization/Localizable.xcstrings
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

# A build directory of its own, so the extra compiler flag doesn't force a
# full rebuild of the normal one each time.
swift build --product Gecko --build-path .build/strings \
  -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$OUT" >/dev/null
xcrun xcstringstool sync "$CATALOG" --stringsdata "$OUT"/*.stringsdata

/usr/bin/python3 - "$CATALOG" <<'PY'
import json, sys
cat = json.load(open(sys.argv[1]))
src = cat.get("sourceLanguage", "en")
strings = {k: v for k, v in cat["strings"].items() if v.get("shouldTranslate", True)}
langs = sorted({l for v in strings.values() for l in v.get("localizations", {})} - {src})
stale = [k for k, v in cat["strings"].items() if v.get("extractionState") == "stale"]
print(f"{len(strings)} strings to translate; languages: {', '.join(langs) or 'none yet'}")
for l in langs:
    missing = [k for k, v in strings.items() if l not in v.get("localizations", {})]
    print(f"  {l}: {len(missing)} missing" + "".join(f"\n      {k!r}" for k in missing))
if stale:
    print(f"{len(stale)} stale (no longer in the code; delete them in Xcode or the JSON):")
    for k in stale: print(f"      {k!r}")
PY
