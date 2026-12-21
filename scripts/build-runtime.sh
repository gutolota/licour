#!/bin/bash
# Builds Licour's own x86_64 Wine runtime libraries from official, pinned source tarballs.
#
# The Sikarugir/WineCX engines (x86_64, run under Rosetta 2) need a few host libraries that are not
# part of macOS: libinotify (hard-linked by wineserver and winebus.so), FreeType (fonts), GnuTLS
# (TLS/crypto for bcrypt, crypt32, secur32) and SDL2 (game controllers). This script compiles them
# for x86_64 so Licour never has to copy them from someone else's release.
#
# Usage: scripts/build-runtime.sh [--dry-run] [--fetch-only] [--out DIR] [--work DIR] [--jobs N]
#   --dry-run     print the plan and the pinned sources, change nothing
#   --fetch-only  download and verify the source tarballs, then stop
#
# Output (default build/runtime/):
#   licour-runtime-x86_64-<version>/lib/*.dylib   libraries, install names @rpath/@loader_path
#   licour-runtime-x86_64-<version>/licenses/     upstream licence texts
#   licour-runtime-x86_64-<version>/RUNTIME.json  manifest read by `licour engine import-runtime`
#   licour-runtime-x86_64-<version>-sources.tar   the exact source tarballs plus this script
#                                                 (corresponding source for the LGPL components)
#
# Requirements: Xcode Command Line Tools (clang, make), cmake, curl, shasum; on Apple Silicon also
# Rosetta 2 (configure runs x86_64 test programs). The output is always x86_64. Nothing outside
# --out/--work is touched.
set -euo pipefail

RUNTIME_VERSION="1"
ARCH="x86_64"
DEPLOYMENT_TARGET="14.0"   # same minimum as Licour.app

# name|version|url|sha256|licence (SPDX)|licence files (space separated, relative to the source dir)
COMPONENTS=(
  "libinotify|20240724|https://github.com/libinotify-kqueue/libinotify-kqueue/releases/download/20240724/libinotify-20240724.tar.gz|5cc3fb7af407b17b7daa871cc98bb882716c4b5c296fadfb66bfe86c37cc599c|MIT|LICENSE"
  "freetype|2.14.3|https://download.savannah.gnu.org/releases/freetype/freetype-2.14.3.tar.xz|36bc4f1cc413335368ee656c42afca65c5a3987e8768cc28cf11ba775e785a5f|FTL OR GPL-2.0-or-later|LICENSE.TXT docs/FTL.TXT docs/GPLv2.TXT"
  "gmp|6.3.0|https://gmplib.org/download/gmp/gmp-6.3.0.tar.xz|a3c2b80201b89e68616f4ad30bc66aee4927c3ce50e33929ca819d5c43538898|LGPL-3.0-or-later OR GPL-2.0-or-later|COPYING.LESSERv3 COPYINGv2 COPYINGv3"
  "nettle|3.10.2|https://ftp.gnu.org/gnu/nettle/nettle-3.10.2.tar.gz|fe9ff51cb1f2abb5e65a6b8c10a92da0ab5ab6eaf26e7fc2b675c45f1fb519b5|LGPL-3.0-or-later OR GPL-2.0-or-later|COPYING.LESSERv3 COPYINGv2 COPYINGv3"
  "libtasn1|4.21.0|https://ftp.gnu.org/gnu/libtasn1/libtasn1-4.21.0.tar.gz|1d8a444a223cc5464240777346e125de51d8e6abf0b8bac742ac84609167dc87|LGPL-2.1-or-later|COPYING.LESSERv2 COPYING"
  "gnutls|3.8.14|https://www.gnupg.org/ftp/gcrypt/gnutls/v3.8/gnutls-3.8.14.tar.xz|7e2d258071f5db9620aa7ff34259331d004f7beafa3eb18560cfaf60acfbf02a|LGPL-2.1-or-later|COPYING.LESSERv2 COPYING"
  "SDL2|2.32.10|https://github.com/libsdl-org/SDL/releases/download/release-2.32.10/SDL2-2.32.10.tar.gz|5f5993c530f084535c65a6879e9b26ad441169b3e25d789d83287040a9ca5165|Zlib|LICENSE.txt"
)

