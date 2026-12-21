import Foundation
import Testing
@testable import LicourCore

struct SteamSeedGuardTests {
    @Test func reservesBothPrefixesAndFailsClosed() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let service = SteamIntegrationService(paths: LicourPaths(baseDirectory: root.appending(path: "data")))
        let src = root.appending(path: "fake")
        try fm.createDirectory(at: src.appending(path: "bin"), withIntermediateDirectories: true)
        for (name, body) in ["wine": "touch \"$WINEPREFIX/launched\"; exit 1", "wineserver": """
            [ "$*" = -w ] || exit 2
            touch "$WINEPREFIX/checked"
            [ ! -f "$WINEPREFIX/error" ]
            """] {
            let url = src.appending(path: "bin/\(name)")
            try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        let engine = try await service.engineManager.importEngine(from: src, name: "Fake", version: "1", kind: .wineCX)
        let manager = await service.bottleManager
        let a = try await manager.createBottle(name: "A", engineID: engine.id)
        let b = try await manager.createBottle(name: "B", engineID: engine.id)
        for bottle in [a, b] {
            try fm.createDirectory(at: bottle.defaultSteamDirectoryURL, withIntermediateDirectories: true)
            try Data().write(to: service.steamExecutableURL(in: bottle))
        }
        let supervisor = await service.supervisor
        let value = try await service.withIdleBottles(a, b) {
            for bottle in [a, b] {
                #expect(FileManager.default.fileExists(atPath: bottle.path.appending(path: "checked").path))
                do {
                    _ = try await service.launchSteam(in: bottle, engine: engine, useRosetta: false)
                    Issue.record("Launch accepted")
                } catch BottleManagerError.bottleBusy { }
                let request = LaunchRequest(bottle: bottle, engine: engine, executable: "demo.exe", useRosetta: false)
                await #expect(throws: BottleManagerError.self) {
                    _ = try await supervisor.launchAndWait(request, timeoutSeconds: 5)
                }
            }
            return 42
        }
        #expect(value == 42)
        for bottle in [a, b] {
            #expect(!fm.fileExists(atPath: bottle.path.appending(path: "launched").path))
            let marker = bottle.path.appending(path: "error")
            try Data().write(to: marker)
            await #expect(throws: RetinaScaleError.self) {
                try await service.withIdleBottles(a, b) { Issue.record("Failed probe accepted") }
            }
            try fm.removeItem(at: marker)
        }
        try await service.withIdleBottles(b, a) { }
        await #expect(throws: BottleManagerError.self) {
            try await service.withIdleBottles(a, a) { Issue.record("Duplicate prefix accepted") }
        }
        await #expect(throws: CancellationError.self) {
            try await service.withIdleBottles(a, b) { throw CancellationError() }
        }
        for bottle in [a, b] {
            let request = LaunchRequest(bottle: bottle, engine: engine, executable: "demo.exe", useRosetta: false)
            let result = try await supervisor.launchAndWait(request, timeoutSeconds: 5)
            #expect(result.exitCode == 1)
            #expect(fm.fileExists(atPath: bottle.path.appending(path: "launched").path))
            // Prefix init from the UI is a direct supervisor launch; it must serialize too.
            let initRan = try await supervisor.withIdlePrefixes([bottle]) {
                await #expect(throws: BottleManagerError.self) {
                    try await RecipeEngine(paths: service.paths, supervisor: supervisor)
                        .initializePrefix(bottle: bottle, engine: engine, useRosetta: false)
                }
                // Existing supervisor maintenance helper remains usable inside a reservation.
                return try await supervisor.withInternalMaintenance(bottle: bottle) { 1 }
            }
            #expect(initRan == 1)
        }
        try await service.withIdleBottles(a, b) { }
        try fm.removeItem(at: engine.wineBinaryURL)
        await #expect(throws: SteamIntegrationError.self) {
            try await service.withIdleBottles(a, b) { Issue.record("Missing engine accepted") }
        }
        try Data("#!/bin/sh\nexit 1\n".utf8).write(to: engine.wineBinaryURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: engine.wineBinaryURL.path)
        try await manager.unregisterBottle(id: b.id)
        await #expect(throws: BottleManagerError.self) {
            try await service.withIdleBottles(a, b) { Issue.record("Unregistered bottle accepted") }
        }
    }
}
