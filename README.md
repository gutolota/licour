<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/licour-icon-dark.png">
    <img src="docs/licour-icon-light.png" width="140" alt="Licour icon">
  </picture>
</p>

<h1 align="center">Licour</h1>

<p align="center">
  <b>L.I.C.O.U.R.</b> — <i>Layer for Integrated Compatibility Over Unified Runtimes</i><br>
  An open-source manager for running Windows games and apps on Apple Silicon Macs.
</p>

<p align="center">
  <b>English</b> ·
  <a href="docs/i18n/README.pt-BR.md">Português (Brasil)</a> ·
  <a href="docs/i18n/README.es.md">Español</a> ·
  <a href="docs/i18n/README.zh-CN.md">简体中文</a>
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-blue">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-orange?logo=swift">
  <img alt="License MIT" src="https://img.shields.io/badge/license-MIT-green">
  <img alt="Status" src="https://img.shields.io/badge/status-alpha-yellow">
</p>

---

## What is Licour?

Licour is a native SwiftUI app plus a command-line tool (`licour`) that manages **Wine engines**, **bottles** (Wine prefixes), **graphics translation layers** and **per-game recipes**. The goal is CrossOver-like stability using only open-source components:

- **Licour Wine** (x86_64), **MetalSharp-Wine** (arm64 + FEX), and alternative Wine builds
- **DXMT** (Direct3D 10/11 → Metal) and **DXVK**
- Optional [D3DMetal for DirectX 12 game evaluation](docs/d3dmetal.md) on Apple hardware

