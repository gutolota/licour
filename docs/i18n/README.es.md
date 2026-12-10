<p align="center">
  <img src="../licour-icon-light.png" width="140" alt="Icono de Licour">
</p>

<h1 align="center">Licour</h1>

<p align="center">
  <b>L.I.C.O.U.R.</b> — <i>Layer for Integrated Compatibility Over Unified Runtimes</i><br>
  Gestor de código abierto para ejecutar juegos y aplicaciones de Windows en Macs con Apple Silicon.
</p>

<p align="center">
  <a href="../../README.md">English</a> ·
  <a href="README.pt-BR.md">Português (Brasil)</a> ·
  <b>Español</b> ·
  <a href="README.zh-CN.md">简体中文</a>
</p>

> [!NOTE]
> La versión de referencia es el [README en inglés](../../README.md). Si hay alguna diferencia, prevalece esa versión.

---

## ¿Qué es Licour?

Licour es una aplicación nativa en SwiftUI con una herramienta de línea de comandos (`licour`). Gestiona **motores Wine**, **bottles** (prefijos de Wine), **capas de traducción gráfica** y **recetas por juego**. El objetivo es lograr una estabilidad similar a la de CrossOver usando solo componentes de código abierto:

- Motores **Wine / WineCX**, como las builds de Sikarugir y de Gcenx
- **DXMT** (Direct3D 10/11 → Metal) y **DXVK**
- Importación opcional de un D3DMetal / Game Porting Toolkit de Apple **ya instalado localmente**

Licour no distribuye binarios de terceros. Los motores y las capas se descargan de sus releases oficiales o se importan desde copias que ya tienes.

> [!WARNING]
> El proyecto está en fase **alpha**. Todavía tiene detalles por pulir, los formatos en disco pueden cambiar sin compatibilidad y algunos juegos aún no funcionan.

## Capturas de pantalla

| Biblioteca | Bottles |
|---|---|
| ![Biblioteca](../screenshots/library-light.png) | ![Bottles](../screenshots/bottles.png) |
| **Motores y capas** | **Diagnóstico** |
| ![Motores](../screenshots/engines.png) | ![Diagnóstico](../screenshots/diagnostics.png) |

## Funciones

- **Interfaz híbrida, con biblioteca y bottles.** Los juegos instalados aparecen en una biblioteca y los bottles se gestionan desde la barra lateral. Un bottle puede estar en cualquier carpeta, incluso en un SSD externo.
- **Gestor de motores.**
  - Descarga motores de un catálogo seleccionado (`Recipes/engines-catalog.json`) que busca la release más reciente en GitHub.
  - Importa archivos `.tar.xz`/`.tar.gz` o carpetas.
  - Detecta los motores ya instalados por CrossOver o por wrappers de Sikarugir.
- **Capas gráficas.** Instala DXMT en cualquier motor, usa DXVK o importa un D3DMetal local, a elegir por motor.
- **Recetas declarativas, en dos niveles:**
  1. Las **recetas de bottle** (`Recipes/bottles/`) crean un entorno listo para usar. Por ejemplo, `steam.json` instala Steam con MSync, DXMT y ajustes de estabilidad para CEF.
  2. Las **recetas de juego** (`Recipes/games/<appid>-*.json`) se aplican automáticamente al detectar un juego de Steam mediante `libraryfolders.vdf` y `appmanifest_*.acf`. Por ejemplo, `3241660-repo.json` configura R.E.P.O. (Steam Overlay activo; Licour ejecuta `steamwebhelper.exe` con `--in-process-gpu` para que el overlay se dibuje).
- **Integración con Steam.**
  - Instalación de Steam con un clic.
  - Detección de los juegos instalados a partir de los archivos de la biblioteca de Steam.
  - Inicio de juegos directamente o a través de Steam.
  - URLs `steam://` (`rungameid`, `joinlobby`, `connect`) gestionadas de forma nativa en macOS.
- **Supervisor de procesos.** Prepara el entorno de ejecución correcto (`DYLD_FALLBACK_LIBRARY_PATH`, `WINEDLLPATH`, modo de sincronización, flags específicos del motor), guarda un log por proceso y detiene solo los procesos que él mismo inició.
- **Diagnóstico del sistema.** Comprueba la arquitectura, la versión de macOS, Rosetta 2, las herramientas de compilación y los motores instalados.

## Requisitos

| | |
|---|---|
| Sistema | macOS 14 Sonoma o posterior (para Steam con Wine 11 se recomienda 15.4+) |
| Hardware | Mac con Apple Silicon (`arm64`) |
| Rosetta 2 | Obligatorio (`softwareupdate --install-rosetta --agree-to-license`) |
| Compilación | Swift 6+ (Command Line Tools). Xcode es opcional y solo hace falta para abrir el proyecto de Xcode. |

## Primeros pasos

```bash
git clone https://github.com/gutolota/licour.git && cd licour
swift build -c release --package-path Packages/LicourCore
alias licour="$PWD/Packages/LicourCore/.build/release/licour"
./scripts/build-app.sh && open build/Licour.app   # app de macOS, sin Xcode

licour doctor
licour engine download wine-sikarugir-11 --path Recipes
licour engine list                                     # anota el id del motor
licour engine download dxmt-latest --engine <engine-id> --path Recipes
licour steam install --engine <engine-id> --path Recipes
licour steam games
licour steam launch 3241660                            # p. ej. R.E.P.O.
```

La referencia completa de la CLI, las rutas de los archivos, el formato de las recetas y la solución de problemas están en el [README en inglés](../../README.md#cli-reference).

## Solución de problemas

- **`run_wineboot failed to start wineboot 1` con el Wine 11 de Sikarugir.** Este motor necesita la variable `SikarugirAppWine11=1`. Licour la define automáticamente cuando el archivo `version` del motor menciona Sikarugir.
- **`Library not loaded: @rpath/libinotify.0.dylib`.** Licour añade las carpetas `Frameworks` del motor y del Template de Sikarugir a `DYLD_FALLBACK_LIBRARY_PATH`. Si ejecutas Wine manualmente, haz lo mismo.
- **Los errores `try_map_free_area mmap()` y `setupapi copy error 1812`** son inofensivos.

## Contribuir

Los issues y pull requests son bienvenidos. Ejecuta `swift test` antes de enviar cambios y nunca hagas commit de binarios de terceros (motores, DLLs, D3DMetal o instaladores).

## Software de terceros y marcas

Licour se distribuye bajo la [licencia MIT](../../LICENSE) y **no incluye ni redistribuye binarios de terceros**:

- **Wine / WineCX** (LGPL-2.1 o posterior): builds de [Sikarugir-App/Engines](https://github.com/Sikarugir-App/Engines) y [Gcenx/macOS_Wine_builds](https://github.com/Gcenx/macOS_Wine_builds).
- **DXMT** ([3Shain/dxmt](https://github.com/3Shain/dxmt)) y **DXVK**: cada uno sujeto a su propia licencia.
- **D3DMetal / Game Porting Toolkit**: software de Apple, sujeto a la licencia de Apple. Licour solo importa una copia que el usuario ya obtuvo y nunca la redistribuye.
- **Steam**: el instalador se descarga del CDN oficial de Valve en el momento de la instalación.

Steam y R.E.P.O. son marcas de sus respectivos titulares, al igual que CrossOver, Apple, Metal y macOS. Licour es un proyecto independiente, sin afiliación ni respaldo de Valve, CodeWeavers, Apple, Sikarugir ni de ningún desarrollador o editor de juegos.
