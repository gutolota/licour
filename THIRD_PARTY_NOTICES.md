# Third-party notices

Licour's own code is released under the [MIT License](LICENSE). The 0.3.0 DMG includes the x86_64 host libraries with their licences and corresponding sources in `Contents/Resources/Runtime/`. Apple's optional D3DMetal evaluation components are distributed separately within `Contents/Resources/D3DMetal/` under Apple's own agreement. Wine engines, DXMT, Steam and games are not part of the DMG.

Licence facts were checked on 2026-12-20 against the upstream `LICENSE`/`COPYING` files, the GitHub
licence API and, for the arm64 engine, the licence files inside the v16.0 release. Where a licence could
not be confirmed, this file says **licence to be confirmed** instead of guessing.

## Licour Wine x86_64 26.3.0-1

[Separate engine release and corresponding sources](https://github.com/gutolota/licour/releases/tag/wine-cx26.3.0-1):
Wine authors and CodeWeavers, Wine subtree from CrossOver 26.3.0 with three Licour patches
(LGPL-2.1-or-later). See the build kit for patches, scripts, Wine AUTHORS and licence texts.
The unmodified shared Wine Mono 10.4.1 and Wine Gecko 2.47.4 addons retain their component
licences (MIT, LGPL, MPL and others; see `share/licour-source/licenses` and the two source archives).
DXMT v0.80 builtin is a separate [upstream download](https://github.com/3Shain/dxmt/releases/tag/v0.80),
not part of the engine archive. No commercial CrossOver application, Steam client or games included.

## arm64 engine: MetalSharp-Wine 16.0 (FEX)

MetalSharp-Wine 16.0 is the catalog's opt-in arm64 engine for new bottles. It is downloaded at
runtime from the upstream v16.0 release (the `.app` bundle inside `MetalSharp-Wine-16.0-arm64.zip`,
SHA-256 `df8a2f93ec853f5a87065ced30041900238e8be8a7bac155476d0621c8bd9dc1`), AGPL-3.0, unmodified, and
never bundled with Licour. These credits document every component it contains.

| Component | Authors / maintainers | Licence | Source |
|---|---|---|---|
| MetalSharp-Wine (its own scripts, docs, tests, build glue, `bin/linuxhost`, Steam bridge) | The MetalSharp project and contributors (top contributors on GitHub: aaf2tbz, catalinb13, multision, tlzxsun, gkaragioul) | AGPL-3.0 | [tag v16.0](https://github.com/metalsharp/MetalSharp-Wine/tree/v16.0) (commit `d7ab99021954bc5ba182f3b1f366b06aa4139c8f`); [LICENSE](https://github.com/metalsharp/MetalSharp-Wine/blob/v16.0/LICENSE) |
| Wine (12.0-rc1 base) and MetalSharp's Wine changes | The Wine project authors (see Wine's `AUTHORS`) | LGPL-2.1-or-later | [gitlab.winehq.org/wine/wine](https://gitlab.winehq.org/wine/wine); MetalSharp's tree at [tag v16.0](https://github.com/metalsharp/MetalSharp-Wine/tree/v16.0) |
| WineForge (launcher, game and macOS fixes; msync) | Radim Vesely | LGPL-2.1-or-later, as stated in MetalSharp-Wine's [docs/LICENSES.md](https://github.com/metalsharp/MetalSharp-Wine/blob/v16.0/docs/LICENSES.md) (the repository itself has no licence metadata) | [Alien4042x/WineForge](https://github.com/Alien4042x/WineForge) |
| FEX (x86/x86-64 translation, `libarm64ecfex.dll`, `libwow64fex.dll`) | Ryan Houdek and the FEX-Emu contributors | MIT (Copyright (c) 2019 Ryan Houdek) | [FEX-Emu/FEX](https://github.com/FEX-Emu/FEX) |
| Mullion (DXMT fork; Direct3D 10/11/12 on Metal, `GRAPHICS_BACKEND=dxmt`) | Mullion contributors; DXMT by Feifan He for CodeWeavers | LGPL-2.1 (GitHub) / LGPL-2.1-or-later (MetalSharp docs) | [dttdrv/mullion](https://github.com/dttdrv/mullion); build revision `744b3941` |
| WFDXCompat | Radim Vesely | LGPL-2.1-or-later | via MetalSharp-Wine [docs/LICENSES.md](https://github.com/metalsharp/MetalSharp-Wine/blob/v16.0/docs/LICENSES.md) |
| DXVK, DXVK-MacOS (dxbc-spirv) | DXVK contributors | zlib (dxbc-spirv: MIT) | [doitsujin/dxvk](https://github.com/doitsujin/dxvk) |
| VKD3D-Proton | VKD3D-Proton contributors | LGPL-2.1 | listed in the release's `share/licenses/` |
| MoltenVK | The Khronos Group and contributors | Apache-2.0 | listed in the release's `share/licenses/moltenvk` |
| WineMetalGL | The MetalSharp project | LGPL-3.0 | [metalsharp/WineMetalGL](https://github.com/metalsharp/WineMetalGL) |
| D3DMetal pipeline cache (`libmetalsharp-cache.dylib`, adapted from MacGameFix) | MetalSharp; MacGameFix by Mathias Kowoll | GPL-3.0 | [MathiasKowoll/MacGameFix](https://github.com/MathiasKowoll/MacGameFix); source in the release's `share/licenses/d3dmetal-cache/` |
| MetalVR (with ALVR `server_core`; OpenComposite as a separate DLL) | The MetalVR authors | MIT (OpenComposite: GPL-3.0) | listed in the release's `share/licenses/metalvr` |
| `wine -linuxhost` Linux engine (voile-lkd, Zagrios's FEX, Neptune, voile-wine drivers, Obelisk launcher) | Zagrios and the Obelisk contributors; Neptune by Turing Software LLC | GPL-3.0 (voile-lkd, launcher, Zagrios's Neptune changes); MIT (FEX fork, Neptune); LGPL-2.1-or-later (voile-wine) | [Zagrios/Obelisk](https://github.com/Zagrios/Obelisk), [Zagrios/voile-lkd](https://github.com/Zagrios/voile-lkd); notices in the release's `lib/linuxhost/licenses/NOTICE.md` |
| Wine Mono 11.3.99, Wine Gecko 2.47.4 | Wine Mono / Wine Gecko authors | licence to be confirmed | shipped in the release's `share/wine/` |
| Libraries (FFmpeg, GStreamer, FreeType, GnuTLS, GLib, SDL2, libpng, …) | their respective authors | each keeps its own licence | texts in the release's `share/licenses/` |
| Microsoft VC++ and core-fonts installers, DXC, `d3dcompiler_47.dll`, WebView2 installer | Microsoft | Microsoft redistribution terms (included unmodified) | release's `share/licenses/dxc`, `share/licenses/windows-sdk` |
| Apple D3DMetal (Game Porting Toolkit 4 beta 4), Metal Shader Converter | Apple Inc. | Apple licence (included unmodified, Apple-signed) | release's `share/licenses/d3dmetal`, `share/licenses/metal-shaderconverter` |

The full list, with every licence text, is in the downloaded engine (`share/licenses/`,
`share/doc/metalsharp/LICENSES.md`, `share/doc/metalsharp/PROVENANCE.md`) and in
[docs/LICENSES.md at v16.0](https://github.com/metalsharp/MetalSharp-Wine/blob/v16.0/docs/LICENSES.md).

**AGPL-3.0.** Licour runs an existing MetalSharp-Wine installation as a separate program.
The corresponding source for this
release is the [`v16.0` tag](https://github.com/metalsharp/MetalSharp-Wine/tree/v16.0) (commit
`d7ab99021954bc5ba182f3b1f366b06aa4139c8f`). Licour itself stays MIT.

Licour does not use the D3DMetal, VKD3D-Proton or DXVK lanes of this engine: arm64 bottles are DXMT only.

## Default engines and layers (x86-64 under Rosetta 2)

| Component | Authors / maintainers | Licence | Source | How Licour uses it |
|---|---|---|---|---|
| Wine | The Wine project authors (Copyright (c) 1993-2026, see `AUTHORS`) | LGPL-2.1-or-later | [gitlab.winehq.org/wine/wine](https://gitlab.winehq.org/wine/wine) | inside the engines below |
| Wine 11 / WineCX engine builds | Sikarugir-App (Gcenx and contributors); WineCX is CodeWeavers' Wine | Wine: LGPL-2.1-or-later ([Sikarugir-App/wine](https://github.com/Sikarugir-App/wine) `LICENSE`); packaging: licence to be confirmed | [Sikarugir-App/Engines](https://github.com/Sikarugir-App/Engines) | downloaded from upstream, not bundled; Licour patches one string in its local copy of `kernelbase.dll` (Steam `--in-process-gpu`) |
| WineHQ macOS builds | Gcenx | Wine: LGPL-2.1-or-later; packaging: licence to be confirmed | [Gcenx/macOS_Wine_builds](https://github.com/Gcenx/macOS_Wine_builds) | optional catalog download, unmodified, not bundled |
| DXMT | Feifan He for CodeWeavers (Copyright (c) 2023-2026) and contributors | LGPL-2.1-or-later | [3Shain/dxmt](https://github.com/3Shain/dxmt); Sikarugir's build: [Sikarugir-App/dxmt](https://github.com/Sikarugir-App/dxmt) | downloaded at runtime from the official 3Shain/dxmt release (catalog); a Template DXMT copied by Licour 0.2.x is still read, unmodified, injected per launch; not bundled |
| DXVK | DXVK contributors | zlib | [doitsujin/dxvk](https://github.com/doitsujin/dxvk) | optional, user-supplied; not bundled |
| D3DMetal (Game Porting Toolkit) | Apple Inc. | Apple licence; non-commercial redistribution only | closed source; [developer.apple.com/games/game-porting-toolkit](https://developer.apple.com/games/game-porting-toolkit/) | [Optional bundled 4.0 beta 4 evaluation layer](docs/d3dmetal.md), or manual import. Apple software, not MIT. Only for game development, testing or evaluation on Apple hardware; see `D3DMetal/License.rtf` and `Acknowledgements.rtf` |

## Separate runtime: licour-runtime-x86_64-1

| Component | Authors / maintainers | Licence |
|---|---|---|
| libinotify-kqueue 20240724 | Dmitry Matveev, Vladimir Kondratyev and contributors | MIT |
| FreeType 2.14.3 | The FreeType Project | FTL OR GPL-2.0-or-later |
| GMP 6.3.0 | GNU MP authors | LGPL-3.0-or-later OR GPL-2.0-or-later |
| Nettle 3.10.2 (including Hogweed) | GNU Nettle authors | LGPL-3.0-or-later OR GPL-2.0-or-later |
| libtasn1 4.21.0 | GNU libtasn1 authors | LGPL-2.1-or-later |
| GnuTLS 3.8.14 | GnuTLS authors | LGPL-2.1-or-later |
| SDL2 2.32.10 | Sam Lantinga and SDL contributors | Zlib |

Portions of this software are copyright © The FreeType Project (www.freetype.org). All rights reserved.

`licour-runtime-x86_64-1.tar.gz` contains replaceable dynamic libraries, licence texts in `licenses/`
and `RUNTIME.json` with upstream URLs, versions and source hashes. Licour builds unpatched sources,
rewrites Mach-O install names for relocation and signs the libraries ad hoc. Import only the extracted
folder with `licour engine import-runtime`. The matching `licour-runtime-x86_64-1-sources.tar` contains
the source archives and build script. See [sources and rebuild instructions](docs/runtime-sources.md#runtime-distribution-and-rebuild).

## Trademarks

Steam and R.E.P.O. are trademarks of their respective owners, as are CrossOver, Apple, Metal and macOS.
Licour is an independent project, not affiliated with or endorsed by Valve, CodeWeavers, Apple,
Sikarugir, MetalSharp, FEX-Emu, WineHQ, or any game developer or publisher.