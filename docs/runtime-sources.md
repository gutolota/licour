# Runtime sources: what Licour gets from where

**Current (2026-12-21):** new x86_64 bottles prefer [Licour Wine 26.3.0-1](https://github.com/gutolota/licour/releases/tag/wine-cx26.3.0-1) from the CodeWeavers public Wine sources. The release includes original sources, patches, build kit, runtime sources, Mono and Gecko sources. Catalog install verifies both the engine and [DXMT v0.80 builtin](https://github.com/3Shain/dxmt/releases/tag/v0.80) (`8f260e36b5739e68f3bad613381441385c4dc7b85b78ba8de653d5a6a264529d`) and stages DXMT privately outside `lib/wine`. Manual layer selection takes priority. The Windows profile is `drive_c/users/crossover`. MetalSharp-Wine remains the opt-in arm64 engine. Existing bottles are not migrated.

The 0.3.0 DMG includes the runtime and the optional [D3DMetal evaluation package](d3dmetal.md). Earlier packaging descriptions below are historical.

## Historical audit (2026-12-20)

 Project goal: stop using assets from the Sikarugir repositories and build our
own runtime ("vamos remover e fazer o nosso").

Why: the only release of [Sikarugir-App/Template](https://github.com/Sikarugir-App/Template/releases/tag/v1.0)
says, verbatim:

> I've warned other projects before but post it here, don't use assets from this repo!
> I keep seeing other projects directly linking to release assets from here, don't do that build your own dylibs.

Licour 0.2.1/0.2.2 did exactly that (commits `670f05a`, `c4ef6c0`, `d5ef63e`): it copied the
Template's `Contents/Frameworks` and `renderer/dxmt` from a local Sikarugir install, or downloaded the
pinned `Template-1.0.30.tar.xz`, and `licour engine download-d3dmetal` took Apple's D3DMetal from the same
archive. All of that is removed (see [Implementation](#implementation)).

## 1. Inventory

### 1.1 From Sikarugir-App/Template (removed)

Origin: `https://github.com/Sikarugir-App/Template/releases/download/v1.0/Template-1.0.30.tar.xz`,
SHA-256 `addfb59e7eebf19a8a5cd119f968c73c6ab81ef0b3f6b47d4ebc74383e920eca` (pinned in the removed
`D3DMetalDownloadSource.sikarugirTemplate`), or a local `~/Library/Application Support/Sikarugir/Template/Template-*.app`.
The repository has no licence file (`license: null` in the GitHub API); the README is just `# Template`.

| Item in the Template | What it is for in Licour | Upstream licence | Official source | Licour now |
|---|---|---|---|---|
| `Frameworks/libinotify.0.dylib` | **Hard** dependency of the engine: `wineserver` and `winebus.so` link `@rpath/libinotify.0.dylib` (no LC_RPATH) | MIT (libinotify-kqueue) | [libinotify-kqueue releases](https://github.com/libinotify-kqueue/libinotify-kqueue/releases) `20240724` | **built** by `scripts/build-runtime.sh` |
| `Frameworks/libgnutls.30.dylib` + `libnettle.8`, `libhogweed.6`, `libgmp.10`, `libtasn1.6`, `libidn2`, `libunistring`, `libp11-kit`, `libintl`, `libzstd`, `libbrotli*`, `libz` | `dlopen`ed by `bcrypt.so`, `crypt32.so`, `secur32.so` (TLS, certificates, crypto; Steam needs it) | GnuTLS LGPL-2.1-or-later; Nettle/GMP LGPL-3.0-or-later OR GPL-2.0-or-later; libtasn1 LGPL-2.1-or-later; libidn2/libunistring LGPL-3.0+/GPL-2.0+; p11-kit BSD-3-Clause; zstd BSD-3/GPL-2.0; brotli MIT; zlib Zlib | gnupg.org, ftp.gnu.org, gmplib.org | **built** (GnuTLS 3.8.14 with Nettle 3.10.2, GMP 6.3.0, libtasn1 4.21.0; included libunistring; without p11-kit, idn2, zlib/zstd/brotli, NLS) |
| `Frameworks/libfreetype.6.dylib` + `libpng16`, `libbz2`, `libbrotlidec` | `dlopen`ed by `win32u.so` and `dwrite.so` (all font rendering) | FreeType: FTL OR GPL-2.0-or-later; libpng: libpng-2.0; bzip2: bzip2-1.0.6 | download.savannah.gnu.org | **built** (FreeType 2.14.3, internal zlib, no png/bz2/brotli/harfbuzz) |
| `Frameworks/libSDL2-2.0.0.dylib` (+ `libSDL3`) | `dlopen`ed by `winebus.so` (game controllers) | Zlib | [libsdl-org/SDL releases](https://github.com/libsdl-org/SDL/releases) | **built** (SDL2 2.32.10) |
| `Frameworks/libMoltenVK.dylib`, `libMVK.dylib`, `libvulkan.1.dylib`, `libvulkan_kosmickrisp.dylib` | `win32u.so` `dlopen`s `libvulkan.1.dylib` (Vulkan: DXVK, Vulkan games). Not used by DXMT or D3DMetal | MoltenVK Apache-2.0; Vulkan-Loader Apache-2.0; KosmicKrisp (Mesa) MIT | [KhronosGroup/MoltenVK releases](https://github.com/KhronosGroup/MoltenVK/releases) (official universal binaries), [KhronosGroup/Vulkan-Loader](https://github.com/KhronosGroup/Vulkan-Loader) | **pending** (phase 2, see 2a) |
| `Frameworks/GStreamer.framework` (contains FFmpeg `libavcodec.61`, `libavformat.61`, `libavutil.59`, GLib, …) | `winegstreamer.so` and `winedmo.so` **link** these (media playback, video cut-scenes). Without them only those two modules fail to load | GStreamer LGPL-2.1-or-later; FFmpeg LGPL-2.1-or-later (GPL if built with GPL parts); GLib LGPL-2.1-or-later | [gstreamer.freedesktop.org](https://gstreamer.freedesktop.org/download/) official macOS framework (universal); ffmpeg.org | **pending** (phase 2) |
| `Frameworks/libicu*`, `libxml2`, `libxslt`, `libexslt`, `libpcap`, `libffi`, `libiconv`, `libcharset`, `libgmpxx`, `libgnutlsxx`, `libgnutls-openssl`, `SikarugirSdk.framework`, `p11-kit-proxy` | Not loaded by the Wine 11 engine's Unix modules (checked with `otool -L` and `strings` on every `lib/wine/x86_64-unix/*.so`) | various (ICU: Unicode-3.0; libxml2/libxslt: MIT; libpcap: BSD-3; SikarugirSdk: unknown) | — | **not needed** |
| `SharedSupport/renderer/dxmt` (Sikarugir build of DXMT `v0.80-244`) | Injected with `WINEDLLPATH_DXMT` for Sikarugir engines; matches the engine's `winemetal.dll` | LGPL-2.1-or-later (source: [Sikarugir-App/dxmt](https://github.com/Sikarugir-App/dxmt), fork of 3Shain/dxmt) | [3Shain/dxmt releases](https://github.com/3Shain/dxmt/releases) | legacy copy **read only**; new installs use the catalog DXMT (see 2c) |
| `SharedSupport/renderer/d3dmetal` (D3DMetal 4.0b3) | DirectX 12 (`licour engine download-d3dmetal`, one-click Steam) | Apple licence: closed source, non-commercial redistribution only | Apple [Game Porting Toolkit](https://developer.apple.com/games/game-porting-toolkit/) (Apple Developer account) | **only** imported from the user's own GPTK (see 2b) |

### 1.2 From Sikarugir-App/Engines (still used, decision pending)

| Asset | Origin | SHA-256 (GitHub digest) | What for | Licence |
|---|---|---|---|---|
| `WS12WineSikarugir11.0_2.tar.xz` (current "latest" match of catalog `wine-sikarugir-11`; not pinned) | `https://github.com/Sikarugir-App/Engines/releases/download/v1.0/WS12WineSikarugir11.0_2.tar.xz` | `647492514ed09f5e925f4a1c735ea2349586a3302ccf22ccda6ee86ff9f7d486` | previous default x86_64 engine (Wine 11 + Sikarugir patches; Steam `pcblist` fix) | Wine: LGPL-2.1-or-later, source in [Sikarugir-App/wine](https://github.com/Sikarugir-App/wine); packaging: no licence stated |
| `WS12WineSikarugir11.0_1.tar.xz` (the lab engine in `~/Applications/lab/rosetta/engine`) | same release | `67e29fb3d74f363af39c69ba11f9b13a79812c5db07cf4748672658e4a200a0e` | lab / integration test | same |
| `WS12WineCX24.0.7_7.tar.xz` (catalog `winecx-sikarugir-latest`) | same release | `203f9e9fd6c2cc77e6525d798a434ced326145db34a356355e05659d3445fd1c` | alternative engine (CodeWeavers' WineCX source) | Wine/WineCX: LGPL-2.1-or-later; packaging: no licence stated |

Terms check (GitHub API, 2026-12-20): `Sikarugir-App/Engines` has **no licence** (`license: null`), the
README is the single line `# Engines`, the files are `EngineList.txt`, `index.html` and a Pages workflow,
and the only release (`v1.0`) says "Sikarugir Engines packaged for `wineskinlauncher` compatibility mode"
plus a list of unsupported engines. **No sentence restricts use by other projects**, unlike the Template
release. The main [Sikarugir README](https://github.com/Sikarugir-App/Sikarugir) only lists which of
*its own* components are LGPL and credits Gcenx "for maintaining the Wine Engines".

Assessment: the Wine code inside is LGPL-2.1-or-later with public source, so running and even
redistributing it is allowed by the LGPL. But (1) the packaging has no stated licence, (2) it is the same
maintainer who asked other projects not to hot-link the Template, (3) the engine is gated on the wrapper
marker `SikarugirAppWine11=1` and was built to run with the Template's dylibs, i.e. it is made for
Sikarugir wrappers. Using it is legal; whether it is welcome is unknown. **Not changed today.**

## 2. Replacement design

### 2a. Runtime libraries: `scripts/build-runtime.sh`

Chosen: **build from official source tarballs**, not Homebrew bottles.

- Homebrew bottles for x86_64 (`ghcr.io/homebrew/core`) would be legal (same licences) but bring the
  full dependency closure (GnuTLS → p11-kit, libidn2, libunistring, unbound, gettext, …), absolute
  `@@HOMEBREW_PREFIX@@` install names that must be rewritten, a minimum macOS tied to the bottle tag,
  and for the LGPL parts we would still have to provide the corresponding source ourselves.
- Building from source gives a small closure (8 dylibs), relocatable install names, a deployment
  target we choose, and the "corresponding source" is simply the pinned tarballs plus the script.

Pinned sources (SHA-256 checked by the script; upstream GPG signatures were verified once on
2026-12-20, signers: Sam Lantinga (SDL), Werner Lemberg (FreeType), Niels Möller (GMP, Nettle),
Alexander Sosedkin (GnuTLS), Simon Josefsson (libtasn1); libinotify has no signature, GitHub release asset):

| Component | Version | Licence | Tarball |
|---|---|---|---|
| libinotify-kqueue | 20240724 | MIT | github.com/libinotify-kqueue/libinotify-kqueue/releases/download/20240724/libinotify-20240724.tar.gz |
| FreeType | 2.14.3 | FTL OR GPL-2.0-or-later | download.savannah.gnu.org/releases/freetype/freetype-2.14.3.tar.xz |
| GMP | 6.3.0 | LGPL-3.0-or-later OR GPL-2.0-or-later | gmplib.org/download/gmp/gmp-6.3.0.tar.xz |
| Nettle | 3.10.2 | LGPL-3.0-or-later OR GPL-2.0-or-later | ftp.gnu.org/gnu/nettle/nettle-3.10.2.tar.gz |
| libtasn1 | 4.21.0 | LGPL-2.1-or-later | ftp.gnu.org/gnu/libtasn1/libtasn1-4.21.0.tar.gz |
| GnuTLS | 3.8.14 | LGPL-2.1-or-later | www.gnupg.org/ftp/gcrypt/gnutls/v3.8/gnutls-3.8.14.tar.xz |
| SDL2 | 2.32.10 | Zlib | github.com/libsdl-org/SDL/releases/download/release-2.32.10/SDL2-2.32.10.tar.gz |

How it builds: x86_64 only (`clang -arch x86_64`, `MACOSX_DEPLOYMENT_TARGET=14.0`, same as Licour.app),
declared as a native x86_64 build so configure runs its test programs under Rosetta 2;
`PKG_CONFIG_LIBDIR` limited to the private prefix so Homebrew's arm64 libraries are never picked up;
`-Werror=unguarded-availability-new` so nothing newer than macOS 14 slips in (the macOS 27 SDK exposes
`fdclosedir` and `strchrnul`, which configure would otherwise detect). Output dylibs get
`@rpath/<name>` ids, `@loader_path` dependencies, an ad-hoc signature, and are checked to be x86_64-only
with no absolute build paths. Output: `build/runtime/licour-runtime-x86_64-1/{lib,licenses,RUNTIME.json}`
plus `licour-runtime-x86_64-1-sources.tar`.

Does the engine really need them? `otool -L` / `strings` on the WS12WineSikarugir11 engine:
`wineserver` and `winebus.so` **link** `@rpath/libinotify.0.dylib` (nothing starts without it);
`bcrypt.so`, `crypt32.so`, `secur32.so` `dlopen` `libgnutls.30.dylib`; `win32u.so`, `dwrite.so`
`dlopen` `libfreetype.6.dylib`; `winebus.so` `dlopen`s `libSDL2-2.0.0.dylib`; `win32u.so` `dlopen`s
`libvulkan.1.dylib`; `winegstreamer.so` links GStreamer/GLib, `winedmo.so` links FFmpeg;
`localspl.so`/`winspool.so` `dlopen` `libcups.2.dylib` (in macOS); `odbc32.so` `dlopen`s `libodbc`
(optional). So libinotify is mandatory, GnuTLS and FreeType are needed in practice (Steam/TLS, text),
SDL2 for controllers; Vulkan, GStreamer and FFmpeg only for specific games.

#### Runtime distribution and rebuild

Distribute `licour-runtime-x86_64-1.tar.gz` separately from the app, together with
`licour-runtime-x86_64-1-sources.tar`, [third-party notices](../THIRD_PARTY_NOTICES.md) and
`SHA256SUMS` in the same release. Keep the libraries replaceable and include `licenses/`.
Upstream links alone do not replace the corresponding source. The package contains no Wine engine,
Steam, games, DXMT or D3DMetal.

Check each downloaded archive against the trusted release's `SHA256SUMS` before extraction.
`RUNTIME.json` records hashes of upstream **sources**, not the binary package. For installation,
extract the binary `.tar.gz` and select the folder directly containing `lib/`, `licenses/` and
`RUNTIME.json` in **Engines → Import Wine Runtime…** or run
`licour engine import-runtime ./licour-runtime-x86_64-1`. Archives and symlinks are rejected.

To rebuild on Apple Silicon with Command Line Tools, CMake and Rosetta 2, start in a fresh
directory containing the verified source archive. The builder reads its input cache from `WORK/sources`:

```bash
mkdir -p work/sources
tar -xf licour-runtime-x86_64-1-sources.tar -C work/sources
bash work/sources/build-runtime.sh --work "$PWD/work" --out "$PWD/out"
```

From a matching repository checkout, run `bash scripts/package-runtime.sh /absolute/path/to/out/licour-runtime-x86_64-1 dist-runtime`
with a new destination. It checks the build and extracted package and writes checksums for the pair.
Regenerate and verify `SHA256SUMS` after adding the app DMG and notices.

Phase 2 (not built yet): MoltenVK from the official Khronos release (universal, Apache-2.0) and
Vulkan-Loader from source (Apache-2.0) for DXVK/Vulkan; the official GStreamer macOS framework
(LGPL) for `winegstreamer`/`winedmo` (it also provides FFmpeg).

### 2b. D3DMetal: manual import (historical)

**0.3.0:** the non-commercial DMG also offers an optional [bundled evaluation layer](d3dmetal.md). The original manual path follows.

The user signs in at developer.apple.com, accepts Apple's licence, downloads the Game Porting Toolkit
DMG, and runs `licour engine import-d3dmetal <dmg-or-dir>` (or **Engines → Import D3DMetal / GPTK…**;
**Get GPTK from Apple…** opens the download page). Licour attaches the DMG read-only (`-nobrowse`),
also looks inside a nested image (GPTK 2/3 ship the redistributables in a second DMG), copies
`D3DMetal.framework`, `libd3dshared.dylib`, the `wine/x86_64-{windows,unix}` DXGI/D3D12 modules and
`License.rtf`, and checks the payload exactly like `hasD3DMetalPayload`. A DMG with an embedded licence
agreement is never answered by Licour: the attach fails and the user is told to open it in Finder and
import the mounted volume. Licour never downloads D3DMetal, from Apple or from anyone else.

### 2c. DXMT

Source: the official [3Shain/dxmt](https://github.com/3Shain/dxmt/releases) releases (catalog entry
`dxmt-latest`, LGPL-2.1-or-later). Latest: `v0.81` (`dxmt-v0.81.tar.gz`, SHA-256
`476e59eccd974c3dc74510ea8a9d8d923684414ff1a67c3c76d919cc05eccbe3`); `v0.80` is
`dxmt-v0.80-builtin.tar.gz` (`8f260e36b5739e68f3bad613381441385c4dc7b85b78ba8de653d5a6a264529d`).

Compatibility with WS12WineSikarugir11: the engine ships its own `winemetal.dll` (28 KB) but no
`winemetal.so`, and an empty `dxmt_extescape` marker; DXMT brings its own `winemetal.dll` +
`winemetal.so`. Statically, the `winemetal.so` of the Template build (`v0.80-244`) and of upstream
`v0.81` import the same symbols (`winemac.so`, `ntdll.so`, system frameworks) — no ABI difference is
visible. At runtime, upstream `0.81` rendered Steam's CEF black with this engine in an earlier lab test,
while the Template's `v0.80-244` worked. Therefore:

- existing installs keep using their legacy Template DXMT (read only, `resolveDXMTDirectory`);
- **fresh installs have no matching DXMT today.** Candidates, in order: official `v0.80` (base of the
  Template build), official `v0.81`, or our own build of [Sikarugir-App/dxmt](https://github.com/Sikarugir-App/dxmt)
  at the matching commit (LGPL source; "build your own" is what was asked). Each needs a Steam CEF +
  game render check before it becomes the default. **Pending.**

### 2d. Engines (original evaluation, superseded above)

`Sikarugir-App/Engines` has no use restriction (1.2), so the default engine is **not** changed. If
the project aims to remove Sikarugir assets, the options for the Rosetta path are:

| Option | Licence | Cost | Risk |
|---|---|---|---|
| Keep WS12WineSikarugir11, pin its SHA-256 in the catalog and ask Gcenx for an OK | LGPL-2.1+ (Wine) | minutes | social: maintainer could object; engine needs `SikarugirAppWine11=1` |
| [MetalSharp-Wine 16.0 x86_64](https://github.com/metalsharp/MetalSharp-Wine/releases/tag/v16.0): `MetalSharp-Wine-16.0-x86_64.zip`, SHA-256 `9f7ab576b7c0deaaedf8cb7e9ebcd0301836b38683ec9fd7eed6255f30778e63` (verified against the GitHub digest) | AGPL-3.0 (+ LGPL Wine, bundled libraries with their own licences) | 1.6 GB download; new env branch (its own launcher/lanes); full re-validation of Steam, overlay, R.E.P.O. | large; self-contained (no runtime needed); also redistributes Apple's D3DMetal (their responsibility, but Licour would be pointing users at it) |
| [Gcenx/macOS_Wine_builds](https://github.com/Gcenx/macOS_Wine_builds) `wine-devel/staging-11.23-macos-x64` ("The Official Winehq macOS Packages") | LGPL-2.1+ | small download | no CX/Sikarugir patches (msync, `WINEDLLPATH_DXMT`, Steam `pcblist`, CEF hacks) → Steam likely regresses |
| Own Wine build (WineHQ 11 or Sikarugir-App/wine source) | LGPL-2.1+ | days: mingw/LLVM cross toolchain, x86_64 build under Rosetta, CI, patches to carry | maintenance burden, but fully ours |

Recommendation: keep the Sikarugir engine for now, pin it by SHA-256, and write to Gcenx; in parallel
prototype our own Wine build from `Sikarugir-App/wine` (public LGPL source). The MetalSharp-Wine x86_64
build remains a research alternative only.

Separately, the **arm64** MetalSharp-Wine 16.0 engine is offered again in the catalog
(`metalsharp-wine-16-arm64`): it is re-opened as an **experimental enabler of the native macOS Steam
client** (MetalSharp-Wine's Steam bridge) — not for performance. It points at the upstream
`MetalSharp-Wine-16.0-arm64.zip` (the `.app` bundle), AGPL-3.0, downloaded at runtime and never bundled;
the previous tarball URL was replaced by the zip in a follow-up errata (the sha256 was re-verified
against the release `SHA256SUMS`).

## Implementation

- `scripts/build-runtime.sh` — reproducible build of the runtime (above).
- `licour engine import-runtime <runtime-dir>` / `licour engine runtime` — install and inspect the
  runtime in `Engines/Layers/frameworks`. The importer checks the manifest, eight x86_64 Mach-O
  dylib headers and licence files for seven components before replacing an existing installation.
- Launch environment: engine dirs → **own runtime** → legacy `Engines/Layers/sikarugir-template` copy
  (read only, for users of 0.2.1/0.2.2). Licour no longer reads `~/Library/Application Support/Sikarugir/Template`.
- Removed: `ensureSikarugirRuntime`, `importSikarugirRuntime`, `installD3DMetal`, the pinned Template
  download, `licour engine download-d3dmetal`, the app's D3DMetal download dialog.
- `licour doctor`: `wine-runtime` check for x86_64 engines (pass: own runtime; warning: only the legacy
  copy; fail: nothing, `wineserver` cannot start).
- A regression test fails if any source, recipe or script mentions `Sikarugir-App/Template` again.