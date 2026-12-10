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
        #expect(messages.contains("WINEDLLOVERRIDES=gameoverlayrenderer=d;gameoverlayrenderer64=d"))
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
}
