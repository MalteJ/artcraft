#!/usr/bin/env bash
# Build one Craft app for Intel Macs with macOS 10.15 Catalina.
#
#   scripts/build.sh photocraft            latest upstream release
#   scripts/build.sh photocraft v0.24.6    a specific tag
#
# Downloads the sources into work/ and writes the disk image to dist/.
# Environment: WORK, DIST (folders), CATALINA_SDK (path to a macOS SDK), PREPARE_ONLY=1 (stop before building).
set -euo pipefail
BASE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$BASE/scripts/apps.sh"

APP="${1:?usage: scripts/build.sh <app> [tag]}"
case " ${APPS[*]} " in *" $APP "*) ;; *) echo "error: unknown app $APP (known: ${APPS[*]})" >&2; exit 2 ;; esac
TAG="${2:-}"
if [[ -z "$TAG" ]]; then TAG="$(gh release view -R "$UPSTREAM/$APP" --json tagName --jq .tagName)"; fi
[[ "$TAG" =~ ^[A-Za-z0-9._-]+$ ]] || { echo "error: bad tag: $TAG" >&2; exit 2; }

WORK="${WORK:-$BASE/work}"
export DIST="${DIST:-$BASE/dist}"
SRC="$WORK/$APP"
mkdir -p "$WORK" "$DIST"

fetch() { # fetch <repository> <ref> <folder>
  [[ -d "$3/.git" ]] || git init -q "$3"
  local try
  for try in 1 2 3 4; do
    git -C "$3" fetch -q --depth 1 "https://github.com/$UPSTREAM/$1.git" "$2" && break
    [[ "$try" = 4 ]] && { echo "error: could not download $1" >&2; exit 1; }
    echo "download of $1 failed (try $try of 4); retrying" >&2; sleep $((try * 5))
  done
  git -C "$3" -c advice.detachedHead=false checkout -q --force FETCH_HEAD
}

echo "==> $APP $TAG: sources"
fetch "$APP" "refs/tags/$TAG" "$SRC"
# Fonts and translations at exactly the commits the upstream release uses.
FONTS_REF="$(sed -nE 's/^ *craft-fonts-ref: *([0-9a-f]{40}).*/\1/p' "$SRC/.github/workflows/release.yml" | head -n 1)"
I18N_FILE="$(find "$SRC" -maxdepth 3 -name craft-i18n.rev -not -path '*/.git/*' | head -n 1)"
I18N_REF="$(grep -oE '[0-9a-f]{40}' "${I18N_FILE:-/dev/null}" | head -n 1 || true)"
[[ -n "$FONTS_REF" ]] || { echo "error: no pinned fonts found in $APP $TAG" >&2; exit 1; }
fetch craft-fonts "$FONTS_REF" "$WORK/fonts-$APP"
# VectorCraft does not pin (or read) craft-i18n in its release build.
if [[ -n "$I18N_REF" ]]; then
  fetch craft-i18n "$I18N_REF" "$WORK/i18n-$APP"
  export CRAFT_I18N_DIR="$WORK/i18n-$APP" CRAFT_I18N_REQUIRED=1
fi

echo "==> $APP $TAG: minimum macOS version 11.0 -> 10.15"
PKG="$SRC/packaging/macos"
perl -pi -e 's/MACOSX_DEPLOYMENT_TARGET=11\.0/MACOSX_DEPLOYMENT_TARGET=10.15/' "$PKG/package.sh"
perl -0pi -e 's|(<key>LSMinimumSystemVersion</key>\s*<string>)11\.0(</string>)|${1}10.15$2|' "$PKG/Info.plist.in"
grep -q 'MACOSX_DEPLOYMENT_TARGET=10\.15$' "$PKG/package.sh" && grep -q '<string>10\.15</string>' "$PKG/Info.plist.in" ||
  { echo "error: could not lower the minimum version; upstream changed these files" >&2; exit 1; }
git -C "$SRC" --no-pager diff --stat
if [[ "${PREPARE_ONLY:-0}" = 1 ]]; then echo "==> prepared $SRC"; exit 0; fi

SDK="${CATALINA_SDK:-/Library/Developer/CommandLineTools/SDKs/MacOSX15.2.sdk}"
if [[ -d "$SDK" ]]; then export SDKROOT="$SDK"; fi
echo "==> macOS SDK $(xcrun --sdk "${SDKROOT:-macosx}" --show-sdk-version)"
SHIM="$WORK/screen_capture.$APP.o"
clang -c -arch x86_64 -mmacosx-version-min=10.15 -o "$SHIM" "$BASE/shim/screen_capture.c"

export CARGO_TARGET_X86_64_APPLE_DARWIN_RUSTFLAGS="-C link-arg=$SHIM"
export CRAFT_FONTS_DIR="$WORK/fonts-$APP" CRAFT_FONTS_REQUIRED=1
export CARGO_TARGET_DIR="$SRC/target"
cd "$SRC"
rustup target add x86_64-apple-darwin
packaging/macos/package.sh --arch x86_64

echo "==> $APP $TAG: checks"
BUNDLE="$(find "$CARGO_TARGET_DIR/macos-package" -maxdepth 1 -name '*.app' | head -n 1)"
python3 "$BASE/scripts/audit.py" "$BUNDLE"
codesign --verify --strict --deep "$BUNDLE"
echo "==> done"
ls -lh "$DIST"
