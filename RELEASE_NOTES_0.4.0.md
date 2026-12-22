# Licour 0.4.0 (Draft Release Notes)

Built on top of `v0.3.2`, Licour `0.4.0` introduces **Live Tiered AOT Recompilation** for ARM64 + FEX engines, **Docker-style APFS Base Layers** for instant zero-byte bottle creation, bundled **D3DMetal / DXVK** support on ARM64 engines, and **anonymous Community AOT Profiles (`.licourprofile.json`)**.

## Highlights

### ⚡ Live Tiered AOT Recompiler (Beta)
- **Zero-config background compilation while you play:** Enable **Live AOT Recompiler** on any ARM64 (`MetalSharp-Wine 16.0` + FEX) bottle. A low-priority E-core daemon (`licour_aotd.py`, `nice +15`) automatically detects game executables (including games installed in `SharedSteamLibrary`), injects the universal ARM64EC runtime, discovers hot functions and indirect call targets in real time, compiles native ARM64EC shards, and hot-loads them atomically with zero restarts.
- **Smart Batching & Call-Graph Expansion:** Keeps the PE image parsed in memory per session, batches hot functions (`min_batch_size=16`, `batch_wait_s=8s`, fast bootstrap on the first shard), and expands 1-hop direct callees so shards stay dense with low background CPU overhead.
- **Instant Tier-0 Warm Boots & Automatic Quarantine:** On game exit, verified live shards compact into a single `base-lean.dll` loaded in `<1s` on the next launch. A 5-second post-hotload watchdog automatically quarantines any problematic shard on abnormal exit.
- **DRM/Packer-Aware:** Automatically detects and gracefully skips packed/DRM-protected binaries (e.g., Enigma Protector) and ignores Windows/Steam helper executables.
- **Expanded SSE Coverage:** Added bit-exact ARM64 lifting for `pshuflw`, `pblendw`, `cvttpd2dq`, and `rcpps`.

### 🐳 Docker-Style APFS Bottle Layering (0 Extra Bytes)
- **Base Layer (APFS) on New Bottle:** Creating a new bottle (even across `x86_64` ↔ `arm64`) can inherit Steam client binaries, `libraryfolders.vdf`, and cross-username game `AppData` / `Saved Games` instantaneously via APFS Copy-on-Write (`cp -cR`) without touching `drive_c/windows` or `.reg` files.
- **Provenance Tracking:** Managed bottles record `licour-layer.json` and display a **`Layered from <Bottle>`** badge in **Bottles**.
- **CLI Parity:** `licour bottle create <name> --engine <id> --from <base-bottle>` and `licour bottle reuse <source> <dest>`.

### 🎮 ARM64 + FEX Graphics & Steam Stability
- **Bundled D3DMetal & DXVK Unlocked on ARM64:** Engines like `MetalSharp-Wine 16.0` that ship bundled `d3dmetal-gptk4-beta4` or `dxvk` runtimes can now select **D3DMetal (Apple GPTK)** and **DXVK** directly in Bottles.
- **MetalSharp Steam CEF Fix:** Automatically strips `-cef-disable-gpu` on ARM64 engines so MetalSharp's built-in `chromium_software_drawing` injects `--no-sandbox` into `steamwebhelper.exe` cleanly (eliminating `StorageService` `0x80000003` / `winedbg.exe` crash loops).

### 🤝 Community AOT Profiles (`gutolota/licour-aot-profiles`) — Privacy-First
- **100% Anonymous & Legal:** Profiles (`.licourprofile.json`) contain **only** `pe_sha256`, `module_name`, `lifter_version`, `hot_rvas`, and `quarantined_rvas` — never game bytes, compiled binaries, local paths, or user IDs.
- **Automatic Read-Only Download (GitHub CDN):** Licour automatically fetches matching profiles from [gutolota/licour-aot-profiles](https://github.com/gutolota/licour-aot-profiles) (launching with **Marvel's Spider-Man Remastered: 3,347 hot RVAs + 78 auto-quarantined** and **R.E.P.O. `UnityPlayer.dll`: 2,999 hot RVAs**) and compiles native ARM64EC code locally from your installed game binary.
- **No Automatic Uploads:** Background uploads are **disabled by default** (`uploadEnabled = false`, `endpointURL = nil`). Players can opt in to share anonymized profiles manually via **Share on GitHub…** or **Export Profile…** in **Diagnostics → Live AOT Recompiler**, or via CLI (`licour aot sync-profiles`, `licour aot profiles`, `licour aot export-profile`, `licour aot import-profile`).
- **Bundled Live AOT Runtime:** Recompiler scripts and prebuilt Windows runtime binaries (`licour_aot_runtime.dll`, `licour_inject.exe`) are bundled inside `Licour.app/Contents/Resources/AOT/`.

## Verification
- **LicourCore Swift Suite:** 135 tests passing across 31 suites (`swift test`).
- **Live AOT Python Suite:** 10 tests passing (Phase 0 multithread hot-load, Phase 1 live runtime E2E, Phase 2 daemon cold+warm Tier-0, SSE ops, call-graph expansion, community profiles, cache & intrinsics).
- **Live Gameplay Validated:** *Marvel's Spider-Man Remastered* (D3DMetal + ARM64 + Live AOT: Tier-0 instant boot, batched 43–46 fn/shard hot-loading, automatic 5s watchdog quarantine of 78 unsafe RVAs and clean compaction of 666+ safe native functions).
