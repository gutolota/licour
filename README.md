<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/licour-icon-dark.png">
    <img src="docs/licour-icon-light.png" width="140" alt="Licour Icon">
  </picture>
</p>

# Licour

**L.I.C.O.U.R.** — *Layer for Integrated Compatibility Over Unified Runtimes*

Gerenciador open-source para macOS (Apple Silicon) focado em rodar jogos e aplicativos Windows com estabilidade próxima ao CrossOver usando **WineCX** + **DXMT** / **DXVK** (e importação local opcional de **D3DMetal/GPTK**).

## Objetivos do Projeto

- **UX Híbrida (Biblioteca + Bottles):** visão de biblioteca de jogos/apps em destaque, com gerenciamento completo de bottles na sidebar e suporte a pastas customizadas (ex.: SSD externo).
- **Receitas Declarativas (2 níveis):**
  1. *Bottle Recipes* (`Recipes/bottles/`): criação e instalação automatizada de ambientes como **Steam** (`steam.json`) já configurados com `MSync`, `DXMT` e ajustes de estabilidade do CEF.
  2. *Game Recipes* (`Recipes/games/`): perfis por `AppID` aplicados automaticamente ao detectar jogos instalados via `libraryfolders.vdf` e `appmanifest_*.acf` (ex.: `3241660-repo.json` para **R.E.P.O.** com isolamento do Steam Overlay).
- **Integração Nativa macOS:** roteamento de URLs `steam://` (`joinlobby`, `rungameid`, `connect`), supervisor de processos e diagnóstico em tempo real (`SystemDoctor`).

## Requisitos

- macOS 14.0 (Sonoma) ou superior
- Mac com Apple Silicon (`arm64`) e **Rosetta 2** instalada
- Para o core/CLI: Swift 6+ (Command Line Tools)
- Para o app macOS (`LicourApp`): Xcode instalado para compilar/executar `LicourApp/Licour.xcodeproj`

## Arquitetura

```text
licour/
├── LICENSE
├── README.md
├── Recipes/
│   ├── bottles/steam.json
│   └── games/3241660-repo.json
├── Packages/LicourCore/
│   ├── Package.swift
│   ├── Sources/LicourCore/     # Modelos, RecipeStore, VDFParser, SteamURLRouter, SystemDoctor
│   ├── Sources/LicourCLI/      # Binário `licour` para diagnóstico e testes
│   └── Tests/LicourCoreTests/
└── LicourApp/
    ├── Licour.xcodeproj        # Projeto Xcode SwiftUI linkando ../Packages/LicourCore
    ├── App/
    ├── Features/
    └── Resources/
```

## Comandos Úteis (CLI e Testes)

```bash
# Rodar todos os testes unitários (com Command Line Tools sem Xcode)
swift test --package-path Packages/LicourCore -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing

# Diagnosticar o Mac (Arquitetura, macOS, Rosetta 2, ferramentas e engines locais)
swift run --package-path Packages/LicourCore licour doctor

# Listar receitas disponíveis no repositório
swift run --package-path Packages/LicourCore licour recipes list --path Recipes

# Testar roteamento de URL steam://
swift run --package-path Packages/LicourCore licour steam parse-url "steam://joinlobby/3241660/109775241000000000/76561198000000000"
```

## Abrindo a UI no Xcode

Com o Xcode instalado, abra `LicourApp/Licour.xcodeproj`. O projeto já referencia o Swift Package local `Packages/LicourCore`, configura o esquema de URL `steam://` em `Info.plist` e desabilita o App Sandbox em `Licour.entitlements` para permitir a execução de processos Wine/Rosetta.

## Roadmap (MVP v0.1)

1. **Fase 1 — Fundação & Estrutura:** Repositório, modelos `LicourCore`, parser VDF/ACF, receitas declarativas (`steam.json`, `3241660-repo.json`), `SystemDoctor`, CLI e projeto Xcode.
2. **Fase 2 — Engines, Bottles & Runtime:** `EngineManager` (WineCX + DXMT/DXVK + importação local de D3DMetal), `BottleManager` e `WineProcessSupervisor`.
3. **Fase 3 — Automação Steam & Receitas:** Instalador 1-clique da Steam, scanner automático de jogos e aplicação de receitas por AppID.
4. **Fase 4 — Interface SwiftUI:** Biblioteca, Bottles, Engines e console de diagnóstico/logs ao vivo.
5. **Fase 5 — Validação Real:** Teste ponta a ponta da Steam e multiplayer online do **R.E.P.O.** no macOS.

## Licenças de terceiros e marcas

Licour é distribuído sob a licença MIT e **não inclui binários de terceiros**. Engines, camadas gráficas e instaladores são baixados pelo usuário diretamente das fontes oficiais, ou importados de cópias locais:

- **Wine / WineCX** (LGPL-2.1+): builds de [Sikarugir-App/Engines](https://github.com/Sikarugir-App/Engines) e [Gcenx/macOS_Wine_builds](https://github.com/Gcenx/macOS_Wine_builds).
- **DXMT** ([3Shain/dxmt](https://github.com/3Shain/dxmt)) e **DXVK**: sujeitos às respectivas licenças.
- **D3DMetal / Game Porting Toolkit**: software da Apple sujeito à licença da Apple. O Licour só importa uma cópia local já obtida pelo usuário e nunca a redistribui.
- **Steam**: o instalador é baixado do CDN oficial da Valve no momento da instalação.

Steam e R.E.P.O. são marcas de seus respectivos donos, assim como CrossOver, Apple, Metal e macOS. Licour é um projeto independente, sem afiliação ou endosso da Valve, CodeWeavers, Apple, Sikarugir ou dos estúdios dos jogos.
