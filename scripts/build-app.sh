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
  -module-cache-path "$BUILD_DIR/swift-module-cache" \
  -plugin-path /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins \
  "${INCLUDE_FLAGS[@]}" \
  -L "$BIN_PATH" \
  -lLicourCore \
  -framework AppKit \
  -framework SwiftUI \
  "${SWIFT_SOURCES[@]}" \
  -o "$APP_MACOS/Licour"

# Remove SwiftPM object paths from the release executable before signing the app.
if [ "$CONFIGURATION" = release ]; then
  /usr/bin/strip -S "$APP_MACOS/Licour"
fi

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

# Bundle Live AOT recompiler scripts and prebuilt Windows runtime DLL/injector (~300 KB)
AOT_SRC_DIR="${LICOUR_AOT_DIR:-$ROOT_DIR/../licour-recompiler-wholeaot}"
if [ -f "$AOT_SRC_DIR/tools/licour_aotd.py" ]; then
  AOT_DST="$APP_RESOURCES/AOT"
  mkdir -p "$AOT_DST/tools" "$AOT_DST/runtime" "$AOT_DST/bench" "$AOT_DST/build"
  cp "$AOT_SRC_DIR/lift.py" "$AOT_SRC_DIR/pe.py" "$AOT_DST/"
  touch "$AOT_DST/tools/__init__.py"
  for f in licour_aotd.py whole_aot.py aot_cache.py build_aot_v1.py build_aot_v2.py build_aot_v2_inproc.py build_aot_v21.py; do
    if [ ! -f "$AOT_SRC_DIR/tools/$f" ]; then
      echo "ERRO: arquivo AOT obrigatório ausente: $AOT_SRC_DIR/tools/$f" >&2
      exit 1
    fi
    cp "$AOT_SRC_DIR/tools/$f" "$AOT_DST/tools/"
  done
  for opt_f in "$AOT_SRC_DIR"/tools/aot_*.py; do
    if [ -f "$opt_f" ]; then
      cp "$opt_f" "$AOT_DST/tools/"
    fi
  done
  cp "$AOT_SRC_DIR/runtime/licour_aot_runtime.c" "$AOT_SRC_DIR/runtime/licour_live_abi.h" "$AOT_DST/runtime/"
  cp "$AOT_SRC_DIR/bench/licour_inject.c" "$AOT_DST/bench/"
  if [ -f "$AOT_SRC_DIR/build/licour_aot_runtime.dll" ] && [ -f "$AOT_SRC_DIR/build/licour_inject.exe" ]; then
    cp "$AOT_SRC_DIR/build/licour_aot_runtime.dll" "$AOT_SRC_DIR/build/licour_inject.exe" "$AOT_DST/build/"
    touch "$AOT_DST/build/licour_aot_runtime.dll" "$AOT_DST/build/licour_inject.exe"
  fi
  AOT_VERIFY_PY="${LICOUR_AOT_PYTHON:-$HOME/dev/licour-recompiler/.venv/bin/python}"
  if [ -x "$AOT_VERIFY_PY" ]; then
    (cd /tmp && PYTHONPATH="" "$AOT_VERIFY_PY" -B "$AOT_DST/tools/licour_aotd.py" --help >/dev/null)
  fi
  echo "    Live AOT incluído e verificado: $AOT_SRC_DIR"
fi

# Bundle Static Recompiler v3 (whole-binary ARM64EC PE recompiler)
STATIC_V3_SRC_DIR="${LICOUR_STATIC_V3_DIR:-$ROOT_DIR/../licour-static-v3}"
if [ -f "$STATIC_V3_SRC_DIR/tools/licour_v3.py" ]; then
  V3_DST="$APP_RESOURCES/StaticV3"
  mkdir -p "$V3_DST/tools" "$V3_DST/runtime"
  cp "$STATIC_V3_SRC_DIR/lift.py" "$STATIC_V3_SRC_DIR/pe.py" "$V3_DST/"
  touch "$V3_DST/tools/__init__.py"
  for f in static_opt.py toolchain.py recompile_exe.py recompile_arm64ec_dll.py recompile_arm64ec_exe.py recompile_arm64ec_exe_multitu.py licour_v3.py; do
    if [ ! -f "$STATIC_V3_SRC_DIR/tools/$f" ]; then
      echo "ERRO: arquivo StaticV3 obrigatório ausente: $STATIC_V3_SRC_DIR/tools/$f" >&2
      exit 1
    fi
    cp "$STATIC_V3_SRC_DIR/tools/$f" "$V3_DST/tools/"
  done
  cp "$STATIC_V3_SRC_DIR/runtime/arm64ec_dll_rt.c" "$STATIC_V3_SRC_DIR/runtime/arm64ec_whole_rt.c" "$STATIC_V3_SRC_DIR/runtime/licour_exit_x64.S" "$V3_DST/runtime/"
  V3_VERIFY_PY="${LICOUR_AOT_PYTHON:-$HOME/dev/licour-recompiler/.venv/bin/python}"
  if [ -x "$V3_VERIFY_PY" ]; then
    (cd /tmp && PYTHONPATH="" "$V3_VERIFY_PY" -B "$V3_DST/tools/licour_v3.py" toolchain-status >/dev/null)
  fi
  echo "    Static Recompiler v3 incluído e verificado: $STATIC_V3_SRC_DIR"
fi

# Bundled Wine runtime (x86_64 host libraries for the Rosetta engines) plus its LGPL corresponding
# source. Build it with scripts/build-runtime.sh; override the location with LICOUR_RUNTIME_DIR.
RUNTIME_DIR="${LICOUR_RUNTIME_DIR:-$ROOT_DIR/build/runtime/licour-runtime-x86_64-1}"
if [ -f "$RUNTIME_DIR/RUNTIME.json" ]; then
  bash "$ROOT_DIR/scripts/check-runtime.sh" "$RUNTIME_DIR" "$RUNTIME_DIR-sources.tar"
  mkdir -p "$APP_RESOURCES/Runtime"
  cp -R "$RUNTIME_DIR" "$APP_RESOURCES/Runtime/licour-runtime-x86_64-1"
  if [ -f "$RUNTIME_DIR-sources.tar" ]; then
    cp "$RUNTIME_DIR-sources.tar" "$APP_RESOURCES/Runtime/"
  fi
  echo "    runtime incluído: $RUNTIME_DIR"
else
  echo "    AVISO: runtime ausente em $RUNTIME_DIR; o app exigirá importação manual" >&2
fi

# Optional non-commercial game evaluation package. Do not deep re-sign Apple code.
if [ -n "${LICOUR_D3DMETAL_DIR:-}" ]; then
  python3 "$ROOT_DIR/scripts/check-d3dmetal.py" "$LICOUR_D3DMETAL_DIR"
  cp -R "$LICOUR_D3DMETAL_DIR" "$APP_RESOURCES/D3DMetal"
fi
cp "$ROOT_DIR/THIRD_PARTY_NOTICES.md" "$ROOT_DIR/LICENSE" "$APP_RESOURCES/"
echo "[5/5] Assinando bundle (ad-hoc)..."
/usr/bin/codesign --force --sign - "$APP_BUNDLE"
/usr/bin/codesign --verify --deep --strict "$APP_BUNDLE"
if [ -n "${LICOUR_D3DMETAL_DIR:-}" ]; then
  python3 "$ROOT_DIR/scripts/check-d3dmetal.py" "$APP_RESOURCES/D3DMetal"
fi

echo "Licour.app pronto em: $APP_BUNDLE"