# Libraries the engines load (by leaf name) and therefore must exist in lib/.
REQUIRED_LIBS=(libinotify.0.dylib libfreetype.6.dylib libgnutls.30.dylib libSDL2-2.0.0.dylib)
LIBS=("${REQUIRED_LIBS[@]}" libnettle.8.dylib libhogweed.6.dylib libgmp.10.dylib libtasn1.6.dylib)

# Machine-readable pins for check-runtime.sh; never fetch or build in this mode.
if [ "${1:-}" = --contract ]; then
  printf '%s|%s|%s\n' "$RUNTIME_VERSION" "$ARCH" "$DEPLOYMENT_TARGET"
  printf '%s\n' "${LIBS[*]}" "${COMPONENTS[@]}"
  exit 0
fi

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/runtime"
WORK=""
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || echo 4)"
DRY_RUN=0
FETCH_ONLY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --fetch-only) FETCH_ONLY=1 ;;
    --out) OUT="$2"; shift ;;
    --work) WORK="$2"; shift ;;
    --jobs) JOBS="$2"; shift ;;
    -h|--help) sed -n '2,24p' "$0"; exit 0 ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done
WORK="${WORK:-$OUT/work}"
NAME="licour-runtime-$ARCH-$RUNTIME_VERSION"
DEST="$OUT/$NAME"
SRC_CACHE="$WORK/sources"
PREFIX="$WORK/prefix"

field() { echo "$1" | cut -d'|' -f"$2"; }

echo "Licour runtime $RUNTIME_VERSION ($ARCH, macOS >= $DEPLOYMENT_TARGET)"
for c in "${COMPONENTS[@]}"; do
  printf '  %-10s %-9s %s\n             sha256 %s  licence %s\n' \
    "$(field "$c" 1)" "$(field "$c" 2)" "$(field "$c" 3)" "$(field "$c" 4)" "$(field "$c" 5)"
done
echo "Output: $DEST"
if [ "$DRY_RUN" = 1 ]; then
  echo "Dry run: steps would be fetch+verify -> build (libinotify, freetype, gmp, nettle, libtasn1, gnutls, SDL2)"
  echo "         -> copy dylibs -> rewrite install names -> ad-hoc sign -> licences + RUNTIME.json -> sources tar"
  exit 0
fi

for tool in clang make curl shasum cmake install_name_tool codesign lipo otool; do
  command -v "$tool" >/dev/null || { echo "Missing required tool: $tool" >&2; exit 1; }
done

mkdir -p "$SRC_CACHE"
fetch() {
  local name="$1" url="$2" sha="$3" file
  file="$SRC_CACHE/$(basename "$url")"
  if [ ! -f "$file" ] || [ "$(shasum -a 256 "$file" | cut -d' ' -f1)" != "$sha" ]; then
    echo "Fetching $name: $url"
    curl -fsSL --retry 3 -o "$file.part" "$url"
    mv "$file.part" "$file"
  fi
  local actual
  actual="$(shasum -a 256 "$file" | cut -d' ' -f1)"
  if [ "$actual" != "$sha" ]; then
    echo "SHA-256 mismatch for $file: expected $sha, got $actual" >&2
    rm -f "$file"
    exit 1
  fi
}
for c in "${COMPONENTS[@]}"; do fetch "$(field "$c" 1)" "$(field "$c" 3)" "$(field "$c" 4)"; done
echo "All source tarballs verified."
[ "$FETCH_ONLY" = 1 ] && exit 0

# --- toolchain: always x86_64, never pick up Homebrew's arm64 libraries or headers ---
# Configure scripts run their x86_64 test programs directly (under Rosetta 2 on Apple Silicon), so the
# build is declared native x86_64 rather than cross: several checks (libinotify, gnutls) refuse to
# guess when cross-compiling.
HOST_TRIPLE="x86_64-apple-darwin"
BUILD_TRIPLE="$HOST_TRIPLE"
if [ "$(uname -m)" = arm64 ] && ! arch -x86_64 /usr/bin/true 2>/dev/null; then
  echo "Rosetta 2 is required to build the x86_64 runtime on Apple Silicon:" >&2
  echo "  softwareupdate --install-rosetta" >&2
  exit 1
