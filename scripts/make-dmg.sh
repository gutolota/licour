#!/usr/bin/env bash
# Builds a release Licour.app and packages it as build/Licour-<version>.dmg.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"

RUNTIME="${LICOUR_RUNTIME_DIR:-$BUILD_DIR/runtime/licour-runtime-x86_64-1}"
if [[ ! -f "$RUNTIME/RUNTIME.json" || ! -f "$RUNTIME-sources.tar" ]]; then
  echo 'Release DMG requires the Wine runtime and matching sources. Run scripts/build-runtime.sh first.' >&2
  exit 2
fi
CONFIGURATION=release "$ROOT_DIR/scripts/build-app.sh"
PACKAGED="$BUILD_DIR/Licour.app/Contents/Resources/Runtime/licour-runtime-x86_64-1"
bash "$ROOT_DIR/scripts/check-runtime.sh" "$PACKAGED" "$PACKAGED-sources.tar"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$BUILD_DIR/Licour.app/Contents/Info.plist")"
DMG="$BUILD_DIR/Licour-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cp -R "$BUILD_DIR/Licour.app" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Licour $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
(cd "$BUILD_DIR" && shasum -a 256 "$(basename "$DMG")") | tee "$DMG.sha256"
echo "DMG pronto em: $DMG"
