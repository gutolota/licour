<p align="center">
  <img src="../licour-icon-light.png" width="140" alt="Licour 图标">
</p>

<h1 align="center">Licour</h1>

<p align="center">
  <b>L.I.C.O.U.R.</b> — <i>Layer for Integrated Compatibility Over Unified Runtimes</i><br>
  在 Apple Silicon Mac 上运行 Windows 游戏和应用的开源管理器。
</p>

<p align="center">
  <a href="../../README.md">English</a> ·
  <a href="README.pt-BR.md">Português (Brasil)</a> ·
  <a href="README.es.md">Español</a> ·
  <b>简体中文</b>
</p>

> [!NOTE]
> 本文为翻译版本，以[英文 README](../../README.md) 为准。

---

## Licour 是什么？

Licour 由一个原生 SwiftUI 应用和一个命令行工具（`licour`）组成，用于管理 **Wine 引擎**、**Bottle**（Wine 前缀）、**图形转译层**以及**游戏配方**。项目目标是只用开源组件，达到接近 CrossOver 的稳定性：

- **Wine / WineCX** 引擎，例如 Sikarugir 和 Gcenx 构建
- **DXMT**（Direct3D 10/11 → Metal）和 **DXVK**
- 可选：导入**本机已有的** Apple D3DMetal / Game Porting Toolkit

Licour 不附带任何第三方二进制文件。引擎和图形层从各自的官方发布页面下载，或者从你本机已有的副本导入。

> [!WARNING]
> 本项目目前处于 **alpha** 阶段。功能还不完善，磁盘上的数据格式可能会发生不兼容的变化，部分游戏暂时还无法运行。

## 截图

| 游戏库 | Bottles |
|---|---|
| ![游戏库](../screenshots/library-light.png) | ![Bottles](../screenshots/bottles.png) |
| **引擎与图形层** | **诊断** |
| ![引擎](../screenshots/engines.png) | ![诊断](../screenshots/diagnostics.png) |

## 功能

- **游戏库与 Bottle 混合界面**：已安装的游戏显示在游戏库中，Bottle 在侧边栏中管理。Bottle 可以放在任意路径，包括外置 SSD。
- **引擎管理**：
  - 从精选目录（`Recipes/engines-catalog.json`）下载引擎，自动获取 GitHub 上的最新版本。
  - 导入 `.tar.xz`/`.tar.gz` 压缩包或文件夹。
  - 检测 CrossOver 或 Sikarugir wrapper 已安装的引擎。
- **图形层**：可为任意引擎安装 DXMT、使用 DXVK，或导入本机的 D3DMetal，按引擎分别设置。
- **声明式配方，分两级**：
  1. **Bottle 配方**（`Recipes/bottles/`）用于创建开箱即用的环境。例如 `steam.json` 会安装 Steam，并预先配置好 MSync、DXMT 和 CEF 稳定性设置。
  2. **游戏配方**（`Recipes/games/<appid>-*.json`）在通过 `libraryfolders.vdf` 和 `appmanifest_*.acf` 检测到 Steam 游戏时自动生效。例如 `3241660-repo.json` 配置 R.E.P.O.（启用 Steam Overlay；Licour 以 `--in-process-gpu` 运行 `steamwebhelper.exe`，使 overlay 正常渲染）。
- **Steam 集成**：
  - 一键安装 Steam。
  - 读取 Steam 游戏库文件，自动扫描已安装的游戏。
  - 可直接启动游戏，也可通过 Steam 启动。
  - 在 macOS 中原生处理 `steam://` 链接（`rungameid`、`joinlobby`、`connect`）。
- **进程监管**：生成正确的运行环境（`DYLD_FALLBACK_LIBRARY_PATH`、`WINEDLLPATH`、同步模式、引擎专用参数），为每个进程单独记录日志，并且只结束由它启动的进程。
- **系统诊断**：检查 CPU 架构、macOS 版本、Rosetta 2、构建工具链以及已安装的引擎。

## 系统要求

| | |
|---|---|
| 系统 | macOS 14 Sonoma 或更高版本（在 Wine 11 上运行 Steam 建议使用 15.4 及以上） |
| 硬件 | Apple Silicon Mac（`arm64`） |
| Rosetta 2 | 必需（`softwareupdate --install-rosetta --agree-to-license`） |
| 构建 | Swift 6+（Command Line Tools）；Xcode 可选，仅在打开 Xcode 工程时需要 |

## 快速开始

```bash
git clone https://github.com/gutolota/licour.git && cd licour
swift build -c release --package-path Packages/LicourCore
alias licour="$PWD/Packages/LicourCore/.build/release/licour"
./scripts/build-app.sh && open build/Licour.app   # 构建 macOS 应用，无需 Xcode

licour doctor
licour engine download wine-sikarugir-11 --path Recipes
licour engine list                                     # 记下引擎 id
licour engine download dxmt-latest --engine <engine-id> --path Recipes
licour steam install --engine <engine-id> --path Recipes
licour steam games
licour steam launch 3241660                            # 例如 R.E.P.O.
```

完整的 CLI 参考、文件存放位置、配方格式和故障排查，请参阅[英文 README](../../README.md#cli-reference)。

## 故障排查

- **使用 Sikarugir Wine 11 时出现 `run_wineboot failed to start wineboot 1`**：该引擎需要设置环境变量 `SikarugirAppWine11=1`。如果引擎的 `version` 文件中包含 Sikarugir，Licour 会自动设置它。
- **出现 `Library not loaded: @rpath/libinotify.0.dylib`**：Licour 会把引擎和 Sikarugir Template 的 `Frameworks` 目录加入 `DYLD_FALLBACK_LIBRARY_PATH`。手动运行 Wine 时也需要这样设置。
- **`try_map_free_area mmap()` 和 `setupapi copy error 1812` 错误**无害，可以忽略。

## 参与贡献

欢迎提交 issue 和 pull request。提交前请先运行 `swift test`，并且不要提交任何第三方二进制文件（引擎、DLL、D3DMetal、安装程序）。

## 第三方软件与商标

Licour 采用 [MIT 许可证](../../LICENSE)发布，**不包含、也不再分发任何第三方二进制文件**：

- **Wine / WineCX**（LGPL-2.1 或更高版本）：构建来自 [Sikarugir-App/Engines](https://github.com/Sikarugir-App/Engines) 和 [Gcenx/macOS_Wine_builds](https://github.com/Gcenx/macOS_Wine_builds)。
- **DXMT**（[3Shain/dxmt](https://github.com/3Shain/dxmt)）和 **DXVK**：各自遵循其许可证。
- **D3DMetal / Game Porting Toolkit**：Apple 软件，受 Apple 许可条款约束。Licour 只导入用户已自行获取的副本，绝不再分发。
- **Steam**：安装时从 Valve 官方 CDN 下载安装程序。

Steam、R.E.P.O.、CrossOver、Apple、Metal 和 macOS 均为其各自所有者的商标。Licour 是独立项目，与 Valve、CodeWeavers、Apple、Sikarugir 以及任何游戏开发商或发行商均无关联，也未获得其认可。
