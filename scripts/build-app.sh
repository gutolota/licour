#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PACKAGE_DIR="$ROOT_DIR/Packages/LicourCore"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/Licour.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
CONFIGURATION="${CONFIGURATION:-debug}"
SWIFTC_OPT=()
[ "$CONFIGURATION" = "release" ] && SWIFTC_OPT=(-O)

echo "[1/5] Compilando LicourCore..."
swift build --package-path "$PACKAGE_DIR" -c "$CONFIGURATION" --product LicourCore
BIN_PATH="$(swift build --package-path "$PACKAGE_DIR" -c "$CONFIGURATION" --show-bin-path)"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_RESOURCES"

echo "[2/5] Compilando LicourApp (SwiftUI)..."
SWIFT_SOURCES=()
while IFS= read -r file; do
  SWIFT_SOURCES+=("$file")
done < <(find "$ROOT_DIR/LicourApp/App" "$ROOT_DIR/LicourApp/Features" -name "*.swift" | sort)

INCLUDE_FLAGS=(-I "$BIN_PATH")
if [ -d "$BIN_PATH/Modules" ]; then
  INCLUDE_FLAGS+=(-I "$BIN_PATH/Modules")
fi

SDK_PATH="/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk"
/Library/Developer/CommandLineTools/usr/bin/swiftc \
  -parse-as-library \
  -swift-version 6 \
  ${SWIFTC_OPT[@]+"${SWIFTC_OPT[@]}"} \
  -target arm64-apple-macos14.0 \
  -sdk "$SDK_PATH" \
  -module-cache-path /tmp/licour-swift-cache \
  -plugin-path /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins \
  "${INCLUDE_FLAGS[@]}" \
  -L "$BIN_PATH" \
  -lLicourCore \
  -framework AppKit \
  -framework SwiftUI \
  "${SWIFT_SOURCES[@]}" \
  -o "$APP_MACOS/Licour"

echo "[3/5] Gerando Info.plist e AppIcon.icns..."
sed \
  -e 's/\$(EXECUTABLE_NAME)/Licour/g' \
  -e 's/\$(PRODUCT_NAME)/Licour/g' \
  -e 's/\$(DEVELOPMENT_LANGUAGE)/en/g' \
  "$ROOT_DIR/LicourApp/Resources/Info.plist" > "$APP_CONTENTS/Info.plist"

ICONSET_TMP="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET_TMP"
for size in 16x16 16x16@2x 32x32 32x32@2x 128x128 128x128@2x 256x256 256x256@2x 512x512 512x512@2x; do
  cp "$ROOT_DIR/LicourApp/Resources/Assets.xcassets/AppIcon.appiconset/icon_${size}_dark.png" "$ICONSET_TMP/icon_${size}.png"
done
/usr/bin/iconutil -c icns "$ICONSET_TMP" -o "$APP_RESOURCES/AppIcon.icns"
rm -rf "$(dirname "$ICONSET_TMP")"

echo "[4/5] Copiando recursos (Recipes e StudioIcons)..."
cp -R "$ROOT_DIR/Recipes" "$APP_RESOURCES/Recipes"
for LPROJ in "$ROOT_DIR"/LicourApp/Resources/*.lproj; do
  [ -d "$LPROJ" ] || continue
  DEST_LPROJ="$APP_RESOURCES/$(basename "$LPROJ")"
  mkdir -p "$DEST_LPROJ"
  if [ -f "$LPROJ/Localizable.strings" ]; then
    cp "$LPROJ/Localizable.strings" "$DEST_LPROJ/Localizable.strings"
  fi
done
mkdir -p "$APP_RESOURCES/en.lproj"
if [ -d "$ROOT_DIR/LicourApp/Resources/StudioIcons" ]; then
  cp -R "$ROOT_DIR/LicourApp/Resources/StudioIcons" "$APP_RESOURCES/StudioIcons"
fi

echo "[5/5] Assinando bundle (ad-hoc)..."
/usr/bin/codesign --force --deep --sign - "$APP_BUNDLE"

echo "Licour.app pronto em: $APP_BUNDLE"