fi
export MACOSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET"
export CC="clang -arch $ARCH"
export CXX="clang++ -arch $ARCH"
export OBJC="clang -arch $ARCH"
export CC_FOR_BUILD="clang"
# Fail loudly instead of silently using APIs newer than the deployment target.
export CFLAGS="-O2 -Werror=unguarded-availability-new -ffile-prefix-map=$WORK=/build"
export CXXFLAGS="-O2"
export CPPFLAGS="-I$PREFIX/include"
export LDFLAGS="-L$PREFIX/lib -Wl,-headerpad_max_install_names"
export PKG_CONFIG_LIBDIR="$PREFIX/lib/pkgconfig"
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig"
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:$(dirname "$(command -v cmake)"):$(dirname "$(command -v pkg-config 2>/dev/null || echo /usr/bin/true)")"
unset CPATH LIBRARY_PATH DYLD_LIBRARY_PATH DYLD_FALLBACK_LIBRARY_PATH

# Functions the current SDK has but the deployment target lacks. Configure finds them with link
# tests, so tell it they are missing (gnulib and the projects ship fallbacks).
NEWER_THAN_TARGET=(ac_cv_func_fdclosedir=no ac_cv_func_strchrnul=no)

rm -rf "$WORK/build" "$PREFIX"
mkdir -p "$WORK/build" "$PREFIX"
LOGS="$WORK/logs"; mkdir -p "$LOGS"

unpack() {  # unpack <name> -> echoes the source dir
  local c url dir
  for c in "${COMPONENTS[@]}"; do [ "$(field "$c" 1)" = "$1" ] && url="$(field "$c" 3)"; done
  tar -xf "$SRC_CACHE/$(basename "$url")" -C "$WORK/build"
  dir="$(tar -tf "$SRC_CACHE/$(basename "$url")" | awk -F/ 'NR==1 {print $1}')"
  echo "$WORK/build/$dir"
}

autotools() {  # autotools <name> <configure args...>
  local name="$1"; shift
  local src; src="$(unpack "$name")"
  echo "Building $name..."
  ( cd "$src" \
    && ./configure --host="$HOST_TRIPLE" --build="$BUILD_TRIPLE" --prefix="$PREFIX" \
         --enable-shared --disable-static "${NEWER_THAN_TARGET[@]}" "$@" \
    && make -j"$JOBS" && make install ) >"$LOGS/$name.log" 2>&1 \
    || { echo "Build of $name failed; see $LOGS/$name.log" >&2; tail -30 "$LOGS/$name.log" >&2; exit 1; }
}

START=$(date +%s)
autotools libinotify
autotools freetype --without-harfbuzz --without-png --without-bzip2 --without-brotli --with-zlib=no
autotools gmp
autotools nettle --disable-documentation --disable-openssl
autotools libtasn1 --disable-doc
# gnutls' priority.c calls strchrnul (macOS 15.4+) via the SDK declaration even when gnulib builds
# its fallback; rename it so both the call and gnulib's gl/strchrnul.c use the fallback.
CFLAGS="$CFLAGS -Dstrchrnul=licour_gl_strchrnul" \
autotools gnutls --sysconfdir=/etc --with-included-unistring --without-p11-kit \
  --without-idn --without-zlib --without-brotli --without-zstd --without-tpm --without-tpm2 \
  --disable-doc --disable-manpages --disable-tests --disable-tools --disable-cxx --disable-nls \
  --disable-guile --disable-libdane

src="$(unpack SDL2)"
echo "Building SDL2..."
( cmake -S "$src" -B "$src/build" -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$PREFIX" \
    -DCMAKE_OSX_ARCHITECTURES="$ARCH" -DCMAKE_OSX_DEPLOYMENT_TARGET="$DEPLOYMENT_TARGET" \
    -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local" -DSDL_SHARED=ON -DSDL_STATIC=OFF \
    -DSDL_TEST=OFF -DSDL_HIDAPI_LIBUSB=OFF -DSDL_X11=OFF -DSDL_WAYLAND=OFF \
  && cmake --build "$src/build" -j "$JOBS" && cmake --install "$src/build" ) >"$LOGS/SDL2.log" 2>&1 \
  || { echo "Build of SDL2 failed; see $LOGS/SDL2.log" >&2; tail -30 "$LOGS/SDL2.log" >&2; exit 1; }

