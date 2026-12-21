import Foundation
import Testing
@testable import LicourCore

@Suite
struct SteamIntegrationTests {
    private func repoRecipesDirectory() throws -> URL {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let found = RecipeStore.defaultRecipesDirectory(startingFrom: testFileURL.deletingLastPathComponent())
        return try #require(found, "Expected to locate repository Recipes/ directory")
    }

    /// Writes a fake D3DMetal renderer tree (framework + Wine DXGI/D3D12 modules) under `renderer`.
    static func writeFakeD3DMetalRenderer(at renderer: URL) throws {
        let fm = FileManager.default
        for path in ["external/D3DMetal.framework/D3DMetal", "external/libd3dshared.dylib", "License.rtf",
                     "wine/x86_64-unix/dxgi.so", "wine/x86_64-unix/d3d12.so",
                     "wine/x86_64-windows/dxgi.dll", "wine/x86_64-windows/d3d12.dll"] {
            let file = renderer.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(path.utf8).write(to: file)
        }
    }

    @Test(arguments: [true, false])
    func steamOneClickKeepsD3DMetalOnlyWhenDirectX12ProbePasses(probePasses: Bool) async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("licour-d3d12-probe-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }
        let paths = LicourPaths(baseDirectory: tempRoot.appendingPathComponent("LicourData", isDirectory: true))
        let engineManager = EngineManager(paths: paths)
        let bottleManager = BottleManager(paths: paths)
        let recipeEngine = RecipeEngine(paths: paths, bottleManager: bottleManager)
        let engine = try await makeFakeWineEngine(in: tempRoot, engineManager: engineManager)
        if !probePasses { try Data().write(to: engine.wineBinaryURL.deletingLastPathComponent().appendingPathComponent("fail-d3d12")) }
        try Self.writeFakeD3DMetalRenderer(at: tempRoot.appendingPathComponent("renderer/d3dmetal"))
        let layer = try await engineManager.importD3DMetal(from: tempRoot.appendingPathComponent("renderer/d3dmetal"))
        let installer = tempRoot.appendingPathComponent("SteamSetup.exe")
        try Data("MZ".utf8).write(to: installer)
        let steamRecipe = try #require(try RecipeStore(recipesDirectory: repoRecipesDirectory()).bottleRecipe(id: "steam"))
        let steps = StepRecorder()

        let bottle = try await recipeEngine.provisionBottle(from: steamRecipe, engine: engine, localInstallerURL: installer,
                                                            useRosetta: false, onStep: { steps.record($0) })

        #expect(steps.snapshot().contains(.testingDirectX12))
        #expect(try String(contentsOf: bottle.path.appendingPathComponent(".d3d12-probe"), encoding: .utf8)
            .contains(layer.appendingPathComponent("wine").path))
        #expect(try String(contentsOf: bottle.path.appendingPathComponent(".d3d12-probe"), encoding: .utf8)
            .contains("winedbg.exe=d"))
        #expect(!fm.fileExists(atPath: bottle.path.appendingPathComponent("drive_c/licour/\(D3D12Probe.executableName)").path))
        let expected: GraphicsBackend = probePasses ? .d3dmetal : .dxmt
        #expect(bottle.configuration.graphicsBackend == expected)
        let stored = try #require(try await bottleManager.listBottles().first { $0.id == bottle.id })
        #expect(stored.configuration.graphicsBackend == expected)
    }

    private func makeFakeWineEngine(in tempRoot: URL, engineManager: EngineManager) async throws -> InstalledEngine {
        let fm = FileManager.default
        let engineSrc = tempRoot.appendingPathComponent("FakeWineCX", isDirectory: true)
        let binDir = engineSrc.appendingPathComponent("bin", isDirectory: true)
        try fm.createDirectory(at: binDir, withIntermediateDirectories: true)

        let fakeWine = binDir.appendingPathComponent("wine", isDirectory: false)
        let script = """
        #!/bin/sh
        EXEC="$1"
        shift
        if [ "$EXEC" = "wineboot" ]; then
          echo "WINEBOOT:$*" > "$WINEPREFIX/.wineboot_ran"
          exit 0
        fi
        case "$EXEC" in
          *SteamSetup.exe)
            mkdir -p "$WINEPREFIX/drive_c/Program Files (x86)/Steam"
            echo "STEAM_EXE" > "$WINEPREFIX/drive_c/Program Files (x86)/Steam/steam.exe"
            echo "INSTALLER_RAN:$EXEC"
            exit 0
            ;;
          *licour-d3d12-probe.exe)
            echo "PROBE_LAYER:$WINEDLLPATH_D3DMETAL OVERRIDES:$WINEDLLOVERRIDES" > "$WINEPREFIX/.d3d12-probe"
            if [ -f "$(dirname "$0")/fail-d3d12" ]; then echo FAIL; exit 1; fi
            echo PASS
            exit 0
            ;;
          *steam.exe)
            echo 'steam' >> "$WINEPREFIX/.display-trace"
            echo "STEAM_ARGS:$*"
            echo "STEAM_DLLOVERRIDES:$WINEDLLOVERRIDES"
            exit 0
            ;;
          reg)
            dpi="$WINEPREFIX/.fake-logpixels"
            if [ "$1" = query ]; then
              echo 'reg:query:LogPixels' >> "$WINEPREFIX/.display-trace"
            else
              echo "reg:$1:$4" >> "$WINEPREFIX/.display-trace"
            fi
            if [ "$2" = 'HKCU\\Control Panel\\Desktop' ]; then
              if [ -f "$WINEPREFIX/.fail-display" ]; then exit 5; fi
              case "$1" in
                query)
                  echo 'HKEY_CURRENT_USER\\Control Panel\\Desktop'
                  if [ -f "$dpi" ]; then printf '    LogPixels    REG_DWORD    0x%x\\n' "$(cat "$dpi")"; fi
                  ;;
                add) echo "$8" > "$dpi" ;;
                delete) rm -f "$dpi" ;;
              esac
            fi
            echo "REG:$*"
            exit 0
            ;;
          *REPO.exe)
            echo "GAME_ENV:AppId=$SteamAppId|MSYNC=$WINEMSYNC|DLL=$WINEDLLOVERRIDES"
            exit 0
            ;;
        esac
        exit 0
        """
        try script.write(to: fakeWine, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeWine.path)
        let wineserver = binDir.appendingPathComponent("wineserver")
        try "#!/bin/sh\n[ \"$1\" = '-w' ] || exit 2\nif [ -f \"$WINEPREFIX/.fake-active-session\" ]; then exec sleep 15; fi\n".write(to: wineserver, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wineserver.path)

        return try await engineManager.importEngine(
            from: engineSrc,
            name: "FakeWineCX",
            version: "24.0",
            kind: .wineCX
        )
    }

    @Test func newSteamBottleSelectsBackendFromCurrentImportedPayload() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let paths = LicourPaths(baseDirectory: root.appendingPathComponent("Licour"))
        let engines = EngineManager(paths: paths)
        let engine = try await makeFakeWineEngine(in: root, engineManager: engines)
        let recipes = RecipeStore(recipesDirectory: try repoRecipesDirectory())
        let steam = try #require(try recipes.bottleRecipe(id: "steam"))
        let installer = root.appendingPathComponent("SteamSetup.exe")
        try Data("MZ".utf8).write(to: installer)
        let provisioner = RecipeEngine(paths: paths)
        func provision(_ name: String) async throws -> Bottle {
            try await provisioner.provisionBottle(from: steam, bottleName: name, engine: engine,
                                                  localInstallerURL: installer, useRosetta: false)
        }
        let clean = try await provision("Clean")
        #expect(clean.configuration.graphicsBackend == .dxmt)
        let metadata = clean.path.appendingPathComponent(BottleManager.metadataFilename)
        let original = try Data(contentsOf: metadata)
        let source = root.appendingPathComponent("Renderer")
        let unixModule = "wine/x86_64-unix/d3d12.so"
        for file in ["D3DMetal.framework/D3DMetal", "wine/x86_64-windows/dxgi.dll",
                     "wine/x86_64-windows/d3d12.dll", "wine/x86_64-unix/dxgi.so", unixModule] {
            let url = source.appendingPathComponent(file)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: url)
        }
        let layer = try await engines.importD3DMetal(from: source)
        #expect(try await provision("Imported").configuration.graphicsBackend == .d3dmetal)
        var arm = engine
        arm.architecture = .arm64
        let fex = try await provisioner.provisionBottle(from: steam, bottleName: "FEX", engine: arm,
                                                       localInstallerURL: installer, useRosetta: false)
        #expect(fex.configuration.graphicsBackend == .dxmt)
        #expect(!fm.fileExists(atPath: fex.path.appendingPathComponent(".d3d12-probe").path))
        try fm.removeItem(at: layer.appendingPathComponent(unixModule))
        #expect(try await provision("Incomplete").configuration.graphicsBackend == .dxmt)
        #expect(try Data(contentsOf: metadata) == original)
    }

    @Test
    func provisionsSteamBottleOneClickScansRepoLaunchesAndDispatchesURL() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("licour-phase3-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let paths = LicourPaths(baseDirectory: tempRoot.appendingPathComponent("LicourData", isDirectory: true))
        let engineManager = EngineManager(paths: paths)
        let bottleManager = BottleManager(paths: paths)
        let supervisor = WineProcessSupervisor(paths: paths)
        let recipeEngine = RecipeEngine(paths: paths, bottleManager: bottleManager, supervisor: supervisor)
        let steamService = SteamIntegrationService(
            paths: paths,
            engineManager: engineManager,
            bottleManager: bottleManager,
            supervisor: supervisor
        )

        let engine = try await makeFakeWineEngine(in: tempRoot, engineManager: engineManager)
        let recipesDir = try repoRecipesDirectory()
        let recipeStore = RecipeStore(recipesDirectory: recipesDir)
        let steamRecipe = try #require(try recipeStore.bottleRecipe(id: "steam"))

        // Fake local SteamSetup.exe
        let fakeInstaller = tempRoot.appendingPathComponent("SteamSetup.exe", isDirectory: false)
        try Data("MZ".utf8).write(to: fakeInstaller)

        // Create a decoy Steam bottle without R.E.P.O. first to verify URL routing selects the right bottle
        let decoyBottle = try await bottleManager.createBottle(name: "Decoy Steam", recipe: steamRecipe, engineID: engine.id)
        try fm.createDirectory(at: decoyBottle.defaultSteamDirectoryURL, withIntermediateDirectories: true)
        try Data("STEAM".utf8).write(to: steamService.steamExecutableURL(in: decoyBottle))

        // 1. Provision Steam bottle via RecipeEngine
        let stepsBox = StepRecorder()
        let provisionedBottle = try await recipeEngine.provisionBottle(
            from: steamRecipe,
            bottleName: "Steam Principal",
            engine: engine,
            localInstallerURL: fakeInstaller,
            useRosetta: false,
            onStep: { step in
                stepsBox.record(step)
            }
        )

        #expect(stepsBox.snapshot() == [.creatingBottle, .initializingPrefix, .runningInstaller, .completed])
        #expect(fm.fileExists(atPath: provisionedBottle.path.appendingPathComponent(".wineboot_ran").path))
        #expect(steamService.isSteamInstalled(in: provisionedBottle))

        // 2. Populate appmanifest_3241660.acf + REPO.exe + UnityCrashHandler64.exe and scan
        let steamapps = provisionedBottle.defaultSteamDirectoryURL.appendingPathComponent("steamapps", isDirectory: true)
        let repoInstallDir = steamapps.appendingPathComponent("common/REPO", isDirectory: true)
        try fm.createDirectory(at: repoInstallDir, withIntermediateDirectories: true)
        try Data("crash".utf8).write(to: repoInstallDir.appendingPathComponent("UnityCrashHandler64.exe"))
        try Data("repo".utf8).write(to: repoInstallDir.appendingPathComponent("REPO.exe"))

        let repoACF = """
        "AppState"
        {
            "appid"         "3241660"
            "name"          "R.E.P.O."
            "StateFlags"    "4"
            "installdir"    "REPO"
            "SizeOnDisk"    "500000"
        }
        """
        try repoACF.write(to: steamapps.appendingPathComponent("appmanifest_3241660.acf"), atomically: true, encoding: .utf8)

        let libraryService = GameLibraryService()
        let games = try await libraryService.scanAllGames(bottleManager: bottleManager, recipeStore: recipeStore)
        #expect(games.count == 1)

        let repoGame = try #require(games.first)
        #expect(repoGame.manifest.appID == 3241660)
        #expect(repoGame.appliedRecipe?.id == "steam-3241660-repo")
        #expect(repoGame.appliedRecipe?.graphicsBackend == .dxmt)
        #expect(!repoGame.isSteamOverlayDisabled)

        // Resolve shortcut requests from persisted bottles, independent of a populated UI library.
        let coldManager = BottleManager(paths: paths)
        let play = LicourURL.Play(bottleID: provisionedBottle.id, appID: 3241660)
        let decoy = LicourURL.Play(bottleID: decoyBottle.id, appID: 3241660)
        #expect(try await libraryService.resolveShortcut(play, bottleManager: coldManager, recipeStore: recipeStore) == repoGame)
        #expect(try await libraryService.resolveShortcut(decoy, bottleManager: coldManager, recipeStore: recipeStore) == nil)

        let resolvedExe = try #require(libraryService.resolvePrimaryExecutable(for: repoGame))
        #expect(resolvedExe.lastPathComponent == "REPO.exe")

        // 3. Launch R.E.P.O. and verify SteamAppId, WINEMSYNC, and overlay-isolation WINEDLLOVERRIDES
        let gameProc = try await steamService.launchGame(
            repoGame,
            mode: .directExecutablePreferred,
            recipeStore: recipeStore,
            useRosetta: false
        )
        let gameExit = await supervisor.waitForExit(processID: gameProc.id, timeoutSeconds: 5)
        #expect(gameExit == 0)

        let gameLogs = await supervisor.recentLogs(forBottle: provisionedBottle.id, limit: 100).map(\.message)
        #expect(gameLogs.contains("GAME_ENV:AppId=3241660|MSYNC=1|DLL="))

        // 4. Dispatch steam://joinlobby/3241660/... and verify it targets provisionedBottle (not decoy)
        let lobbyURL = try #require(URL(string: "steam://joinlobby/3241660/109775241000000000/76561198000000000"))
        let dispatchResult = try await steamService.dispatchSteamURL(
            lobbyURL,
            recipeStore: recipeStore,
            useRosetta: false
        )
        #expect(dispatchResult.bottle.id == provisionedBottle.id)
        let steamExit = await supervisor.waitForExit(processID: dispatchResult.processInfo.id, timeoutSeconds: 5)
        #expect(steamExit == 0)

        let postDispatchLogs = await supervisor.recentLogs(forBottle: provisionedBottle.id, limit: 100).map(\.message)
        #expect(postDispatchLogs.contains("STEAM_ARGS:\(lobbyURL.absoluteString)"))
        #expect(!postDispatchLogs.contains { $0.contains("gameoverlayrenderer") })
    }

    @Test func uninstallDispatchesToExactBottleAndLeavesFilesAlone() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let paths = LicourPaths(baseDirectory: root)
        let manager = BottleManager(paths: paths)
        let engines = EngineManager(paths: paths)
        let supervisor = WineProcessSupervisor(paths: paths)
        let steam = SteamIntegrationService(paths: paths, engineManager: engines, bottleManager: manager, supervisor: supervisor)
        let engine = try await makeFakeWineEngine(in: root, engineManager: engines)
        let decoy = try await manager.createBottle(name: "A Decoy", engineID: engine.id)
        let target = try await manager.createBottle(name: "Z Target", engineID: engine.id)
        let manifest = Data(#""AppState" { "appid" "42" "name" "Test" "installdir" "Test" }"#.utf8)
        for bottle in [decoy, target] {
            let apps = bottle.defaultSteamDirectoryURL.appendingPathComponent("steamapps")
            try fm.createDirectory(at: apps.appendingPathComponent("common/Test"), withIntermediateDirectories: true)
            try Data().write(to: steam.steamExecutableURL(in: bottle))
            try manifest.write(to: apps.appendingPathComponent("appmanifest_42.acf"))
            try Data([1]).write(to: apps.appendingPathComponent("common/Test/shortcut.lnk"))
        }
        let game = try #require(GameLibraryService().scanGames(in: target).first)
        let process = try await steam.uninstallGame(game, useRosetta: false)
        #expect(process.bottleID == target.id)
        #expect(await supervisor.waitForExit(processID: process.id, timeoutSeconds: 5) == 0)
        let logs = await supervisor.recentLogs(forBottle: target.id).map(\.message)
        #expect(logs.contains("STEAM_ARGS:steam://uninstall/42"))
        #expect(await supervisor.recentLogs(forBottle: decoy.id).isEmpty)
        for bottle in [decoy, target] {
            let apps = bottle.defaultSteamDirectoryURL.appendingPathComponent("steamapps")
            #expect(try Data(contentsOf: apps.appendingPathComponent("appmanifest_42.acf")) == manifest)
            #expect(try Data(contentsOf: apps.appendingPathComponent("common/Test/shortcut.lnk")) == Data([1]))
        }
    }

    @Test
    func auditFixesConfigureD3DMetalWineDLLPathAndRejectDXMTInDownloadAndInstall() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("licour-audit-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let paths = LicourPaths(baseDirectory: tempRoot.appendingPathComponent("LicourData", isDirectory: true))
        let supervisor = WineProcessSupervisor(paths: paths)
        let engineManager = EngineManager(paths: paths)

        // Setup fake D3DMetal layer with wine/x86_64-unix and wine/x86_64-windows
        let d3dmetalDir = tempRoot.appendingPathComponent("D3DMetalLayer", isDirectory: true)
        let unixDir = d3dmetalDir.appendingPathComponent("wine/x86_64-unix", isDirectory: true)
        let winDir = d3dmetalDir.appendingPathComponent("wine/x86_64-windows", isDirectory: true)
        try fm.createDirectory(at: unixDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: winDir, withIntermediateDirectories: true)

        let bottle = Bottle(
            name: "DX12 Bottle",
            path: tempRoot.appendingPathComponent("Bottle", isDirectory: true),
            configuration: BottleConfiguration(graphicsBackend: .d3dmetal)
        )
        let engine = InstalledEngine(
            id: "winecx",
            name: "WineCX",
            version: "24",
            kind: .wineCX,
            source: .localImport,
            rootURL: tempRoot.appendingPathComponent("Engine", isDirectory: true),
            wineBinaryURL: tempRoot.appendingPathComponent("Engine/bin/wine", isDirectory: false)
        )

        let env = supervisor.buildEnvironment(
            for: LaunchRequest(
                bottle: bottle,
                engine: engine,
                executable: "game.exe",
                d3dmetalLayerURL: d3dmetalDir
            )
        )
        #expect(env["WINEDLLPATH_PREPEND"] == unixDir.deletingLastPathComponent().path)
        #expect(env["WINEDLLPATH_D3DMETAL"] == unixDir.deletingLastPathComponent().path)
        let wineDllPath = try #require(env["WINEDLLPATH"])
        #expect(wineDllPath.contains(unixDir.path))
        #expect(wineDllPath.contains(winDir.path))

        // Verify downloadAndInstall rejects .dxmt category
        let recipesDir = try repoRecipesDirectory()
        let dxmtEntry = try #require(try EngineCatalogStore(recipesDirectory: recipesDir).entry(id: "dxmt-latest"))
        do {
            _ = try await engineManager.downloadAndInstall(entry: dxmtEntry)
            Issue.record("Expected invalidCatalogCategory error for dxmt-latest")
        } catch let error as EngineManagerError {
            if case .invalidCatalogCategory(let expected, let actual) = error {
                #expect(expected == .engine)
                #expect(actual == .dxmt)
            } else {
                Issue.record("Unexpected EngineManagerError: \(error)")
            }
        }
    }

    @Test
    func linksExternalSteamLibraryAndFiltersRedistributables() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("licour-extlib-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let paths = LicourPaths(baseDirectory: tempRoot.appendingPathComponent("LicourData", isDirectory: true))
        let bottleManager = BottleManager(paths: paths)
        let steamService = SteamIntegrationService(paths: paths, bottleManager: bottleManager)

        let bottle = try await bottleManager.createBottle(name: "Steam Link Test")
        let externalSteam = tempRoot.appendingPathComponent("ExternalSteam", isDirectory: true)
        let externalSteamapps = externalSteam.appendingPathComponent("steamapps", isDirectory: true)
        try fm.createDirectory(at: externalSteamapps, withIntermediateDirectories: true)

        // Write Steamworks Common Redistributables (228980) + R.E.P.O. (3241660)
        let redistACF = """
        "AppState"
        {
            "appid" "228980"
            "name" "Steamworks Common Redistributables"
            "installdir" "Steamworks Shared"
        }
        """
        let repoACF = """
        "AppState"
        {
            "appid" "3241660"
            "name" "R.E.P.O."
            "installdir" "REPO"
        }
        """
        try redistACF.write(to: externalSteamapps.appendingPathComponent("appmanifest_228980.acf"), atomically: true, encoding: .utf8)
        try repoACF.write(to: externalSteamapps.appendingPathComponent("appmanifest_3241660.acf"), atomically: true, encoding: .utf8)

        try steamService.linkExternalSteamLibrary(externalSteam, in: bottle)

        let recipeStore = RecipeStore(recipesDirectory: try repoRecipesDirectory())
        let discovered = try GameLibraryService().scanGames(in: bottle, recipeStore: recipeStore)
        #expect(discovered.count == 1)
        #expect(discovered.first?.manifest.appID == 3241660)
        #expect(discovered.first?.appliedRecipe?.id == "steam-3241660-repo")
    }

    @Test
    func explicitD3DMetalRecipeRejectsFrameworkOnlyBeforeStartingWine() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("licour-dx12-\(UUID())")
        defer { try? fm.removeItem(at: root) }
        let paths = LicourPaths(baseDirectory: root)
        let service = SteamIntegrationService(paths: paths)
        let engine = try await makeFakeWineEngine(in: root, engineManager: service.engineManager)
        let bottle = try await service.bottleManager.createBottle(name: "DX12", engineID: engine.id)
        let steam = service.steamExecutableURL(in: bottle)
        try fm.createDirectory(at: steam.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: steam)
        let layer = paths.layersDirectory.appendingPathComponent("d3dmetal")
        let framework = layer.appendingPathComponent("D3DMetal.framework")
        try fm.createDirectory(at: framework, withIntermediateDirectories: true)
        try Data([1]).write(to: framework.appendingPathComponent("D3DMetal"))
        let recipe = GameRecipe(id: "test-dx12", steamAppID: 1817070, name: "Test DX12", graphicsBackend: .d3dmetal)

        do {
            _ = try await service.launchSteam(in: bottle, engine: engine, extraArguments: ["-applaunch", "1817070"], gameRecipe: recipe, useRosetta: false)
            Issue.record("Expected the framework-only layer to be rejected")
        } catch SteamIntegrationError.incompleteD3DMetalLayer {
            #expect(await service.supervisor.recentLogs(forBottle: bottle.id).isEmpty)
        }
    }

    @Test
    func smartSteamFirstUsesVisibleSteamApplaunchUntilUserLoggedIn() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("licour-smartsteam-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let paths = LicourPaths(baseDirectory: tempRoot.appendingPathComponent("LicourData", isDirectory: true))
        let engineManager = EngineManager(paths: paths)
        let bottleManager = BottleManager(paths: paths)
        let supervisor = WineProcessSupervisor(paths: paths)
        let steamService = SteamIntegrationService(
            paths: paths,
            engineManager: engineManager,
            bottleManager: bottleManager,
            supervisor: supervisor,
            backingScale: { 2 }
        )

        let engine = try await makeFakeWineEngine(in: tempRoot, engineManager: engineManager)
        let recipeStore = RecipeStore(recipesDirectory: try repoRecipesDirectory())
        let steamRecipe = try #require(try recipeStore.bottleRecipe(id: "steam"))

        var bottle = try await bottleManager.createBottle(name: "Smart Steam", recipe: steamRecipe, engineID: engine.id)
        #expect(bottle.configuration.retinaDPICompensation)
        bottle = try await bottleManager.updateBottle(bottle)
        try fm.createDirectory(at: bottle.defaultSteamDirectoryURL, withIntermediateDirectories: true)
        try Data("STEAM".utf8).write(to: steamService.steamExecutableURL(in: bottle))

        let steamapps = bottle.defaultSteamDirectoryURL.appendingPathComponent("steamapps", isDirectory: true)
        let repoDir = steamapps.appendingPathComponent("common/REPO", isDirectory: true)
        try fm.createDirectory(at: repoDir, withIntermediateDirectories: true)
        try Data("repo".utf8).write(to: repoDir.appendingPathComponent("REPO.exe"))

        let repoACF = """
        "AppState"
        {
            "appid" "3241660"
            "name" "R.E.P.O."
            "installdir" "REPO"
        }
        """
        try repoACF.write(to: steamapps.appendingPathComponent("appmanifest_3241660.acf"), atomically: true, encoding: .utf8)

        let repoGame = try #require(
            GameLibraryService().scanGames(in: bottle, recipeStore: recipeStore).first
        )

        // Without loginusers.vdf / ActiveUser, default .smartSteamFirst must run visible steam.exe -applaunch 3241660 (no -silent)
        let proc = try await steamService.launchGame(
            repoGame,
            recipeStore: recipeStore,
            useRosetta: false
        )
        let exitCode = await supervisor.waitForExit(processID: proc.id, timeoutSeconds: 5)
        #expect(exitCode == 0)

        let logs = await supervisor.recentLogs(forBottle: bottle.id, limit: 50).map(\.message)
        #expect(logs.contains("STEAM_ARGS:-applaunch 3241660"))
        #expect(!logs.contains(where: { $0.contains("-silent") }))
        #expect(!logs.contains { $0.contains("gameoverlayrenderer") })
        #expect(bottle.configuration.retinaMode)
        #expect(logs.contains("REG:add HKCU\\Software\\Wine\\Mac Driver /v RetinaMode /t REG_SZ /d y /f"))
        let trace = bottle.path.appendingPathComponent(".display-trace")
        func events() throws -> [String] {
            try String(contentsOf: trace, encoding: .utf8).split(whereSeparator: \.isNewline).map(String.init)
        }
        let coldEvents = try events()
        #expect(coldEvents.filter { $0.contains("RetinaMode") }.count == 1)
        #expect(coldEvents.filter { $0.contains("LogPixels") || $0 == "steam" } ==
            ["reg:query:LogPixels", "reg:add:LogPixels", "reg:query:LogPixels", "steam"])

        let busy = bottle.path.appendingPathComponent(".fake-active-session")
        try Data().write(to: busy)
        bottle.configuration.retinaDPICompensation = false
        await #expect(throws: RetinaScaleError.restartSession) {
            try await steamService.launchSteam(in: bottle, useRosetta: false)
        }
        #expect(try events() == coldEvents)
        try fm.removeItem(at: busy)

        let restored = try await steamService.launchSteam(in: bottle, useRosetta: false)
        _ = await supervisor.waitForExit(processID: restored.id, timeoutSeconds: 5)
        #expect(try events().contains("reg:delete:LogPixels"))
        #expect(!fm.fileExists(atPath: bottle.path.appendingPathComponent(".fake-logpixels").path))

        bottle.configuration.retinaDPICompensation = true
        try Data().write(to: bottle.path.appendingPathComponent(".fail-display"))
        await #expect(throws: RetinaScaleError.registryUnavailable) {
            try await steamService.launchSteam(in: bottle, useRosetta: false)
        }
        #expect(try events().last == "reg:query:LogPixels")
    }
}

private final class StepRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var steps: [ProvisioningStep] = []

    func record(_ step: ProvisioningStep) {
        lock.lock()
        steps.append(step)
        lock.unlock()
    }

    func snapshot() -> [ProvisioningStep] {
        lock.lock()
        defer { lock.unlock() }
        return steps
    }
}
