<p align="center">
  <img src="../licour-icon-light.png" width="140" alt="Ícone do Licour">
</p>

<h1 align="center">Licour</h1>

<p align="center">
  <b>L.I.C.O.U.R.</b> — <i>Layer for Integrated Compatibility Over Unified Runtimes</i><br>
  Gerenciador open-source para rodar jogos e apps Windows em Macs com Apple Silicon.
</p>

<p align="center">
  <a href="../../README.md">English</a> ·
  <b>Português (Brasil)</b> ·
  <a href="README.es.md">Español</a> ·
  <a href="README.zh-CN.md">简体中文</a>
</p>

> [!NOTE]
> O [README em inglês](../../README.md) é a versão de referência. Em caso de divergência, ele prevalece.

---

## O que é o Licour?

O Licour é um app nativo em SwiftUI acompanhado de uma ferramenta de linha de comando (`licour`). Ele gerencia **engines Wine**, **bottles** (prefixos Wine), **camadas de tradução gráfica** e **receitas por jogo**. O objetivo é chegar a uma estabilidade próxima à do CrossOver usando só componentes open-source:

- Engines **Wine / WineCX**, como as builds do Sikarugir e do Gcenx
- **DXMT** (Direct3D 10/11 → Metal) e **DXVK**
- Importação opcional de um D3DMetal / Game Porting Toolkit da Apple **já instalado localmente**

O Licour não distribui nenhum binário de terceiros. Engines e camadas são baixadas das releases oficiais ou importadas de cópias que você já tem.

> [!WARNING]
> O projeto está em fase **alpha**. Ainda há arestas, os formatos em disco podem mudar sem compatibilidade e alguns jogos ainda não rodam.

## Capturas de tela

| Biblioteca | Bottles |
|---|---|
| ![Biblioteca](../screenshots/library-light.png) | ![Bottles](../screenshots/bottles.png) |
| **Engines e camadas** | **Diagnóstico** |
| ![Engines](../screenshots/engines.png) | ![Diagnóstico](../screenshots/diagnostics.png) |

## Recursos

- **Interface híbrida, com biblioteca e bottles.** Os jogos instalados aparecem numa biblioteca e os bottles ficam na barra lateral. Um bottle pode ficar em qualquer pasta, inclusive num SSD externo.
- **Gerenciador de engines.**
  - Baixa engines de um catálogo curado (`Recipes/engines-catalog.json`), que busca a release mais recente no GitHub.
  - Importa arquivos `.tar.xz`/`.tar.gz` ou pastas.
  - Detecta engines já instaladas pelo CrossOver ou por wrappers do Sikarugir.
- **Camadas gráficas.** Instala o DXMT em qualquer engine, usa o DXVK ou importa um D3DMetal local, com escolha por engine.
- **Receitas declarativas, em dois níveis:**
  1. **Receitas de bottle** (`Recipes/bottles/`) criam um ambiente pronto para uso. Por exemplo, `steam.json` instala o Steam com MSync, DXMT e ajustes de estabilidade no CEF.
  2. **Receitas de jogo** (`Recipes/games/<appid>-*.json`) são aplicadas automaticamente quando um jogo Steam é detectado via `libraryfolders.vdf` e `appmanifest_*.acf`. Por exemplo, `3241660-repo.json` configura o R.E.P.O. (Steam Overlay ativo; o Licour roda o `steamwebhelper.exe` com `--in-process-gpu` para o overlay renderizar).
- **Integração com o Steam.**
  - Instalação do Steam em um clique.
  - Detecção dos jogos instalados a partir dos arquivos da biblioteca do Steam.
  - Abertura de jogos direto ou pelo Steam.
  - URLs `steam://` (`rungameid`, `joinlobby`, `connect`) tratadas nativamente pelo macOS.
- **Supervisor de processos.** Monta o ambiente de execução certo (`DYLD_FALLBACK_LIBRARY_PATH`, `WINEDLLPATH`, modo de sincronização, flags específicas da engine), grava um log por processo e encerra só os processos que ele mesmo abriu.
- **Diagnóstico do sistema.** Verifica a arquitetura, a versão do macOS, o Rosetta 2, as ferramentas de build e as engines instaladas.

## Requisitos

| | |
|---|---|
| Sistema | macOS 14 Sonoma ou superior (para o Steam no Wine 11, recomenda-se o 15.4+) |
| Hardware | Mac com Apple Silicon (`arm64`) |
| Rosetta 2 | Obrigatório (`softwareupdate --install-rosetta --agree-to-license`) |
| Build | Swift 6+ (Command Line Tools). O Xcode é opcional e só serve para abrir o projeto Xcode. |

## Primeiros passos

```bash
git clone https://github.com/gutolota/licour.git && cd licour
swift build -c release --package-path Packages/LicourCore
alias licour="$PWD/Packages/LicourCore/.build/release/licour"
./scripts/build-app.sh && open build/Licour.app   # app macOS, sem Xcode

licour doctor                                          # verifica o sistema
licour engine download wine-sikarugir-11 --path Recipes
licour engine list                                     # anote o id da engine
licour engine download dxmt-latest --engine <engine-id> --path Recipes
licour steam install --engine <engine-id> --path Recipes
licour steam games
licour steam launch 3241660                            # ex.: R.E.P.O.
```

A referência completa da CLI, os locais dos arquivos, o formato das receitas e as dicas de solução de problemas estão no [README em inglês](../../README.md#cli-reference).

## Solução de problemas

- **`run_wineboot failed to start wineboot 1` com o Wine 11 do Sikarugir.** Essa engine precisa da variável `SikarugirAppWine11=1`. O Licour a define sozinho quando o arquivo `version` da engine menciona Sikarugir.
- **`Library not loaded: @rpath/libinotify.0.dylib`.** O Licour inclui as pastas `Frameworks` da engine e do Template do Sikarugir no `DYLD_FALLBACK_LIBRARY_PATH`. Se for rodar o Wine manualmente, faça o mesmo.
- **Os erros `try_map_free_area mmap()` e `setupapi copy error 1812`** são inofensivos.

## Contribuindo

Issues e pull requests são bem-vindos. Rode `swift test` antes de enviar e nunca faça commit de binários de terceiros (engines, DLLs, D3DMetal ou instaladores).

## Software de terceiros e marcas

O Licour usa a [licença MIT](../../LICENSE) e **não inclui nem redistribui binários de terceiros**:

- **Wine / WineCX** (LGPL-2.1 ou posterior): builds de [Sikarugir-App/Engines](https://github.com/Sikarugir-App/Engines) e [Gcenx/macOS_Wine_builds](https://github.com/Gcenx/macOS_Wine_builds).
- **DXMT** ([3Shain/dxmt](https://github.com/3Shain/dxmt)) e **DXVK**: cada um segue a própria licença.
- **D3DMetal / Game Porting Toolkit**: software da Apple, sujeito à licença da Apple. O Licour só importa uma cópia que o usuário já obteve e nunca a redistribui.
- **Steam**: o instalador é baixado do CDN oficial da Valve na hora da instalação.

Steam e R.E.P.O. são marcas de seus respectivos donos, assim como CrossOver, Apple, Metal e macOS. O Licour é um projeto independente, sem afiliação nem endosso da Valve, da CodeWeavers, da Apple, do Sikarugir ou de qualquer desenvolvedora ou publicadora de jogos.
