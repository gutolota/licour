# Third-party notices

Licour is released under the [MIT License](LICENSE). It **does not include or redistribute any of the
software below**. Each component is downloaded at runtime by the user from its upstream release (or
imported from a local copy), unmodified, and stays under its own licence. Licour only starts it as a
separate program.

Licence facts were checked on 2026-12-20 against the upstream `LICENSE`/`COPYING` files, the GitHub
licence API and, for the arm64 engine, the licence files inside the v16.0 release. Where a licence could
not be confirmed, this file says **licence to be confirmed** instead of guessing.

## Experimental arm64 engine: MetalSharp-Wine 16.0

Catalog id `metalsharp-wine-16-arm64`. Licour downloads
`https://github.com/metalsharp/MetalSharp-Wine/releases/download/v16.0/metalsharp-wine-16.0-arm64.tar.xz`
and refuses it unless its SHA-256 is
`6405412933e4043f94dcc1ed92ac1c6cd0674d5d6586edda8fdb640eea912a43` (the value in the release's
`SHA256SUMS`). It is used only for new bottles that opt in to it, with DXMT (Mullion) graphics.

**How Licour uses it:** downloaded at runtime from the upstream release, unmodified, not bundled.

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

**AGPL-3.0.** Licour does not modify, link against or redistribute MetalSharp-Wine; it downloads the
unmodified upstream release and runs it as a separate program. The corresponding source for exactly this
release is the [`v16.0` tag](https://github.com/metalsharp/MetalSharp-Wine/tree/v16.0) (commit
`d7ab99021954bc5ba182f3b1f366b06aa4139c8f`). Licour itself stays MIT.

Licour does not use the D3DMetal, VKD3D-Proton or DXVK lanes of this engine: arm64 bottles are DXMT only.

## Default engines and layers (x86-64 under Rosetta 2)

| Component | Authors / maintainers | Licence | Source | How Licour uses it |
|---|---|---|---|---|
| Wine | The Wine project authors (Copyright (c) 1993-2026, see `AUTHORS`) | LGPL-2.1-or-later | [gitlab.winehq.org/wine/wine](https://gitlab.winehq.org/wine/wine) | inside the engines below |
| Wine 11 / WineCX engine builds | Sikarugir-App (Gcenx and contributors); WineCX is CodeWeavers' Wine | Wine: LGPL-2.1-or-later ([Sikarugir-App/wine](https://github.com/Sikarugir-App/wine) `LICENSE`); packaging: licence to be confirmed | [Sikarugir-App/Engines](https://github.com/Sikarugir-App/Engines) | downloaded at runtime from the upstream release (pinned SHA-256), unmodified, not bundled; Licour patches one string in its copy of `kernelbase.dll` (Steam `--in-process-gpu`) |
| WineHQ macOS builds | Gcenx | Wine: LGPL-2.1-or-later; packaging: licence to be confirmed | [Gcenx/macOS_Wine_builds](https://github.com/Gcenx/macOS_Wine_builds) | optional catalog download, unmodified, not bundled |
| Licour runtime (x86_64): libinotify-kqueue 20240724, FreeType 2.14.3, GMP 6.3.0, Nettle 3.10.2, libtasn1 4.21.0, GnuTLS 3.8.14, SDL2 2.32.10 | Dmitry Matveev, Vladimir Kondratyev (libinotify); The FreeType Project; the GMP, Nettle, libtasn1 and GnuTLS authors; Sam Lantinga and SDL contributors | MIT; FTL OR GPL-2.0-or-later; LGPL-3.0-or-later OR GPL-2.0-or-later (GMP, Nettle); LGPL-2.1-or-later (libtasn1, GnuTLS); Zlib | official source tarballs pinned by SHA-256 in [`scripts/build-runtime.sh`](scripts/build-runtime.sh) | built by the user with `scripts/build-runtime.sh` and imported with `licour engine import-runtime`; not bundled. Licence texts go into the runtime's `licenses/`; the script also writes a sources tarball (corresponding source). Portions of this software are copyright © The FreeType Project (www.freetype.org). All rights reserved. Licour no longer downloads or copies anything from the Sikarugir Template; a copy left by Licour 0.2.1/0.2.2 is still read. |
| DXMT | Feifan He for CodeWeavers (Copyright (c) 2023-2026) and contributors | LGPL-2.1-or-later | [3Shain/dxmt](https://github.com/3Shain/dxmt); Sikarugir's build: [Sikarugir-App/dxmt](https://github.com/Sikarugir-App/dxmt) | downloaded at runtime from the official 3Shain/dxmt release (catalog); a Template DXMT copied by Licour 0.2.x is still read, unmodified, injected per launch; not bundled |
| DXVK | DXVK contributors | zlib | [doitsujin/dxvk](https://github.com/doitsujin/dxvk) | optional, user-supplied; not bundled |
| D3DMetal (Game Porting Toolkit) | Apple Inc. | Apple licence; non-commercial redistribution only | closed source; [developer.apple.com/games/game-porting-toolkit](https://developer.apple.com/games/game-porting-toolkit/) | never downloaded by Licour: the user downloads Apple's GPTK after accepting Apple's licence and imports it (`licour engine import-d3dmetal <dmg-or-dir>`); not bundled |

Details and the replacement plan: [docs/runtime-sources.md](docs/runtime-sources.md).

## Trademarks

Steam and R.E.P.O. are trademarks of their respective owners, as are CrossOver, Apple, Metal and macOS.
Licour is an independent project, not affiliated with or endorsed by Valve, CodeWeavers, Apple,
Sikarugir, MetalSharp, FEX-Emu, WineHQ, or any game developer or publisher.
