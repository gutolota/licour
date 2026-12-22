import Foundation
import LicourCore

private let licourVersion = "0.3.2"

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
            return await runDoctor(args: rest)
        case "recipes":
            return runRecipes(args: rest)
        case "steam":
            return await runSteam(args: rest)
        case "engine":
            return await runEngine(args: rest)
        case "bottle":
            return await runBottle(args: rest)
        case "aot":
            return await runAOT(args: rest)
        case "launch":
            return await runLaunch(args: rest)
        default:
            fputs("Unknown command: \(command)\n", stderr)
            printHelp()
            return 1
        }
    }

    // MARK: - Help & Parsing Helpers

    private static func printHelp() {
        print("""
        Licour CLI v\(licourVersion)

        Usage:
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
          licour engine import-d3dmetal <gptk-dmg-or-dir>   # Apple Game Porting Toolkit you downloaded yourself
          licour engine import-runtime <runtime-dir>         # extracted folder containing RUNTIME.json, not an archive
          licour engine runtime
          licour engine download <catalog-id> [--engine <target-engine-id>] [--path <recipes-dir>]

          licour bottle list
          licour bottle create <name> [--recipe <id>] [--engine <id>] [--dir <custom-path>]
          licour bottle show <id-or-name>
          licour bottle set-engine <bottle-id-or-name> <engine-id>
          licour bottle set-live-aot <bottle-id-or-name> on|off
          licour bottle reuse <source-bottle> <target-bottle>
          licour bottle delete <id-or-name>   # remove from index only

          licour aot status
          licour aot cache list
          licour aot cache clear [--module <name>]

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

    private static func runDoctor(args: [String]) async -> Int32 {
        let engines = (try? await EngineManager().listEngines()) ?? []
        let report = SystemDoctor().run(engines: engines, paths: LicourPaths())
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
            case .warning: icon = "[WARN]"
            case .fail: icon = "[FAIL]"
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
                fputs("Error: Recipes/ directory not found. Use --path <dir>.\n", stderr)
                return 1
            }
            let store = RecipeStore(recipesDirectory: dir)
            do {
                let bottles = try store.loadBottleRecipes()
                let games = try store.loadGameRecipes()
                print("Recipes in \(dir.path)\n")
                print("Bottles (\(bottles.count)):")
                for recipe in bottles {
                    print("  - \(recipe.id) | \(recipe.name) [\(recipe.windowsVersion.rawValue), \(recipe.graphicsBackend.rawValue), \(recipe.syncMode.rawValue)]")
                }
                print("\nGames (\(games.count)):")
                for recipe in games {
                    let appIDText = recipe.steamAppID.map { "AppID \($0)" } ?? "no AppID"
                    let overlayNote = recipe.disableSteamOverlay ? "overlay:disabled" : "overlay:default"
                    print("  - \(recipe.id) | \(recipe.name) (\(appIDText), \(overlayNote))")
                }
                return 0
            } catch {
                fputs("Error loading recipes: \(error.localizedDescription)\n", stderr)
                return 1
            }
        case "show":
            let positional = positionalArgs(in: subArgs, valueFlags: ["--path"])
            guard let id = positional.first else {
                fputs("Usage: licour recipes show <id> [--path <dir>]\n", stderr)
                return 1
            }
            guard let dir = resolveRecipesDirectory(from: subArgs) else {
                fputs("Error: Recipes/ directory not found. Use --path <dir>.\n", stderr)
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
                fputs("Recipe '\(id)' not found in \(dir.path).\n", stderr)
                return 1
            } catch {
                fputs("Error: \(error.localizedDescription)\n", stderr)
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
                fputs("Usage: licour steam parse-url <steam://...>\n", stderr)
                return 1
            }
            do {
                let action = try SteamURLRouter.parse(url)
                let launchArgs = SteamURLRouter.steamLaunchArguments(for: action, originalURL: url)
                print("URL: \(url.absoluteString)")
                print("Action: \(action)")
                print("Arguments for steam.exe: \(launchArgs.joined(separator: " "))")
                return 0
            } catch {
                fputs("Error: \(error.localizedDescription)\n", stderr)
                return 1
            }

        case "install":
            let recipesDir = resolveRecipesDirectory(from: subArgs)
            guard let dir = recipesDir else {
                fputs("Error: Recipes/ directory not found. Use --path <recipes-dir>.\n", stderr)
                return 1
            }
            let engineManager = EngineManager()
            let bottleManager = BottleManager()
            let supervisor = WineProcessSupervisor()
            let recipeEngine = RecipeEngine(bottleManager: bottleManager, supervisor: supervisor)
            let useRosetta = !subArgs.contains("--no-rosetta")

            do {
                guard let steamRecipe = try RecipeStore(recipesDirectory: dir).bottleRecipe(id: "steam") else {
                    fputs("Error: recipe 'steam' not found in \(dir.path).\n", stderr)
                    return 1
                }
                guard let engine = try await engineManager.engineForNewBottle(id: optionValue("--engine", in: subArgs)) else {
                    fputs("Error: no engine installed. Run `licour engine download` or `licour engine import` first.\n", stderr)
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
                print("Steam bottle provisioned: \(bottle.name) (\(bottle.id.uuidString)) -> \(bottle.path.path)")
                return 0
            } catch {
                fputs("Error provisioning Steam: \(error.localizedDescription)\n", stderr)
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
                        fputs("Bottle '\(bottleQuery)' not found.\n", stderr)
                        return 1
                    }
                    games = try libraryService.scanGames(in: bottle, recipeStore: recipeStore)
                } else {
                    games = try await libraryService.scanAllGames(bottleManager: bottleManager, recipeStore: recipeStore)
                }

                if games.isEmpty {
                    print("No Steam games detected.")
                    return 0
                }
                print("Detected Steam games (\(games.count)):")
                for game in games {
                    let recipeTag = game.appliedRecipe.map { "recipe:\($0.id)" } ?? "no recipe"
                    let overlayTag = game.isSteamOverlayDisabled ? "overlay:off" : "overlay:on"
                    let exeName = libraryService.resolvePrimaryExecutable(for: game)?.lastPathComponent ?? "-"
                    print("  - [\(game.manifest.appID)] \(game.manifest.name) | bottle: \(game.bottleName) | \(recipeTag) | \(overlayTag) | exe: \(exeName)")
                }
                return 0
            } catch {
                fputs("Error scanning Steam games: \(error.localizedDescription)\n", stderr)
                return 1
            }

        case "launch":
            let pos = positionalArgs(in: subArgs, valueFlags: ["--bottle", "--path"])
            guard let appIDStr = pos.first, let appID = Int(appIDStr) else {
                fputs("Usage: licour steam launch <appid> [--bottle <id-or-name>] [--via-steam] [--direct-exe] [--path <recipes-dir>] [--no-rosetta]\n", stderr)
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
                        fputs("Bottle '\(bottleQuery)' not found.\n", stderr)
                        return 1
                    }
                    candidates = try libraryService.scanGames(in: bottle, recipeStore: recipeStore)
                } else {
                    candidates = try await libraryService.scanAllGames(bottleManager: bottleManager, recipeStore: recipeStore)
                }

                guard let game = candidates.first(where: { $0.manifest.appID == appID }) else {
                    fputs("Game AppID \(appID) not found in accessible bottles.\n", stderr)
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
                print("Started '\(game.manifest.name)' (PID \(info.pid)).")
                let exitCode = await supervisor.waitForExit(processID: info.id)
                logTask.cancel()
                return exitCode ?? 0
            } catch {
                fputs("Error launching game: \(error.localizedDescription)\n", stderr)
                return 1
            }

        case "open-url":
            let pos = positionalArgs(in: subArgs, valueFlags: ["--bottle", "--path"])
            guard let rawURL = pos.first, let url = URL(string: rawURL) else {
                fputs("Usage: licour steam open-url <steam://...> [--bottle <id-or-name>] [--path <recipes-dir>] [--no-rosetta]\n", stderr)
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
                        fputs("Bottle '\(bottleQuery)' not found.\n", stderr)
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
                print("URL dispatched to bottle '\(result.bottle.name)' (PID \(result.processInfo.pid)): \(result.launchedArguments.joined(separator: " "))")
                return 0
            } catch {
                fputs("Error dispatching steam:// URL: \(error.localizedDescription)\n", stderr)
                return 1
            }

        case "add-library":
            let pos = positionalArgs(in: subArgs, valueFlags: [])
            guard pos.count >= 2 else {
                fputs("Usage: licour steam add-library <bottle-id-or-name> <external-steam-dir>\n", stderr)
                return 1
            }
            let bottleManager = BottleManager()
            let steamService = SteamIntegrationService(bottleManager: bottleManager)
            do {
                guard let bottle = try await bottleManager.bottle(idOrName: pos[0]) else {
                    fputs("Bottle '\(pos[0])' not found.\n", stderr)
                    return 1
                }
                let externalURL = URL(fileURLWithPath: pos[1], isDirectory: true)
                try steamService.linkExternalSteamLibrary(externalURL, in: bottle)
                print("Steam library linked to bottle '\(bottle.name)': \(externalURL.path)")
                return 0
            } catch {
                fputs("Error linking Steam library: \(error.localizedDescription)\n", stderr)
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
                    print("No engines installed in Licour.")
                    return 0
                }
                print("Installed engines (\(engines.count)):")
                for eng in engines {
                    let dxmtTag = eng.supportsDXMT ? "DXMT:\(eng.dxmtVersion ?? "yes")" : "DXMT:no"
                    print("  - \(eng.id) | \(eng.name) (\(eng.version)) [\(eng.effectiveArchitecture.rawValue), \(eng.kind.rawValue), \(dxmtTag)] -> \(eng.wineBinaryURL.path)")
                }
                return 0

            case "catalog":
                guard let dir = resolveRecipesDirectory(from: subArgs) else {
                    fputs("Error: Recipes/ directory not found. Use --path <recipes-dir>.\n", stderr)
                    return 1
                }
                let catalog = try EngineCatalogStore(recipesDirectory: dir).loadCatalog()
                print("Engine catalog (\(catalog.entries.count)):")
                for entry in catalog.entries {
                    let repoText = entry.githubRepo ?? entry.downloadURL?.absoluteString ?? "-"
                    let licenseText = entry.license.map { ", licence \($0)" } ?? ""
                    print("  - \(entry.id) | \(entry.name) [\(entry.category.rawValue)\(licenseText)] -> \(repoText)")
                }
                return 0

            case "detect":
                let found = await manager.detectLocalEngines()
                if found.isEmpty {
                    print("No local engines (CrossOver / Sikarugir / Wineskin) detected.")
                    return 0
                }
                print("Detected local engines (\(found.count)):")
                for eng in found {
                    print("  - \(eng.id) | \(eng.name) [DXMT:\(eng.supportsDXMT), D3DMetal:\(eng.supportsD3DMetal)] -> \(eng.wineBinaryURL.path)")
                }
                return 0

            case "import":
                let pos = positionalArgs(in: subArgs, valueFlags: ["--name", "--version", "--kind"])
                guard let sourcePath = pos.first, let name = optionValue("--name", in: subArgs) else {
                    fputs("Usage: licour engine import <archive-or-dir> --name <name> [--version <ver>] [--kind wineCX|wineUpstream|custom]\n", stderr)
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
                print("Engine imported: \(installed.id) -> \(installed.wineBinaryURL.path)")
                return 0

            case "install-dxmt":
                let pos = positionalArgs(in: subArgs, valueFlags: ["--engine", "--version"])
                guard let sourcePath = pos.first, let engineID = optionValue("--engine", in: subArgs) else {
                    fputs("Usage: licour engine install-dxmt <archive-or-dir> --engine <id> [--version <ver>]\n", stderr)
                    return 1
                }
                let version = optionValue("--version", in: subArgs) ?? "custom"
                let updated = try await manager.installDXMT(
                    from: URL(fileURLWithPath: sourcePath),
                    intoEngineID: engineID,
                    version: version
                )
                print("DXMT \(updated.dxmtVersion ?? version) installed into \(updated.id).")
                return 0

            case "import-d3dmetal":
                let pos = positionalArgs(in: subArgs, valueFlags: [])
                guard let sourcePath = pos.first else {
                    fputs("""
                    Usage: licour engine import-d3dmetal <gptk-dmg-or-dir>
                    Download Apple's Game Porting Toolkit yourself from https://developer.apple.com/games/game-porting-toolkit/
                    (accepting Apple's licence there), then pass the .dmg, its mounted volume or an extracted folder.

                    """, stderr)
                    return 1
                }
                print("D3DMetal is Apple software under Apple's licence (non-commercial redistribution only); Licour copies it from your file and never downloads it.")
                let dest = try await manager.importD3DMetal(from: URL(fileURLWithPath: sourcePath))
                print("D3DMetal imported to: \(dest.path)")
                return 0

            case "import-runtime":
                let pos = positionalArgs(in: subArgs, valueFlags: [])
                guard let sourcePath = pos.first else {
                    fputs("Usage: licour engine import-runtime <runtime-dir>  (extract first; select the folder containing RUNTIME.json)\n", stderr)
                    return 1
                }
                let runtime = try await manager.importRuntime(from: URL(fileURLWithPath: sourcePath))
                print("Licour runtime \(runtime.manifest.version) (\(runtime.manifest.architecture)) installed to: \(runtime.directory.path)")
                for component in runtime.manifest.components {
                    print("  \(component.name) \(component.version)  \(component.license)  \(component.url)")
                }
                return 0

            case "runtime":
                guard let runtime = await manager.installedRuntime() else {
                    print("No Licour runtime installed. Extract a trusted runtime or build it with scripts/build-runtime.sh, then run: licour engine import-runtime <runtime-dir>")
                    return 1
                }
                print("Licour runtime \(runtime.manifest.version) (\(runtime.manifest.architecture)) at \(runtime.directory.path)")
                for component in runtime.manifest.components {
                    print("  \(component.name) \(component.version)  \(component.license)  sha256 \(component.sha256)")
                }
                return 0

            case "download":
                let pos = positionalArgs(in: subArgs, valueFlags: ["--path", "--engine"])
                guard let catalogID = pos.first else {
                    fputs("Usage: licour engine download <catalog-id> [--engine <target-engine-id>] [--path <recipes-dir>]\n", stderr)
                    return 1
                }
                guard let dir = resolveRecipesDirectory(from: subArgs) else {
                    fputs("Error: Recipes/ directory not found. Use --path <recipes-dir>.\n", stderr)
                    return 1
                }
                let store = EngineCatalogStore(recipesDirectory: dir)
                guard let entry = try store.entry(id: catalogID) else {
                    fputs("Entry '\(catalogID)' not found in engines-catalog.json.\n", stderr)
                    return 1
                }
                if entry.category == .dxmt {
                    guard let targetEngineID = optionValue("--engine", in: subArgs) else {
                        fputs("Error: '\(catalogID)' is a DXMT layer. Pass --engine <id> to install it.\n", stderr)
                        return 1
                    }
                    let updated = try await manager.downloadAndInstallDXMT(
                        entry: entry,
                        intoEngineID: targetEngineID,
                        catalogStore: store
                    )
                    print("DXMT downloaded and installed into engine '\(updated.id)'.")
                    return 0
                }
                if let notice = entry.licenseNotice {
                    // Credit the authors and state the licence before anything is downloaded.
                    print(notice)
                    print("")
                }
                let installed = try await manager.downloadAndInstall(entry: entry, catalogStore: store)
                print("Engine downloaded and installed: \(installed.id) -> \(installed.wineBinaryURL.path)")
                return 0

            default:
                printHelp()
                return 1
            }
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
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
                    print("No bottles created.")
                    return 0
                }
                print("Bottles (\(statuses.count)):")
                for status in statuses {
                    let b = status.bottle
                    let diskTag = status.isAccessibleOnDisk ? "OK" : "OFFLINE"
                    let extTag = b.isExternalLocation ? "external" : "default"
                    print("  - \(b.name) (\(b.id.uuidString)) [\(diskTag), \(extTag), \(b.configuration.graphicsBackend.rawValue), \(b.configuration.syncMode.rawValue)] -> \(b.path.path)")
                }
                return 0

            case "create":
                let pos = positionalArgs(in: subArgs, valueFlags: ["--recipe", "--engine", "--dir", "--path", "--from"])
                guard let name = pos.first else {
                    fputs("Usage: licour bottle create <name> [--recipe <id>] [--engine <id>] [--dir <custom-path>] [--from <base-bottle>]\n", stderr)
                    return 1
                }
                var recipe: BottleRecipe?
                if let recipeID = optionValue("--recipe", in: subArgs) {
                    guard let dir = resolveRecipesDirectory(from: subArgs) else {
                        fputs("Error: Recipes/ directory not found to load recipe '\(recipeID)'.\n", stderr)
                        return 1
                    }
                    recipe = try RecipeStore(recipesDirectory: dir).bottleRecipe(id: recipeID)
                    if recipe == nil {
                        fputs("Erro: receita '\(recipeID)' not found.\n", stderr)
                        return 1
                    }
                }
                let customDir = optionValue("--dir", in: subArgs).map { URL(fileURLWithPath: $0, isDirectory: true) }
                let resolvedEngine = try await EngineManager().engineForNewBottle(id: optionValue("--engine", in: subArgs))
                var bottle = try await manager.createBottle(
                    name: name,
                    customDirectory: customDir,
                    recipe: recipe,
                    engineID: resolvedEngine?.id
                )
                if let resolvedEngine {
                    bottle.configuration.engineArchitecture = resolvedEngine.effectiveArchitecture
                    bottle = try await manager.updateBottle(bottle)
                }
                if let baseQuery = optionValue("--from", in: subArgs) {
                    guard let baseBottle = try await manager.bottle(idOrName: baseQuery) else {
                        fputs("Base bottle '\(baseQuery)' not found.\n", stderr)
                        return 1
                    }
                    let report = try BottleAssetReuseService().reuseAssets(from: baseBottle, to: bottle)
                    print("Bottle created: \(bottle.name) (\(bottle.id.uuidString)) -> \(bottle.path.path)")
                    print("Layered from '\(baseBottle.name)' via APFS CoW: \(report.summary)")
                    return 0
                }
                print("Bottle created: \(bottle.name) (\(bottle.id.uuidString)) -> \(bottle.path.path)")
                return 0

            case "show":
                let pos = positionalArgs(in: subArgs, valueFlags: [])
                guard let idOrName = pos.first else {
                    fputs("Usage: licour bottle show <id-or-name>\n", stderr)
                    return 1
                }
                guard let bottle = try await manager.bottle(idOrName: idOrName) else {
                    fputs("Bottle '\(idOrName)' not found.\n", stderr)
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
                    fputs("Usage: licour bottle set-engine <bottle-id-or-name> <engine-id>\n", stderr)
                    return 1
                }
                let bottleQuery = pos[0]
                let engineID = pos[1]
                guard var bottle = try await manager.bottle(idOrName: bottleQuery) else {
                    fputs("Bottle '\(bottleQuery)' not found.\n", stderr)
                    return 1
                }
                let engineManager = EngineManager()
                guard let engine = try await engineManager.engine(id: engineID) else {
                    fputs("Engine '\(engineID)' not found.\n", stderr)
                    return 1
                }
                bottle.configuration.engineID = engine.id
                let updated = try await manager.updateBottle(bottle)
                print("Engine for bottle '\(updated.name)' updated to '\(engine.name)' (\(engine.id)).")
                return 0

            case "delete":
                let pos = positionalArgs(in: subArgs, valueFlags: [])
                guard let idOrName = pos.first else {
                    fputs("Usage: licour bottle delete <id-or-name>\n", stderr)
                    return 1
                }
                guard let bottle = try await manager.bottle(idOrName: idOrName) else {
                    fputs("Bottle '\(idOrName)' not found.\n", stderr)
                    return 1
                }
                guard subArgs.count == 2 else {
                    fputs("The CLI only removes bottles from the index. Use Move Bottle to Trash in Licour to move the files.\n", stderr)
                    return 1
                }
                try await manager.unregisterBottle(id: bottle.id)
                print("Bottle '\(bottle.name)' removed from the index. Files were kept.")
                return 0

            case "set-live-aot":
                let pos = positionalArgs(in: Array(subArgs.dropFirst()), valueFlags: [])
                guard pos.count >= 2 else {
                    fputs("Usage: licour bottle set-live-aot <bottle-id-or-name> on|off\n", stderr)
                    return 1
                }
                guard var bottle = try await manager.bottle(idOrName: pos[0]) else {
                    fputs("Bottle '\(pos[0])' not found.\n", stderr)
                    return 1
                }
                let flag = pos[1].lowercased()
                guard flag == "on" || flag == "off" || flag == "true" || flag == "false" else {
                    fputs("Expected 'on' or 'off', got '\(pos[1])'.\n", stderr)
                    return 1
                }
                bottle.configuration.liveAOTEnabled = (flag == "on" || flag == "true")
                try await manager.updateBottle(bottle)
                print("Bottle '\(bottle.name)' Live AOT Recompiler: \(bottle.configuration.liveAOTEnabled ? "ON" : "OFF")")
                return 0

            case "reuse":
                let pos = positionalArgs(in: Array(subArgs.dropFirst()), valueFlags: [])
                guard pos.count >= 2 else {
                    fputs("Usage: licour bottle reuse <source-bottle> <target-bottle>\n", stderr)
                    return 1
                }
                guard let src = try await manager.bottle(idOrName: pos[0]) else {
                    fputs("Source bottle '\(pos[0])' not found.\n", stderr)
                    return 1
                }
                guard let dst = try await manager.bottle(idOrName: pos[1]) else {
                    fputs("Target bottle '\(pos[1])' not found.\n", stderr)
                    return 1
                }
                let report = try BottleAssetReuseService().reuseAssets(from: src, to: dst)
                print("Reused from '\(src.name)' -> '\(dst.name)': steam=\(report.steamCloned), appData=\(report.appDataItemsCloned.count), apfs=\(report.usedAPFSClone)")
                return 0

            default:
                printHelp()
                return 1
            }
        } catch {
            fputs("Error: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }

    // MARK: - Live AOT

    private static func runAOT(args: [String]) async -> Int32 {
        let sub = args.first ?? "status"
        let paths = LicourPaths()
        let aot = LiveAOTSupervisor(paths: paths)
        let bottles = BottleManager(paths: paths)
        switch sub {
        case "status":
            let tc = aot.resolvedToolchain()
            print("Live AOT Toolchain: \(tc != nil ? tc!.daemonScriptURL.path : "not found")")
            print("Cache Directory:    \(paths.aotCacheDirectory.path)")
            if let list = try? await bottles.listBottles() {
                for b in list where b.configuration.liveAOTEnabled {
                    let st = aot.status(for: b.id)
                    let stateText = st.map { "\($0.state), \($0.sessions.count) active session(s)" } ?? "idle"
                    print("  Bottle '\(b.name)' [Live AOT ON]: \(stateText)")
                    for s in st?.sessions ?? [] {
                        print("    - \(s.module) (PID \(s.macPID)): \(s.activeFunctions) native fns, \(s.loadedShards) shards [\(s.state)]")
                    }
                }
            }
            let entries = aot.listCacheEntries()
            print("Cached Modules: \(entries.count)")
            for e in entries {
                print("  - \(e.moduleName) (\(e.peSHA16)): \(e.compiledFunctions) fns, \(e.quarantinedFunctions) quarantined, base=\(e.baseDLLExists ? "ready" : "pending")")
            }
            return 0

        case "cache":
            let action = args.dropFirst().first ?? "list"
            switch action {
            case "list":
                let entries = aot.listCacheEntries()
                if entries.isEmpty {
                    print("No Live AOT cached modules.")
                } else {
                    for e in entries {
                        print("\(e.moduleName)\t\(e.peSHA16)\tfns=\(e.compiledFunctions)\tquarantined=\(e.quarantinedFunctions)\tbase=\(e.baseDLLExists)")
                    }
                }
                return 0
            case "clear":
                let module = optionValue("--module", in: Array(args.dropFirst(2)))
                do {
                    let removed = try aot.clearCache(module: module)
                    print("Cleared \(removed) Live AOT cache item(s).")
                    return 0
                } catch {
                    fputs("Error clearing AOT cache: \(error.localizedDescription)\n", stderr)
                    return 1
                }
            default:
                fputs("Usage: licour aot cache list | clear [--module <name>]\n", stderr)
                return 1
            }

        case "profiles":
            let service = CommunityAOTProfileService(paths: paths)
            let profiles = service.listLocalProfiles()
            let uploadText = service.configuration.isRemoteActive ? "enabled" : "disabled (local profiles only)"
            print("Community AOT Telemetry Upload: \(uploadText)")
            print("Local Profiles (\(profiles.count)): \(paths.aotProfilesDirectory.path)")
            for p in profiles {
                print("  - \(p.moduleName) (\(p.peSHA16)): \(p.hotRVAs.count) hot RVAs, \(p.quarantinedRVAs.count) quarantined [lifter \(p.lifterVersion)]")
            }
            return 0

        case "export-profile":
            let pos = positionalArgs(in: Array(args.dropFirst()), valueFlags: [])
            guard pos.count >= 2 else {
                fputs("Usage: licour aot export-profile <module-or-sha> <out.licourprofile.json>\n", stderr)
                return 1
            }
            let service = CommunityAOTProfileService(paths: paths)
            do {
                let outURL = URL(fileURLWithPath: pos[1])
                let prof = try service.exportProfile(forModuleOrSHA: pos[0], to: outURL)
                print("Exported anonymous profile for '\(prof.moduleName)' (\(prof.peSHA16)): \(prof.hotRVAs.count) hot RVAs, \(prof.quarantinedRVAs.count) quarantined -> \(outURL.path)")
                return 0
            } catch {
                fputs("Error exporting profile: \(error.localizedDescription)\n", stderr)
                return 1
            }

        case "import-profile":
            let pos = positionalArgs(in: Array(args.dropFirst()), valueFlags: [])
            guard let src = pos.first else {
                fputs("Usage: licour aot import-profile <file.licourprofile.json>\n", stderr)
                return 1
            }
            let service = CommunityAOTProfileService(paths: paths)
            do {
                let prof = try service.importProfile(from: URL(fileURLWithPath: src))
                print("Imported community profile for '\(prof.moduleName)' (\(prof.peSHA16)): \(prof.hotRVAs.count) hot RVAs, \(prof.quarantinedRVAs.count) quarantined.")
                return 0
            } catch {
                fputs("Error importing profile: \(error.localizedDescription)\n", stderr)
                return 1
            }

        case "sync-profiles":
            let service = CommunityAOTProfileService(paths: paths)
            do {
                let synced = try await service.syncCommunityProfiles()
                print("Synced \(synced.count) community AOT profile(s) from \(service.configuration.profilesBaseURL.absoluteString):")
                for p in synced {
                    print("  - \(p.moduleName) (\(p.peSHA16)): \(p.hotRVAs.count) hot RVAs, \(p.quarantinedRVAs.count) quarantined")
                }
                return 0
            } catch {
                fputs("Error syncing community profiles: \(error.localizedDescription)\n", stderr)
                return 1
            }

        default:
            fputs("Usage: licour aot status | cache list | cache clear [--module <name>] | profiles | sync-profiles | export-profile <module> <out> | import-profile <file>\n", stderr)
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
            fputs("Usage: licour launch <bottle-id-or-name> <executable> [--game-appid <appid>] [--engine <id>] [--no-rosetta] [-- <args...>]\n", stderr)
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
                fputs("Bottle '\(bottleQuery)' not found.\n", stderr)
                return 1
            }

            let engine = try await engineManager.launchEngine(for: bottle, overrideID: optionValue("--engine", in: headArgs))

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
            fputs("Error running: \(error.localizedDescription)\n", stderr)
            return 1
        }
    }
}
