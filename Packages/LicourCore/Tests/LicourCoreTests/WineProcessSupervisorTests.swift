import Foundation
import Testing
@testable import LicourCore

@Suite
struct WineProcessSupervisorTests {
    private func repoRecipesDirectory() throws -> URL {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let found = RecipeStore.defaultRecipesDirectory(startingFrom: testFileURL.deletingLastPathComponent())
        return try #require(found, "Expected to locate repository Recipes/ directory")
    }

    @Test
    func launchesWithResolvedEnvironmentCapturesLogsAndKillsOnlyTargetProcess() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("licour-supervisor-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let paths = LicourPaths(baseDirectory: tempRoot.appendingPathComponent("LicourData", isDirectory: true))
        let engineBinDir = tempRoot.appendingPathComponent("Engine/bin", isDirectory: true)
        try fm.createDirectory(at: engineBinDir, withIntermediateDirectories: true)

        // Fake `wine` script: prints env vars on "envcheck" or sleeps for 15s on "sleep"
        let fakeWine = engineBinDir.appendingPathComponent("wine", isDirectory: false)
        let script = """
        #!/bin/sh
        if [ "$1" = "sleep" ]; then
          echo "STARTED:$2"
          exec /bin/sleep 15
        fi
        echo "WINEPREFIX=$WINEPREFIX"
        echo "WINEMSYNC=$WINEMSYNC"
        echo "WINEDLLOVERRIDES=$WINEDLLOVERRIDES"
        echo "ERR_SAMPLE" >&2
        exit 0
        """
        try script.write(to: fakeWine, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeWine.path)

        let engine = InstalledEngine(
            id: "fake-winecx",
            name: "Fake WineCX",
            version: "1.0",
            kind: .wineCX,
            source: .localImport,
            rootURL: tempRoot.appendingPathComponent("Engine", isDirectory: true),
            wineBinaryURL: fakeWine
        )

        let bottleManager = BottleManager(paths: paths)
        let bottle = try await bottleManager.createBottle(name: "Steam Test")
        let repoRecipe = try #require(try RecipeStore(recipesDirectory: try repoRecipesDirectory()).gameRecipe(forSteamAppID: 3241660))

        let supervisor = WineProcessSupervisor(paths: paths)

        // 1. Verify environment injection + stdout/stderr log capture + file persistence
        let result = try await supervisor.launchAndWait(
            LaunchRequest(
                bottle: bottle,
                engine: engine,
                executable: "envcheck",
                gameRecipe: repoRecipe,
                useRosetta: false
            ),
            timeoutSeconds: 5
        )
        #expect(result.exitCode == 0)

        let logs = await supervisor.recentLogs(forBottle: bottle.id, limit: 100)
        let messages = logs.map(\.message)
        #expect(messages.contains("WINEPREFIX=\(bottle.path.path)"))
        #expect(messages.contains("WINEMSYNC=1"))
        #expect(!messages.contains { $0.contains("gameoverlayrenderer") })
        #expect(logs.contains { $0.stream == .stderr && $0.message == "ERR_SAMPLE" })

        let logFiles = try fm.contentsOfDirectory(at: paths.logsDirectory, includingPropertiesForKeys: nil)
        #expect(!logFiles.isEmpty)

        // 2. Verify selective kill: kill game process without killing Steam sibling
        let steamProc = try await supervisor.launch(
            LaunchRequest(
                bottle: bottle,
                engine: engine,
                executable: "sleep",
                arguments: ["steam"],
                useRosetta: false,
                isSteamClient: true
            )
        )
        let gameProc = try await supervisor.launch(
            LaunchRequest(
                bottle: bottle,
                engine: engine,
                executable: "sleep",
                arguments: ["repo"],
                gameRecipe: repoRecipe,
                useRosetta: false,
                isSteamClient: false
            )
        )

        #expect(await supervisor.runningProcesses(forBottle: bottle.id).count == 2)
        let killed = await supervisor.terminateProcess(id: gameProc.id, force: true)
        #expect(killed)
        _ = await supervisor.waitForExit(processID: gameProc.id, timeoutSeconds: 5)

        let remaining = await supervisor.runningProcesses(forBottle: bottle.id)
        #expect(remaining.count == 1)
        #expect(remaining.first?.id == steamProc.id)

        // Cleanup Steam sibling
        _ = await supervisor.terminateProcess(id: steamProc.id, force: true)
        _ = await supervisor.waitForExit(processID: steamProc.id, timeoutSeconds: 5)
    }

    /// Temporary Licour data dir, an engine with a fake `bin/wine` script and a bottle on disk.
    private struct Fixture {
        let root: URL
        let paths: LicourPaths
        let engineRoot: URL
        let wine: URL

        init() throws {
            let fm = FileManager.default
            root = fm.temporaryDirectory.appendingPathComponent("licour-arch-env-\(UUID().uuidString)", isDirectory: true)
            paths = LicourPaths(baseDirectory: root.appendingPathComponent("LicourData", isDirectory: true))
            engineRoot = root.appendingPathComponent("Engine", isDirectory: true)
            let bin = engineRoot.appendingPathComponent("bin", isDirectory: true)
            try fm.createDirectory(at: engineRoot.appendingPathComponent("lib/wine/aarch64-windows"), withIntermediateDirectories: true)
            try fm.createDirectory(at: bin, withIntermediateDirectories: true)
            wine = bin.appendingPathComponent("wine")
            try "#!/bin/sh\nexit 0\n".write(to: wine, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wine.path)
        }