# --- assemble: regular files named by soname, relocatable install names, ad-hoc signature ---
rm -rf "$DEST"; mkdir -p "$DEST/lib" "$DEST/licenses"
copy_lib() {  # copy_lib <soname>: copies the resolved file under its soname
  local real; real="$(cd "$PREFIX/lib" && readlink -f "$1")"
  cp "$real" "$DEST/lib/$1"
  chmod 755 "$DEST/lib/$1"
}
# The four required libraries plus what they link against.
for so in "${LIBS[@]}"; do copy_lib "$so"; done

for lib in "$DEST"/lib/*.dylib; do
  base="$(basename "$lib")"
  strip -S "$lib"
  install_name_tool -id "@rpath/$base" "$lib"
  otool -L "$lib" | awk 'NR>2 {sub(/^[[:space:]]+/, ""); sub(/ \(compatibility version .*/, ""); print}' | while IFS= read -r dep; do
    case "$dep" in
      "$PREFIX"/lib/*|@rpath/*)
        leaf="$(basename "$dep")"
        [ -f "$DEST/lib/$leaf" ] && install_name_tool -change "$dep" "@loader_path/$leaf" "$lib"
        ;;
    esac
  done
  codesign --force --sign - "$lib" >/dev/null 2>&1
done

# --- verify: x86_64 only, no absolute build paths, required set present ---
fail=0
for lib in "$DEST"/lib/*.dylib; do
  [ "$(lipo -archs "$lib")" = "$ARCH" ] || { echo "Not $ARCH-only: $lib" >&2; fail=1; }
  if otool -L "$lib" | tail -n +2 | grep -E "$PREFIX|/opt/homebrew|/usr/local" >/dev/null; then
    echo "Absolute build path left in $lib:" >&2; otool -L "$lib" >&2; fail=1
  fi
done
for so in "${REQUIRED_LIBS[@]}"; do [ -f "$DEST/lib/$so" ] || { echo "Missing $so" >&2; fail=1; }; done
[ "$fail" = 0 ] || exit 1

# --- licences and manifest ---
json_components=""
for c in "${COMPONENTS[@]}"; do
  name="$(field "$c" 1)"
  src="$WORK/build/$(tar -tf "$SRC_CACHE/$(basename "$(field "$c" 3)")" | awk -F/ 'NR==1 {print $1}')"
  mkdir -p "$DEST/licenses/$name"
  for f in $(field "$c" 6); do
    [ -s "$src/$f" ] || { echo "Missing licence: $src/$f" >&2; exit 1; }
    cp -L "$src/$f" "$DEST/licenses/$name/$(basename "$f")"
  done
  json_components="$json_components${json_components:+,}
    {\"name\": \"$name\", \"version\": \"$(field "$c" 2)\", \"license\": \"$(field "$c" 5)\", \"url\": \"$(field "$c" 3)\", \"sha256\": \"$(field "$c" 4)\"}"
done
libs_json="$(cd "$DEST/lib" && ls *.dylib | sed 's/.*/"&"/' | paste -sd, -)"
cat >"$DEST/RUNTIME.json" <<EOF
{
  "name": "licour-runtime",
  "version": "$RUNTIME_VERSION",
  "architecture": "$ARCH",
  "minimumMacOS": "$DEPLOYMENT_TARGET",
  "builtBy": "scripts/build-runtime.sh",
  "libraries": [$libs_json],
  "components": [$json_components
  ]
}
EOF

# Corresponding source: the exact tarballs plus the build script (no patches are applied).
SRC_TAR="$OUT/$NAME-sources.tar"
rm -f "$SRC_TAR"
COPYFILE_DISABLE=1 tar --uid 0 --gid 0 --uname root --gname wheel -cf "$SRC_TAR" -C "$SRC_CACHE" $(for c in "${COMPONENTS[@]}"; do basename "$(field "$c" 3)"; done) \
  -C "$(cd "$(dirname "$0")" && pwd)" build-runtime.sh

echo "Built $DEST in $(( $(date +%s) - START ))s"
ls -l "$DEST/lib"
echo "Sources: $SRC_TAR"
echo "Install into Licour with: licour engine import-runtime \"$DEST\""
