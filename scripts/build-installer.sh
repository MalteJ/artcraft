#!/usr/bin/env bash
# Build Craft Installer.app and its zip for Intel Macs with macOS 10.15.
# Environment: DIST (output folder), GITHUB_REPOSITORY (owner/name whose releases it installs).
set -euo pipefail
BASE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST="${DIST:-$BASE/dist}"
VERSION="$(cat "$BASE/installer/VERSION")"
REPO="${GITHUB_REPOSITORY:-MalteJ/artcraft}"
APP="$DIST/Craft Installer.app"
ZIP="$DIST/Craft-Installer-$VERSION.zip"
rm -rf "$APP" "$ZIP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
sed "s/@VERSION@/$VERSION/g" "$BASE/installer/Info.plist" > "$APP/Contents/Info.plist"
plutil -lint -s "$APP/Contents/Info.plist"
clang -arch x86_64 -mmacosx-version-min=10.15 -isysroot "$(xcrun --sdk "${SDKROOT:-macosx}" --show-sdk-path)" \
  -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter -Werror -Werror=unguarded-availability \
  "-DREPO=@\"$REPO\"" -framework AppKit "$BASE/installer/main.m" -o "$APP/Contents/MacOS/CraftInstaller"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir "$TMP/icon.iconset"
clang -fobjc-arc -framework AppKit "$BASE/installer/icon.m" -o "$TMP/icon"
"$TMP/icon" "$TMP/icon.iconset"
iconutil -c icns -o "$APP/Contents/Resources/CraftInstaller.icns" "$TMP/icon.iconset"
codesign --force --sign - "$APP"
python3 "$BASE/scripts/audit.py" "$APP"
ditto -c -k --keepParent "$APP" "$ZIP"
(cd "$DIST" && shasum -a 256 "$(basename "$ZIP")" > installer-SHA256SUMS.txt)
ls -lh "$ZIP"
