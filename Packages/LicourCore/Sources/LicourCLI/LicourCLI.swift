import Foundation
import LicourCore

private let licourVersion = "0.1.0-phase3"

@main
struct LicourCLIMain {
    static func main() async {
        let code = await run(args: Array(CommandLine.arguments.dropFirst()))
        exit(code)
    }

    private static func run(args: [String]) async -> Int32 {
        guard let command = args.first else {
            printHelp()
            return 0
        }

        let rest = Array(args.dropFirst())
        switch command {
        case "--help", "-h", "help":
            printHelp()
            return 0
        case "version", "--version":
            print("licour \(licourVersion)")
            return 0
        case "doctor":
            return runDoctor(args: rest)
        case "recipes":
            return runRecipes(args: rest)
        case "steam":
            return await runSteam(args: rest)
        case "engine":
            return await runEngine(args: rest)
        case "bottle":
            return await runBottle(args: rest)
        case "launch":
            return await runLaunch(args: rest)
        default:
            fputs("Comando desconhecido: \(command)\n", stderr)
            printHelp()
            return 1
        }
    }

    // MARK: - Help & Parsing Helpers

    private static func printHelp() {
        print("""
        Licour CLI v\(licourVersion)

        Uso:
          licour doctor [--json]
          licour recipes list [--path <dir>]
          licour recipes show <id> [--path <dir>]

          licour steam parse-url <steam://...>
          licour steam install [--name <bottle-name>] [--engine <id>] [--dir <custom-path>] [--installer <local-exe>] [--path <recipes-dir>] [--no-rosetta]
          licour steam games [--bottle <id-or-name>] [--path <recipes-dir>]
          licour steam launch <appid> [--bottle <id-or-name>] [--via-steam] [--direct-exe] [--path <recipes-dir>] [--no-rosetta]
          licour steam open-url <steam://...> [--bottle <id-or-name>] [--path <recipes-dir>] [--no-rosetta]
          licour steam add-library <bottle-id-or-name> <external-steam-dir>

          licour engine list
          licour engine catalog [--path <recipes-dir>]
          licour engine detect
          licour engine import <archive-or-dir> --name <name> [--version <ver>] [--kind wineCX|wineUpstream|custom]
          licour engine install-dxmt <archive-or-dir> --engine <id> [--version <ver>]
          licour engine import-d3dmetal <dir>
          licour engine download <catalog-id> [--engine <target-engine-id>] [--path <recipes-dir>]

          licour bottle list
          licour bottle create <name> [--recipe <id>] [--engine <id>] [--dir <custom-path>]
          licour bottle show <id-or-name>
          licour bottle set-engine <bottle-id-or-name> <engine-id>
          licour bottle delete <id-or-name> [--delete-files]

          licour launch <bottle-id-or-name> <executable> [--game-appid <appid>] [--no-rosetta] [-- <args...>]
          licour version
          licour --help
        """)
    }