The app does not bundle Wine, Steam or games. The x86-64 runtime libraries are included with their licenses and matching sources in the release DMG (see [Third-party software](#third-party-software-and-trademarks)).

> [!WARNING]
> Licour is **alpha** software. Expect rough edges, breaking changes in on-disk formats and games that don't run yet.

## Screenshots

| Library | Bottles |
|---|---|
| ![Library](docs/screenshots/library-light.png) | ![Bottles](docs/screenshots/bottles.png) |
| **Engines & layers** | **Diagnostics** |
| ![Engines](docs/screenshots/engines.png) | ![Diagnostics](docs/screenshots/diagnostics.png) |

## Features

- **Hybrid library + bottles UI.** Installed games appear in a library, and bottles are managed from the sidebar. Bottles can live on custom paths such as an external SSD.
- **Engine manager.**
  - Download engines from a curated catalog (`Recipes/engines-catalog.json`) that resolves the latest GitHub releases.
  - Import `.tar.xz`/`.tar.gz` archives or folders.
  - Detect engines already installed by CrossOver or Sikarugir wrappers.
- **Graphics layers.** Install DXMT into any engine, use DXVK, or import a local D3DMetal per engine.
- **Declarative recipes, in two levels:**
  1. **Bottle recipes** (`Recipes/bottles/`) create a ready-to-use environment. For example, `steam.json` installs Steam with MSync and CEF stability tweaks.
  2. **Game recipes** (`Recipes/games/<appid>-*.json`) are applied automatically when a Steam game is detected through `libraryfolders.vdf` and `appmanifest_*.acf`. For example, `3241660-repo.json` configures R.E.P.O. (Steam Overlay enabled; Licour runs `steamwebhelper.exe` with `--in-process-gpu` so the overlay renders).
- **Steam integration.**
  - One-click Steam installation.
  - Game scanner that reads Steam's library files.
  - Launch games directly or through Steam.
  - Handle `steam://` URLs (`rungameid`, `joinlobby`, `connect`) natively from macOS.
  - Opt in per game via **Library → Options → Add App Shortcut to Applications**. Shortcuts live in `~/Applications/Licour Games/` and open the game in its original bottle. Remove them from the same menu or in Finder; removing a shortcut does not uninstall the game. Steam uninstall does not remove the shortcut.
- **Process supervisor.** Builds a correct runtime environment (`DYLD_FALLBACK_LIBRARY_PATH`, `WINEDLLPATH`, sync mode, engine-specific flags), captures per-process logs and stops only the processes it started.
- **System doctor.** Checks the CPU architecture, macOS version, Rosetta 2, the toolchain and installed engines.

## Requirements

| | |
|---|---|
| OS | macOS 14 Sonoma or later (macOS 15.4+ recommended for Steam with Wine 11) |
| Hardware | Apple Silicon Mac (`arm64`) |
| Rosetta 2 | Required (`softwareupdate --install-rosetta --agree-to-license`) |
| Build | Swift 6+ (Command Line Tools); Xcode is optional, for the Xcode project |

## Getting started

### 1. Download or build

**Download:** grab `Licour-<version>.dmg` from [Releases](https://github.com/gutolota/licour/releases) and drag Licour to Applications. The app is ad-hoc signed but **not notarized**, so macOS blocks the first launch: open **System Settings → Privacy & Security** and click **Open Anyway**, or run:

```bash
xattr -dr com.apple.quarantine /Applications/Licour.app
```

**Build from source:**
```bash
git clone https://github.com/gutolota/licour.git
cd licour

# CLI
swift build -c release --package-path Packages/LicourCore
alias licour="$PWD/Packages/LicourCore/.build/release/licour"

# macOS app (no Xcode required) → build/Licour.app
./scripts/build-app.sh
open build/Licour.app

# Release DMG → build/Licour-<version>.dmg
bash scripts/build-runtime.sh  # Required for a DMG; needs CMake and Rosetta 2.
./scripts/make-dmg.sh
```

If you have Xcode, you can open `LicourApp/Licour.xcodeproj` instead. It links the local package `Packages/LicourCore`.

### 2. Check your system

```bash
licour doctor
```

### 3. Install an engine and DXMT

```bash
licour engine catalog --path Recipes          # list available engines and layers
licour engine download licour-wine-x86_64-cx26 --path Recipes
licour engine list                            # note the engine id
```

New x86_64 bottles prefer **[Licour Wine 26.3.0-2](https://github.com/gutolota/licour/releases/tag/wine-cx26.3.0-2)** when installed. Steam one-click downloads it if no x86_64 engine is installed, or if the only Licour Wine is 26.3.0-1. Licour refuses to start Steam on 26.3.0-1, whose sign-in screen never finishes loading; install 26.3.0-2 and select it for that bottle. Includes Wine Mono and Wine Gecko; the catalog also installs a separate, checksum-pinned DXMT v0.80 per engine. Manual imports need a separate DXMT installation. This build has no Vulkan, OpenCL or GStreamer. Keep existing bottles on their original engine. Sikarugir remains available as a fallback.

To use an archive you already have:

```bash
licour engine import ~/Downloads/WS12WineSikarugir11.0_1.tar.xz --name "Wine 11 (Sikarugir)"
licour engine install-dxmt ~/Downloads/dxmt-v0.81.tar.gz --engine <engine-id>
```

### 4. Install Steam and play

x86-64 Wine engines need host libraries. If your release offers `licour-runtime-x86_64-1.tar.gz`, compare `shasum -a 256 licour-runtime-x86_64-1.tar.gz` with its entry in the trusted release's `SHA256SUMS`. Only if they match, extract it in an empty folder. In **Engines → Import Wine Runtime…**, select **`licour-runtime-x86_64-1`**, the folder containing `RUNTIME.json`, `lib/` and `licenses/`. Neither the archive, its parent folder nor `-sources.tar` is an import target. CLI equivalent:

```bash
tar -xzf licour-runtime-x86_64-1.tar.gz
licour engine import-runtime ./licour-runtime-x86_64-1
licour engine runtime
```

Alternatively, build from pinned upstream sources in the repository:

```bash
scripts/build-runtime.sh                       # needs Command Line Tools, cmake and Rosetta 2
licour engine import-runtime build/runtime/licour-runtime-x86_64-1
```

For **DirectX 12 game evaluation** on macOS 27+, the non-commercial DMG offers Apple's D3DMetal during Steam setup (Licour Wine x86_64) or via **Engines → Enable D3DMetal**. Read Apple's licence and choose whether to enable it. No separate download is needed. Use DXMT to skip. Manual import remains available for [other toolkit versions](https://developer.apple.com/games/game-porting-toolkit/). [Conditions and build instructions](docs/d3dmetal.md).

When a Steam bottle is created with D3DMetal, Licour runs a 1 KB test program that creates a DirectX 12 device in that bottle. The bottle keeps **D3DMetal** only if the test passes; otherwise it switches to **DXMT**. This proves that DirectX 12 starts with this engine on this Mac, not that every game works. Existing bottles and per-game overrides such as R.E.P.O.’s DXMT recipe do not change.

```bash
licour steam install --engine <engine-id> --path Recipes   # creates the "Steam" bottle
licour steam games                                         # detected games and applied recipes
licour steam launch 3241660                                # e.g. R.E.P.O.
```

**arm64 + FEX:** choose `metalsharp-wine-16-arm64` for a new bottle. MetalSharp-Wine is downloaded unmodified from upstream and uses its own DXMT. This path is opt-in; do not switch existing x86_64 bottles across architectures.

## CLI reference

```text
licour doctor [--json]
licour recipes list|show <id> [--path <dir>]

licour engine list | catalog | detect
licour engine import <archive-or-dir> --name <name> [--version <ver>] [--kind wineCX|wineUpstream|custom]
licour engine install-dxmt <archive-or-dir> --engine <id> [--version <ver>]
licour engine import-d3dmetal <gptk-dmg-or-dir>
licour engine import-runtime <runtime-dir>      # extracted folder containing RUNTIME.json
licour engine runtime
licour engine download <catalog-id> [--engine <target-engine-id>] [--path <recipes-dir>]

licour bottle list | show <id> | create <name> [--recipe <id>] [--engine <id>] [--dir <path>]
licour bottle set-engine <bottle> <engine-id>
licour bottle delete <bottle>  # removes the index entry only; files are kept

licour steam install [--name <bottle>] [--engine <id>] [--dir <path>] [--installer <local-exe>]
licour steam games [--bottle <bottle>]
licour steam launch <appid> [--bottle <bottle>] [--via-steam] [--direct-exe]
licour steam open-url <steam://...> [--bottle <bottle>]
licour steam parse-url <steam://...>
licour steam add-library <bottle> <external-steam-dir>

licour launch <bottle> <executable> [--game-appid <appid>] [--no-rosetta] [-- <args...>]
```

## Where things live

| Path | Contents |
|---|---|
| `~/Library/Application Support/Licour/Engines/` | Installed engines (and DXMT inside them) |
| `~/Library/Application Support/Licour/Bottles/` | Default bottle location; each bottle has a `licour-bottle.json` |
| `~/Library/Application Support/Licour/Logs/` | Per-launch logs (`<bottle>-<exe>-<timestamp>.log`) |

## Writing a game recipe

Game recipes are JSON files in `Recipes/games/`, named `<appid>-<slug>.json`. They can set environment variables, DLL overrides, the graphics backend, launch arguments and Steam Overlay behaviour. For a complete example, see [`Recipes/games/3241660-repo.json`](Recipes/games/3241660-repo.json). Pull requests with new, tested recipes are very welcome. Please include your Mac model, macOS version, engine and layer versions.

## Project layout

```text
licour/
├── Packages/LicourCore/
│   ├── Sources/LicourCore/   # Models, engines, bottles, recipes, runtime supervisor, Steam, diagnostics
│   ├── Sources/LicourCLI/    # `licour` executable
│   └── Tests/LicourCoreTests/
├── LicourApp/                # SwiftUI app (App/, Features/, Resources/, Licour.xcodeproj)
├── Recipes/                  # engines-catalog.json, bottles/, games/
├── scripts/                  # build-app.sh, icon generators, Blender scene builder
├── assets/blender/           # Editable 3D source of the logo
└── docs/                     # Icons, screenshots, translations
```

## Development

```bash
swift test --package-path Packages/LicourCore
```

If you only have Command Line Tools and `swift test` cannot find the Testing framework, add:
`-Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing`.

### Localization

The app interface is in English.

### Screenshots

```bash
LICOUR_DISPLAY_USER=maverick build/Licour.app/Contents/MacOS/Licour \
  --export-snapshots /tmp/licour-shots -AppleLanguages '(en)'
```

`LICOUR_DISPLAY_USER` replaces your real user name in every path the UI shows. It affects display only.

## Troubleshooting

- **`run_wineboot failed to start wineboot 1` with Sikarugir Wine 11.** This engine needs `SikarugirAppWine11=1` in the environment. Licour sets it automatically when the engine's `version` file mentions Sikarugir.
- **`Library not loaded: @rpath/libinotify.0.dylib`.** Some engine binaries have no `LC_RPATH`. Licour adds the engine's libraries and its own runtime (`Engines/Layers/frameworks`, from `scripts/build-runtime.sh`) to `DYLD_FALLBACK_LIBRARY_PATH`. If you run Wine by hand, do the same.
- **Steam window is black or never appears.** Licour Wine runs the Steam GPU work in-process via a source patch and uses `drive_c/users/crossover`. On older engines, Steam's CEF renders through Direct3D 11 in a GPU process that draws into another process's window. Licour injects DXMT per launch (`WINEDLLPATH_DXMT`) and sets `DXMT_ALLOW_CROSS_PROCESS_SWAPCHAIN=1`. For Sikarugir engines it prefers the Template DXMT copied by Licour 0.2.x when present (it matches the engine's `winemetal.dll`); otherwise the DXMT installed from the official release. DXMT is never copied over the engine's builtin `d3d11`/`dxgi`; doing that was the cause of the black window.
- **`try_map_free_area mmap() error` / `setupapi copy error 1812`.** These are harmless noise.
- **Steam opens but the game doesn't.** The game may need you to log in to Steam first. Check the newest file in `~/Library/Application Support/Licour/Logs/`.

## Roadmap

- [x] Core models, VDF/ACF parser, declarative recipes, CLI
- [x] Engine/bottle management, DXMT install, runtime supervisor
- [x] One-click Steam, game scanner, per-AppID recipes, `steam://` routing
- [x] SwiftUI app (Library, Bottles, Engines, Diagnostics)
- [ ] End-to-end validation of online multiplayer in R.E.P.O.
- [ ] More game recipes and a recipe contribution guide
- [ ] Signed and notarized releases

## Contributing

Issues and pull requests are welcome. Please keep changes focused, run `swift test` before you submit, and never commit third-party binaries (engines, DLLs, D3DMetal, installers).

## Third-party software and trademarks

Licour is released under the [MIT License](LICENSE). Third-party components retain their own licenses. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for authors, versions, licenses and sources:

- **Wine / WineCX** (LGPL-2.1-or-later): builds from [Sikarugir-App/Engines](https://github.com/Sikarugir-App/Engines) and [Gcenx/macOS_Wine_builds](https://github.com/Gcenx/macOS_Wine_builds).
- **DXMT** ([3Shain/dxmt](https://github.com/3Shain/dxmt), LGPL-2.1-or-later, Feifan He for CodeWeavers) and **DXVK** (zlib): each is subject to its own license.
- **MetalSharp-Wine 16.0** (optional arm64 engine, AGPL-3.0) with **FEX** (MIT) and **Mullion/DXMT** (LGPL-2.1-or-later): not distributed by Licour.
- **D3DMetal / Game Porting Toolkit**: separate Apple licence, non-commercial redistribution only; game development, testing or evaluation on Apple hardware only. See [notices](docs/d3dmetal.md).
- **Wine runtime libraries** (libinotify MIT, FreeType FTL/GPL-2.0+, GnuTLS/libtasn1 LGPL-2.1+, GMP/Nettle LGPL-3.0+/GPL-2.0+, SDL2 zlib): included in the 0.3.0 DMG, or build locally. [Rebuild and distribution instructions](docs/runtime-sources.md#runtime-distribution-and-rebuild).
- **Steam**: the installer is downloaded from Valve's official CDN at install time.

Steam and R.E.P.O. are trademarks of their respective owners, as are CrossOver, Apple, Metal and macOS. Licour is an independent project. It is not affiliated with or endorsed by Valve, CodeWeavers, Apple, Sikarugir, or any game developer or publisher.