        func engine(_ architecture: EngineArchitecture?) -> InstalledEngine {
            InstalledEngine(id: "fake-\(architecture?.rawValue ?? "legacy")", name: "Fake", version: "1", kind: .wineUpstream,
                            source: .localImport, rootURL: engineRoot, wineBinaryURL: wine, architecture: architecture)
        }

        func bottle(_ configuration: BottleConfiguration = BottleConfiguration()) throws -> Bottle {
            let path = root.appendingPathComponent("Bottle", isDirectory: true)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            return Bottle(name: "B", path: path, configuration: configuration)
        }

        func cleanup() { try? FileManager.default.removeItem(at: root) }
    }

    @Test
    func arm64EngineRejectsNonDXMTBackends() async throws {
        let fx = try Fixture()
        defer { fx.cleanup() }
        let supervisor = WineProcessSupervisor(paths: fx.paths)
        let bottle = try fx.bottle(BottleConfiguration(graphicsBackend: .d3dmetal))
        await #expect(throws: WineProcessSupervisorError.self) {
            _ = try await supervisor.launch(LaunchRequest(bottle: bottle, engine: fx.engine(.arm64), executable: "x", useRosetta: false))
        }
        do {
            _ = try await supervisor.launch(LaunchRequest(bottle: bottle, engine: fx.engine(.arm64), executable: "x", useRosetta: false))
            Issue.record("expected unsupportedBackend")
        } catch WineProcessSupervisorError.unsupportedBackend(let backend, let arch) {
            #expect(backend == .d3dmetal)
            #expect(arch == .arm64)
        }
        // x86_64 engines keep accepting D3DMetal.
        let info = try await supervisor.launch(LaunchRequest(bottle: bottle, engine: fx.engine(nil), executable: "x", useRosetta: false))
        _ = await supervisor.waitForExit(processID: info.id, timeoutSeconds: 5)
    }

    /// Must match `licour-recompiler/tools/arm64_env.py` (the Gate 25 mirror): WINEPREFIX,
    /// WINEDEBUG=-all, GRAPHICS_BACKEND=dxmt, WINEMSYNC from the bottle's sync mode, no FEX_*,
    /// no DYLD_*, no x86 DXMT/Sikarugir layers, and nothing WINE* inherited from the caller.
    @Test
    func arm64EnvironmentMatchesLabMirror() throws {
        let fx = try Fixture()
        defer { fx.cleanup() }
        let supervisor = WineProcessSupervisor(paths: fx.paths)
        let bottle = try fx.bottle()
        let inherited = ["PATH": "/usr/bin:/bin", "HOME": "/Users/x", "FEX_DISKCACHE": "0", "WINEDEBUG": "+all",
                         "WINEDLLOVERRIDES": "x=d", "WINEESYNC": "1", "DYLD_FALLBACK_LIBRARY_PATH": "/opt/sikarugir/Frameworks",
                         "SikarugirAppWine11": "1", "WINEDLLPATH_DXMT": "/x86/dxmt", "LICOUR_HOME": "/tmp/lh"]
        let env = supervisor.buildEnvironment(
            for: LaunchRequest(bottle: bottle, engine: fx.engine(.arm64), executable: "x", useRosetta: false),
            inheriting: inherited)

        #expect(env["GRAPHICS_BACKEND"] == "dxmt")
        #expect(env["WINEDEBUG"] == "-all")
        #expect(env["WINEPREFIX"] == bottle.path.path)
        #expect(env["WINEMSYNC"] == "1")
        #expect(env["WINEDLLPATH_DXMT"] == nil)
        #expect(env["DXMT_ALLOW_CROSS_PROCESS_SWAPCHAIN"] == nil)
        #expect(env["SikarugirAppWine11"] == nil)
        #expect(env["HOME"] == "/Users/x")
        #expect(env.keys.allSatisfy { !$0.hasPrefix("FEX_") && !$0.hasPrefix("DYLD_") && !$0.hasPrefix("LICOUR_") })
        let wineKeys = Set(env.keys.filter { $0.hasPrefix("WINE") })
        #expect(wineKeys == ["WINEPREFIX", "WINEDEBUG", "WINEMSYNC"])

        // Sync mode still follows the bottle (pending the msync smoke, Tarefa 1.2).
        var noSync = bottle
        noSync.configuration.syncMode = .none
        let envNoSync = supervisor.buildEnvironment(
            for: LaunchRequest(bottle: noSync, engine: fx.engine(.arm64), executable: "x", useRosetta: false),
            inheriting: inherited)
        #expect(envNoSync["WINEMSYNC"] == nil)
        #expect(envNoSync["WINEESYNC"] == nil)

        // No regression for x86_64 engines: no GRAPHICS_BACKEND, WINEDEBUG left to the caller.
        let x86 = supervisor.buildEnvironment(
            for: LaunchRequest(bottle: bottle, engine: fx.engine(nil), executable: "x", useRosetta: false),
            inheriting: inherited)
        #expect(x86["GRAPHICS_BACKEND"] == nil)
        #expect(x86["WINEDEBUG"] == "+all")
        #expect(x86["WINEMSYNC"] == "1")
        #expect(x86["FEX_DISKCACHE"] == nil)
    }
}