    private static func optionValue(_ flag: String, in args: [String]) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else {
            return nil
        }
        return args[idx + 1]
    }

    private static func positionalArgs(in args: [String], valueFlags: Set<String>) -> [String] {
        var result: [String] = []
        var idx = 0
        while idx < args.count {
            let arg = args[idx]
            if arg == "--" {
                break
            }
            if valueFlags.contains(arg) {
                idx += 2
                continue
            }
            if arg.hasPrefix("--") {
                idx += 1
                continue
            }
            result.append(arg)
            idx += 1
        }
        return result
    }

    private static func resolveRecipesDirectory(from args: [String]) -> URL? {
        if let explicit = optionValue("--path", in: args) {
            return URL(fileURLWithPath: explicit, isDirectory: true)
        }
        return RecipeStore.defaultRecipesDirectory()
    }

    // MARK: - Doctor

    private static func runDoctor(args: [String]) -> Int32 {
        let report = SystemDoctor().run()
        if args.contains("--json") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(report), let json = String(data: data, encoding: .utf8) {
                print(json)
                return report.hasFailures ? 1 : 0
            }
            return 1
        }

        print("Licour System Doctor")
        print("====================")
        for check in report.checks {
            let icon: String
            switch check.status {
            case .pass: icon = "[OK]"
            case .warning: icon = "[AVISO]"
            case .fail: icon = "[FALHA]"
            }
            print("\(icon) \(check.title): \(check.summary)")
            if let remediation = check.remediation {
                print("     -> \(remediation)")
            }
        }
        return report.hasFailures ? 1 : 0
    }

    // MARK: - Recipes

    private static func runRecipes(args: [String]) -> Int32 {
        guard let sub = args.first else {
            printHelp()
            return 1
        }
        let subArgs = Array(args.dropFirst())
        switch sub {
        case "list":
            guard let dir = resolveRecipesDirectory(from: subArgs) else {
                fputs("Erro: diretório Recipes/ não encontrado. Use --path <dir>.\n", stderr)
                return 1
            }
            let store = RecipeStore(recipesDirectory: dir)
            do {
                let bottles = try store.loadBottleRecipes()
                let games = try store.loadGameRecipes()
                print("Receitas em \(dir.path)\n")
                print("Bottles (\(bottles.count)):")
                for recipe in bottles {
                    print("  - \(recipe.id) | \(recipe.name) [\(recipe.windowsVersion.rawValue), \(recipe.graphicsBackend.rawValue), \(recipe.syncMode.rawValue)]")
                }
                print("\nGames (\(games.count)):")
                for recipe in games {
                    let appIDText = recipe.steamAppID.map { "AppID \($0)" } ?? "sem AppID"
                    let overlayNote = recipe.disableSteamOverlay ? "overlay:disabled" : "overlay:default"
                    print("  - \(recipe.id) | \(recipe.name) (\(appIDText), \(overlayNote))")
                }
                return 0
            } catch {
                fputs("Erro ao carregar receitas: \(error.localizedDescription)\n", stderr)
                return 1
            }
        case "show":
            let positional = positionalArgs(in: subArgs, valueFlags: ["--path"])
            guard let id = positional.first else {
                fputs("Uso: licour recipes show <id> [--path <dir>]\n", stderr)
                return 1
            }
            guard let dir = resolveRecipesDirectory(from: subArgs) else {
                fputs("Erro: diretório Recipes/ não encontrado. Use --path <dir>.\n", stderr)
                return 1
            }
            let store = RecipeStore(recipesDirectory: dir)
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                if let bottle = try store.bottleRecipe(id: id) {
                    print(String(decoding: try encoder.encode(bottle), as: UTF8.self))
                    return 0
                }
                if let game = try store.gameRecipe(id: id) {
                    print(String(decoding: try encoder.encode(game), as: UTF8.self))
                    return 0
                }
                fputs("Receita '\(id)' não encontrada em \(dir.path).\n", stderr)
                return 1
            } catch {
                fputs("Erro: \(error.localizedDescription)\n", stderr)
                return 1
            }
        default:
            printHelp()
            return 1
        }
    }

    // MARK: - Steam

    private static func runSteam(args: [String]) async -> Int32 {
        guard let sub = args.first else {
            printHelp()
            return 1
        }
        let subArgs = Array(args.dropFirst())

        switch sub {
        case "parse-url":
            guard let rawURL = subArgs.first, let url = URL(string: rawURL) else {
                fputs("Uso: licour steam parse-url <steam://...>\n", stderr)
                return 1
            }
            do {
                let action = try SteamURLRouter.parse(url)
                let launchArgs = SteamURLRouter.steamLaunchArguments(for: action, originalURL: url)
                print("URL: \(url.absoluteString)")
                print("Ação: \(action)")
                print("Argumentos para steam.exe: \(launchArgs.joined(separator: " "))")
                return 0
            } catch {
                fputs("Erro: \(error.localizedDescription)\n", stderr)
                return 1
            }

        case "install":
            let recipesDir = resolveRecipesDirectory(from: subArgs)
            guard let dir = recipesDir else {
                fputs("Erro: diretório Recipes/ não encontrado. Use --path <recipes-dir>.\n", stderr)
                return 1
            }
            let engineManager = EngineManager()
            let bottleManager = BottleManager()
            let supervisor = WineProcessSupervisor()
            let recipeEngine = RecipeEngine(bottleManager: bottleManager, supervisor: supervisor)
            let useRosetta = !subArgs.contains("--no-rosetta")

            do {
                guard let steamRecipe = try RecipeStore(recipesDirectory: dir).bottleRecipe(id: "steam") else {
                    fputs("Erro: receita 'steam' não encontrada em \(dir.path).\n", stderr)
                    return 1
                }
                let selectedEngine: InstalledEngine?
                if let engineID = optionValue("--engine", in: subArgs) {
                    selectedEngine = try await engineManager.engine(id: engineID)
                } else {
                    selectedEngine = try await engineManager.listEngines().first
                }
                guard let engine = selectedEngine else {
                    fputs("Erro: nenhum engine instalado. Use `licour engine download` ou `licour engine import` primeiro.\n", stderr)
                    return 1
                }
                let customName = optionValue("--name", in: subArgs)
                let customDir = optionValue("--dir", in: subArgs).map { URL(fileURLWithPath: $0, isDirectory: true) }
                let localInstaller = optionValue("--installer", in: subArgs).map { URL(fileURLWithPath: $0, isDirectory: false) }

                let bottle = try await recipeEngine.provisionBottle(
                    from: steamRecipe,
                    bottleName: customName,
                    customDirectory: customDir,
                    engine: engine,
                    localInstallerURL: localInstaller,
                    useRosetta: useRosetta,
                    onStep: { step in
                        print("[steam-install] \(step.localizedDescription)")
                    }
                )
                print("Bottle Steam provisionada: \(bottle.name) (\(bottle.id.uuidString)) -> \(bottle.path.path)")
                return 0
            } catch {
                fputs("Erro ao provisionar Steam: \(error.localizedDescription)\n", stderr)
                return 1
            }

        case "games":
            let bottleManager = BottleManager()
            let libraryService = GameLibraryService()
            let recipeStore = resolveRecipesDirectory(from: subArgs).map { RecipeStore(recipesDirectory: $0) }
            do {
                let games: [InstalledGame]
                if let bottleQuery = optionValue("--bottle", in: subArgs) {
                    guard let bottle = try await bottleManager.bottle(idOrName: bottleQuery) else {
                        fputs("Bottle '\(bottleQuery)' não encontrada.\n", stderr)
                        return 1
                    }
                    games = try libraryService.scanGames(in: bottle, recipeStore: recipeStore)
                } else {
                    games = try await libraryService.scanAllGames(bottleManager: bottleManager, recipeStore: recipeStore)
                }

                if games.isEmpty {
                    print("Nenhum jogo Steam detectado.")
                    return 0
                }
                print("Jogos Steam detectados (\(games.count)):")
                for game in games {
                    let recipeTag = game.appliedRecipe.map { "receita:\($0.id)" } ?? "sem receita"
                    let overlayTag = game.isSteamOverlayDisabled ? "overlay:off" : "overlay:on"
                    let exeName = libraryService.resolvePrimaryExecutable(for: game)?.lastPathComponent ?? "-"
                    print("  - [\(game.manifest.appID)] \(game.manifest.name) | bottle: \(game.bottleName) | \(recipeTag) | \(overlayTag) | exe: \(exeName)")
                }
                return 0
            } catch {
                fputs("Erro ao escanear jogos Steam: \(error.localizedDescription)\n", stderr)
                return 1
            }

        case "launch":
            let pos = positionalArgs(in: subArgs, valueFlags: ["--bottle", "--path"])
            guard let appIDStr = pos.first, let appID = Int(appIDStr) else {
                fputs("Uso: licour steam launch <appid> [--bottle <id-or-name>] [--via-steam] [--direct-exe] [--path <recipes-dir>] [--no-rosetta]\n", stderr)
                return 1
            }
            let bottleManager = BottleManager()
            let engineManager = EngineManager()
            let supervisor = WineProcessSupervisor()
            let libraryService = GameLibraryService()
            let steamService = SteamIntegrationService(
                engineManager: engineManager,
                bottleManager: bottleManager,
                supervisor: supervisor
            )
            let recipeStore = resolveRecipesDirectory(from: subArgs).map { RecipeStore(recipesDirectory: $0) }
            let useRosetta = !subArgs.contains("--no-rosetta")
            let mode: GameLaunchMode
            if subArgs.contains("--via-steam") {
                mode = .viaSteamClient
            } else if subArgs.contains("--direct-exe") {
                mode = .directExecutablePreferred
            } else {
                mode = .smartSteamFirst
            }

            do {
                let candidates: [InstalledGame]
                if let bottleQuery = optionValue("--bottle", in: subArgs) {
                    guard let bottle = try await bottleManager.bottle(idOrName: bottleQuery) else {
                        fputs("Bottle '\(bottleQuery)' não encontrada.\n", stderr)
                        return 1
                    }
                    candidates = try libraryService.scanGames(in: bottle, recipeStore: recipeStore)
                } else {
                    candidates = try await libraryService.scanAllGames(bottleManager: bottleManager, recipeStore: recipeStore)
                }

                guard let game = candidates.first(where: { $0.manifest.appID == appID }) else {
                    fputs("Jogo AppID \(appID) não encontrado nas bottles acessíveis.\n", stderr)
                    return 1
                }

                let stream = await supervisor.logStream()
                let logTask = Task {
                    for await entry in stream {
                        print("[\(entry.stream.rawValue)] \(entry.message)")
                    }
                }

                let info = try await steamService.launchGame(
                    game,
                    mode: mode,
                    recipeStore: recipeStore,
                    useRosetta: useRosetta
                )
                print("Iniciado '\(game.manifest.name)' (PID \(info.pid)).")
                let exitCode = await supervisor.waitForExit(processID: info.id)
                logTask.cancel()
                return exitCode ?? 0
            } catch {
                fputs("Erro ao iniciar jogo: \(error.localizedDescription)\n", stderr)
                return 1
            }

        case "open-url":
            let pos = positionalArgs(in: subArgs, valueFlags: ["--bottle", "--path"])
            guard let rawURL = pos.first, let url = URL(string: rawURL) else {
                fputs("Uso: licour steam open-url <steam://...> [--bottle <id-or-name>] [--path <recipes-dir>] [--no-rosetta]\n", stderr)
                return 1
            }
            let bottleManager = BottleManager()
            let engineManager = EngineManager()
            let supervisor = WineProcessSupervisor()
            let steamService = SteamIntegrationService(
                engineManager: engineManager,
                bottleManager: bottleManager,
                supervisor: supervisor
            )
            let recipeStore = resolveRecipesDirectory(from: subArgs).map { RecipeStore(recipesDirectory: $0) }
            let useRosetta = !subArgs.contains("--no-rosetta")

            do {
                var preferredID: UUID?
                if let bottleQuery = optionValue("--bottle", in: subArgs) {
                    guard let bottle = try await bottleManager.bottle(idOrName: bottleQuery) else {
                        fputs("Bottle '\(bottleQuery)' não encontrada.\n", stderr)
                        return 1
                    }
                    preferredID = bottle.id
                }
                let result = try await steamService.dispatchSteamURL(
                    url,
                    preferredBottleID: preferredID,
                    recipeStore: recipeStore,
                    useRosetta: useRosetta
                )
                print("URL despachada para bottle '\(result.bottle.name)' (PID \(result.processInfo.pid)): \(result.launchedArguments.joined(separator: " "))")
                return 0
            } catch {
                fputs("Erro ao despachar URL steam://: \(error.localizedDescription)\n", stderr)
                return 1
            }

        case "add-library":
            let pos = positionalArgs(in: subArgs, valueFlags: [])
            guard pos.count >= 2 else {
                fputs("Uso: licour steam add-library <bottle-id-or-name> <external-steam-dir>\n", stderr)
                return 1
            }
            let bottleManager = BottleManager()
            let steamService = SteamIntegrationService(bottleManager: bottleManager)
            do {
                guard let bottle = try await bottleManager.bottle(idOrName: pos[0]) else {
                    fputs("Bottle '\(pos[0])' não encontrada.\n", stderr)
                    return 1
                }
                let externalURL = URL(fileURLWithPath: pos[1], isDirectory: true)
                try steamService.linkExternalSteamLibrary(externalURL, in: bottle)
                print("Biblioteca Steam vinculada à bottle '\(bottle.name)': \(externalURL.path)")
                return 0
            } catch {
                fputs("Erro ao vincular biblioteca Steam: \(error.localizedDescription)\n", stderr)
                return 1
            }

        default:
            printHelp()
            return 1
        }
    }

    // MARK: - Engines

    private static func runEngine(args: [String]) async -> Int32 {
        guard let sub = args.first else {
            printHelp()
            return 1
        }
        let subArgs = Array(args.dropFirst())
        let manager = EngineManager()

        do {
            switch sub {
            case "list":
                let engines = try await manager.listEngines()
                if engines.isEmpty {
                    print("Nenhum engine instalado no Licour.")
                    return 0
                }
                print("Engines instalados (\(engines.count)):")
                for eng in engines {
                    let dxmtTag = eng.supportsDXMT ? "DXMT:\(eng.dxmtVersion ?? "sim")" : "DXMT:não"
                    print("  - \(eng.id) | \(eng.name) (\(eng.version)) [\(eng.kind.rawValue), \(dxmtTag)] -> \(eng.wineBinaryURL.path)")
                }
                return 0

            case "catalog":
                guard let dir = resolveRecipesDirectory(from: subArgs) else {
                    fputs("Erro: diretório Recipes/ não encontrado. Use --path <recipes-dir>.\n", stderr)
                    return 1
                }
                let catalog = try EngineCatalogStore(recipesDirectory: dir).loadCatalog()
                print("Catálogo de Engines (\(catalog.entries.count)):")
                for entry in catalog.entries {
                    let repoText = entry.githubRepo ?? entry.downloadURL?.absoluteString ?? "-"
                    print("  - \(entry.id) | \(entry.name) [\(entry.category.rawValue)] -> \(repoText)")
                }
                return 0

            case "detect":
                let found = await manager.detectLocalEngines()
                if found.isEmpty {
                    print("Nenhum engine local (CrossOver / Sikarugir / Wineskin) detectado.")
                    return 0
                }
                print("Engines locais detectados (\(found.count)):")
                for eng in found {
                    print("  - \(eng.id) | \(eng.name) [DXMT:\(eng.supportsDXMT), D3DMetal:\(eng.supportsD3DMetal)] -> \(eng.wineBinaryURL.path)")
                }
                return 0

            case "import":
                let pos = positionalArgs(in: subArgs, valueFlags: ["--name", "--version", "--kind"])
                guard let sourcePath = pos.first, let name = optionValue("--name", in: subArgs) else {
                    fputs("Uso: licour engine import <archive-or-dir> --name <name> [--version <ver>] [--kind wineCX|wineUpstream|custom]\n", stderr)
                    return 1
                }
                let version = optionValue("--version", in: subArgs) ?? "custom"
                let kindRaw = optionValue("--kind", in: subArgs) ?? EngineKind.wineCX.rawValue
                let kind = EngineKind(rawValue: kindRaw) ?? .wineCX
                let installed = try await manager.importEngine(
                    from: URL(fileURLWithPath: sourcePath),
                    name: name,
                    version: version,
                    kind: kind
                )
                print("Engine importado: \(installed.id) -> \(installed.wineBinaryURL.path)")
                return 0

            case "install-dxmt":
                let pos = positionalArgs(in: subArgs, valueFlags: ["--engine", "--version"])
                guard let sourcePath = pos.first, let engineID = optionValue("--engine", in: subArgs) else {
                    fputs("Uso: licour engine install-dxmt <archive-or-dir> --engine <id> [--version <ver>]\n", stderr)
                    return 1
                }
                let version = optionValue("--version", in: subArgs) ?? "custom"
                let updated = try await manager.installDXMT(
                    from: URL(fileURLWithPath: sourcePath),
                    intoEngineID: engineID,
                    version: version
                )
                print("DXMT \(updated.dxmtVersion ?? version) instalado em \(updated.id).")
                return 0

            case "import-d3dmetal":
                let pos = positionalArgs(in: subArgs, valueFlags: [])
                guard let sourcePath = pos.first else {
                    fputs("Uso: licour engine import-d3dmetal <dir>\n", stderr)
                    return 1
                }
                let dest = try await manager.importD3DMetal(from: URL(fileURLWithPath: sourcePath))
                print("D3DMetal importado para: \(dest.path)")
                return 0

            case "download":
                let pos = positionalArgs(in: subArgs, valueFlags: ["--path", "--engine"])
                guard let catalogID = pos.first else {
                    fputs("Uso: licour engine download <catalog-id> [--engine <target-engine-id>] [--path <recipes-dir>]\n", stderr)
                    return 1
                }
                guard let dir = resolveRecipesDirectory(from: subArgs) else {
                    fputs("Erro: diretório Recipes/ não encontrado. Use --path <recipes-dir>.\n", stderr)
                    return 1
                }
                let store = EngineCatalogStore(recipesDirectory: dir)
                guard let entry = try store.entry(id: catalogID) else {
                    fputs("Entrada '\(catalogID)' não encontrada em engines-catalog.json.\n", stderr)
                    return 1
                }
                if entry.category == .dxmt {
                    guard let targetEngineID = optionValue("--engine", in: subArgs) else {
                        fputs("Erro: '\(catalogID)' é uma camada DXMT. Informe --engine <id> para instalar.\n", stderr)
                        return 1
                    }
                    let updated = try await manager.downloadAndInstallDXMT(
                        entry: entry,
                        intoEngineID: targetEngineID,
                        catalogStore: store
                    )
                    print("DXMT baixado e instalado no engine '\(updated.id)'.")
                    return 0
                }
                let installed = try await manager.downloadAndInstall(entry: entry, catalogStore: store)
                print("Engine baixado e instalado: \(installed.id) -> \(installed.wineBinaryURL.path)")
                return 0

            default:
                printHelp()
                return 1
            }
        } catch {
            fputs("Erro: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    // MARK: - Bottles

    private static func runBottle(args: [String]) async -> Int32 {
        guard let sub = args.first else {
            printHelp()
            return 1
        }
        let subArgs = Array(args.dropFirst())
        let manager = BottleManager()

        do {
            switch sub {
            case "list":
                let statuses = try await manager.listBottleStatuses()
                if statuses.isEmpty {
                    print("Nenhuma bottle criada.")
                    return 0
                }
                print("Bottles (\(statuses.count)):")
                for status in statuses {
                    let b = status.bottle
                    let diskTag = status.isAccessibleOnDisk ? "OK" : "OFFLINE"
                    let extTag = b.isExternalLocation ? "externa" : "padrão"
                    print("  - \(b.name) (\(b.id.uuidString)) [\(diskTag), \(extTag), \(b.configuration.graphicsBackend.rawValue), \(b.configuration.syncMode.rawValue)] -> \(b.path.path)")
                }
                return 0

            case "create":
                let pos = positionalArgs(in: subArgs, valueFlags: ["--recipe", "--engine", "--dir", "--path"])
                guard let name = pos.first else {
                    fputs("Uso: licour bottle create <name> [--recipe <id>] [--engine <id>] [--dir <custom-path>]\n", stderr)
                    return 1
                }
                var recipe: BottleRecipe?
                if let recipeID = optionValue("--recipe", in: subArgs) {
                    guard let dir = resolveRecipesDirectory(from: subArgs) else {
                        fputs("Erro: diretório Recipes/ não encontrado para carregar receita '\(recipeID)'.\n", stderr)
                        return 1
                    }
                    recipe = try RecipeStore(recipesDirectory: dir).bottleRecipe(id: recipeID)
                    if recipe == nil {
                        fputs("Erro: receita '\(recipeID)' não encontrada.\n", stderr)
                        return 1
                    }
                }
                let customDir = optionValue("--dir", in: subArgs).map { URL(fileURLWithPath: $0, isDirectory: true) }
                let engineID = optionValue("--engine", in: subArgs)
                let bottle = try await manager.createBottle(
                    name: name,
                    customDirectory: customDir,
                    recipe: recipe,
                    engineID: engineID
                )
                print("Bottle criada: \(bottle.name) (\(bottle.id.uuidString)) -> \(bottle.path.path)")
                return 0

            case "show":
                let pos = positionalArgs(in: subArgs, valueFlags: [])
                guard let idOrName = pos.first else {
                    fputs("Uso: licour bottle show <id-or-name>\n", stderr)
                    return 1
                }
                guard let bottle = try await manager.bottle(idOrName: idOrName) else {
                    fputs("Bottle '\(idOrName)' não encontrada.\n", stderr)
                    return 1
                }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                print(String(decoding: try encoder.encode(bottle), as: UTF8.self))
                return 0

            case "set-engine":
                let pos = positionalArgs(in: subArgs, valueFlags: [])
                guard pos.count >= 2 else {
                    fputs("Uso: licour bottle set-engine <bottle-id-or-name> <engine-id>\n", stderr)
                    return 1
                }
                let bottleQuery = pos[0]
                let engineID = pos[1]
                guard var bottle = try await manager.bottle(idOrName: bottleQuery) else {
                    fputs("Bottle '\(bottleQuery)' não encontrada.\n", stderr)
                    return 1
                }
                let engineManager = EngineManager()
                guard let engine = try await engineManager.engine(id: engineID) else {
                    fputs("Engine '\(engineID)' não encontrado.\n", stderr)
                    return 1
                }
                bottle.configuration.engineID = engine.id
                let updated = try await manager.updateBottle(bottle)
                print("Engine da bottle '\(updated.name)' atualizado para '\(engine.name)' (\(engine.id)).")
                return 0

            case "delete":
                let pos = positionalArgs(in: subArgs, valueFlags: [])
                guard let idOrName = pos.first else {
                    fputs("Uso: licour bottle delete <id-or-name> [--delete-files]\n", stderr)
                    return 1
                }
                guard let bottle = try await manager.bottle(idOrName: idOrName) else {
                    fputs("Bottle '\(idOrName)' não encontrada.\n", stderr)
                    return 1
                }
                let removeFiles = subArgs.contains("--delete-files")
                try await manager.deleteBottle(id: bottle.id, removeFiles: removeFiles)
                print("Bottle '\(bottle.name)' removida (arquivos removidos: \(removeFiles)).")
                return 0

            default:
                printHelp()
                return 1
            }
        } catch {
            fputs("Erro: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    // MARK: - Launch

    private static func runLaunch(args: [String]) async -> Int32 {
        let separatorIdx = args.firstIndex(of: "--")
        let headArgs = separatorIdx.map { Array(args[..<$0]) } ?? args
        let trailingArgs = separatorIdx.map { Array(args[($0 + 1)...]) } ?? []

        let pos = positionalArgs(in: headArgs, valueFlags: ["--game-appid", "--path", "--engine"])
        guard pos.count >= 2 else {
            fputs("Uso: licour launch <bottle-id-or-name> <executable> [--game-appid <appid>] [--engine <id>] [--no-rosetta] [-- <args...>]\n", stderr)
            return 1
        }

        let bottleQuery = pos[0]
        let executable = pos[1]
        let useRosetta = !headArgs.contains("--no-rosetta")

        let bottleManager = BottleManager()
        let engineManager = EngineManager()
        let supervisor = WineProcessSupervisor()

        do {
            guard let bottle = try await bottleManager.bottle(idOrName: bottleQuery) else {
                fputs("Bottle '\(bottleQuery)' não encontrada.\n", stderr)
                return 1
            }

            let engineID = optionValue("--engine", in: headArgs) ?? bottle.configuration.engineID
            let selectedEngine: InstalledEngine?
            if let engineID {
                selectedEngine = try await engineManager.engine(id: engineID)
            } else {
                selectedEngine = try await engineManager.listEngines().first
            }

            guard let engine = selectedEngine else {
                fputs("Nenhum engine instalado/selecionado para a bottle '\(bottle.name)'.\n", stderr)
                return 1
            }

            var gameRecipe: GameRecipe?
            if let appIDText = optionValue("--game-appid", in: headArgs), let appID = Int(appIDText) {
                if let dir = resolveRecipesDirectory(from: headArgs) {
                    gameRecipe = try RecipeStore(recipesDirectory: dir).gameRecipe(forSteamAppID: appID)
                }
            }

            let d3dmetalURL = await engineManager.installedD3DMetalURL()
            let request = LaunchRequest(
                bottle: bottle,
                engine: engine,
                executable: executable,
                arguments: trailingArgs,
                gameRecipe: gameRecipe,
                useRosetta: useRosetta,
                d3dmetalLayerURL: d3dmetalURL
            )

            let stream = await supervisor.logStream()
            let logTask = Task {
                for await entry in stream {
                    print("[\(entry.stream.rawValue)] \(entry.message)")
                }
            }

            let result = try await supervisor.launchAndWait(request)
            logTask.cancel()
            return result.exitCode ?? 0
        } catch {
            fputs("Erro ao executar: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }
}
