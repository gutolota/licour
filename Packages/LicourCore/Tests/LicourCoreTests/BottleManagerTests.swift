import Foundation
import Testing
@testable import LicourCore

@Suite
struct BottleManagerTests {
    private func repoRecipesDirectory() throws -> URL {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let found = RecipeStore.defaultRecipesDirectory(startingFrom: testFileURL.deletingLastPathComponent())
        return try #require(found, "Expected to locate repository Recipes/ directory")
    }

    /// A prefix created by one engine architecture has that architecture's system32, so an
    /// initialized bottle must not switch between x86_64 and arm64 engines (CLI set-engine and UI).
    @Test
    func rejectsSwitchingInitializedBottleBetweenEngineArchitectures() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("licour-arch-switch-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }
        let paths = LicourPaths(baseDirectory: tempRoot.appendingPathComponent("LicourData", isDirectory: true))
        let engines = EngineManager(paths: paths)
        func importEngine(_ name: String, header: [UInt8]) async throws -> InstalledEngine {
            let bin = tempRoot.appendingPathComponent("\(name)/bin", isDirectory: true)
            try fm.createDirectory(at: bin, withIntermediateDirectories: true)
            try Data(header).write(to: bin.appendingPathComponent("wine"))
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("wine").path)
            return try await engines.importEngine(from: bin.deletingLastPathComponent(), name: name, version: "1")
        }
        let x86 = try await importEngine("x86", header: EngineArchitectureTests.x86Header)
        let x86b = try await importEngine("x86b", header: EngineArchitectureTests.x86Header)
        let arm = try await importEngine("arm", header: EngineArchitectureTests.arm64Header)
        let manager = BottleManager(paths: paths)

        var bottle = try await manager.createBottle(name: "Rosetta", engineID: x86.id)
        #expect(bottle.configuration.engineArchitecture == .x86_64)
        let armBottle = try await manager.createBottle(name: "FEX", engineID: arm.id)
        #expect(armBottle.configuration.engineArchitecture == .arm64)

        // Not initialized yet (no drive_c/windows): any engine may still be chosen.
        bottle.configuration.engineID = arm.id
        bottle = try await manager.updateBottle(bottle)
        #expect(bottle.configuration.engineArchitecture == .arm64)
        bottle.configuration.engineID = x86.id
        bottle = try await manager.updateBottle(bottle)
        #expect(bottle.configuration.engineArchitecture == .x86_64)

        // Initialized: same architecture is fine, the other one is rejected and nothing is saved.
        try fm.createDirectory(at: bottle.driveCURL.appendingPathComponent("windows/system32"), withIntermediateDirectories: true)
        bottle.configuration.engineID = x86b.id
        bottle = try await manager.updateBottle(bottle)
        bottle.configuration.engineID = arm.id
        await #expect(throws: BottleManagerError.self) { try await manager.updateBottle(bottle) }
        do {
            try await manager.updateBottle(bottle)
        } catch BottleManagerError.architectureMismatch(let bottleArch, let engineArch) {
            #expect(bottleArch == .x86_64)
            #expect(engineArch == .arm64)
        }
        #expect(try await manager.bottle(idOrName: "Rosetta")?.configuration.engineID == x86b.id)

        // Bottles saved before 0.3.0 (no engineArchitecture) count as x86_64.
        var legacy = try await manager.createBottle(name: "Legacy")
        #expect(legacy.configuration.engineArchitecture == nil)
        try fm.createDirectory(at: legacy.driveCURL.appendingPathComponent("windows"), withIntermediateDirectories: true)
        legacy.configuration.engineID = arm.id
        await #expect(throws: BottleManagerError.self) { try await manager.updateBottle(legacy) }

        let legacyJSON = #"{"windowsVersion":"win10","graphicsBackend":"dxmt","syncMode":"msync"}"#
        let decoded = try JSONDecoder().decode(BottleConfiguration.self, from: Data(legacyJSON.utf8))
        #expect(decoded.engineArchitecture == nil)
        #expect(decoded.effectiveEngineArchitecture == .x86_64)
    }

    @Test
    func createsPersistsAndHandlesExternalBottleLocations() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("licour-bottle-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let paths = LicourPaths(baseDirectory: tempRoot.appendingPathComponent("LicourData", isDirectory: true))
        let manager = BottleManager(paths: paths)

        let steamRecipe = try #require(try RecipeStore(recipesDirectory: try repoRecipesDirectory()).bottleRecipe(id: "steam"))

        // 1. Default bottle from Steam recipe
        var steamBottle = try await manager.createBottle(
            name: "Steam Principal",
            recipe: steamRecipe,
            engineID: "winecx-24"
        )
        #expect(!steamBottle.isExternalLocation)
        #expect(steamBottle.recipeID == "steam")
        #expect(steamBottle.configuration.graphicsBackend == .dxmt)
        #expect(steamBottle.configuration.syncMode == .msync)
        #expect(fm.fileExists(atPath: steamBottle.driveCURL.path))

        // Update bottle config
        steamBottle.configuration.metalHUDEnabled = true
        let updated = try await manager.updateBottle(steamBottle)
        #expect(updated.configuration.metalHUDEnabled)

        // 2. External SSD custom directory bottle
        let externalDir = tempRoot.appendingPathComponent("ExternalSSD/GamesBottle", isDirectory: true)
        let externalBottle = try await manager.createBottle(
            name: "SSD Externo",
            customDirectory: externalDir
        )
        #expect(externalBottle.isExternalLocation)
        #expect(externalBottle.path.path == externalDir.standardizedFileURL.path)

        // Reload via fresh BottleManager instance
        let reloaded = BottleManager(paths: paths)
        let statuses = try await reloaded.listBottleStatuses()
        #expect(statuses.count == 2)
        let allAccessible = statuses.allSatisfy { $0.isAccessibleOnDisk }
        #expect(allAccessible)

        // Simulate unmounting external SSD
        try fm.removeItem(at: externalDir)
        let afterUnmount = try await reloaded.listBottleStatuses()
        let externalStatus = try #require(afterUnmount.first { $0.bottle.id == externalBottle.id })
        #expect(!externalStatus.isAccessibleOnDisk)

        // Removing from the index does not remove any files.
        try await reloaded.unregisterBottle(id: steamBottle.id)
        #expect(fm.fileExists(atPath: steamBottle.path.path))
        #expect(try await reloaded.listBottles().count == 1)
    }

    @Test func rejectsCustomBottleOverlappingCacheBeforeCreatingFiles() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = LicourPaths(baseDirectory: root.appendingPathComponent("Licour"))
        let manager = BottleManager(paths: paths)
        for target in [root, paths.cacheDirectory, paths.cacheDirectory.appendingPathComponent("Installers/New")] {
            await #expect(throws: CleanupError.self) {
                try await manager.createBottle(name: UUID().uuidString, customDirectory: target)
            }
            #expect(!FileManager.default.fileExists(atPath: target.appendingPathComponent(BottleManager.metadataFilename).path))
        }
    }

    @Test func refusesTrashOfAncestorSpelledWithAnotherCase() async throws {
        let temp = NSTemporaryDirectory()
        let root = URL(fileURLWithPath: temp.hasPrefix("/var/") ? "/private" + temp : temp)
            .appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let paths = LicourPaths(baseDirectory: root.appendingPathComponent("data"))
        let manager = BottleManager(paths: paths, trash: { _ in Issue.record("Trash would move another bottle") })
        let parent = try await manager.createBottle(name: "Parent", customDirectory: root.appendingPathComponent("Parent"))
        let caseAlias = root.appendingPathComponent("pARENT")
        guard fm.fileExists(atPath: caseAlias.path) else { return } // Case-sensitive volume.
        let child = try await manager.createBottle(name: "Child", customDirectory: caseAlias.appendingPathComponent("Child"))
        await #expect(throws: CleanupError.self) {
            try await manager.trashBottle(id: parent.id, expectedPath: parent.path)
        }
        #expect(try await manager.listBottles().count == 2)
        #expect(fm.fileExists(atPath: child.driveCURL.path))
    }

    @Test func refusesTrashOfDirectoryContainingAnotherBottlesSymlink() async throws {
        let temp = NSTemporaryDirectory()
        let root = URL(fileURLWithPath: temp.hasPrefix("/var/") ? "/private" + temp : temp)
            .appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let paths = LicourPaths(baseDirectory: root.appendingPathComponent("data"))
        let manager = BottleManager(paths: paths, trash: { _ in Issue.record("Trash would break another bottle's path") })
        let parent = try await manager.createBottle(name: "Parent", customDirectory: root.appendingPathComponent("Parent"))
        let outside = root.appendingPathComponent("Outside", isDirectory: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: false)
        let link = parent.path.appendingPathComponent("Link", isDirectory: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: outside)
        _ = try await manager.createBottle(name: "Child", customDirectory: link.appendingPathComponent("Child"))
        await #expect(throws: CleanupError.self) {
            try await manager.trashBottle(id: parent.id, expectedPath: parent.path)
        }
    }

    @Test func refusesTrashWhenAnotherBottleDependsOnAnIntermediateSymlink() async throws {
        let temp = NSTemporaryDirectory()
        let root = URL(fileURLWithPath: temp.hasPrefix("/var/") ? "/private" + temp : temp)
            .appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let manager = BottleManager(paths: LicourPaths(baseDirectory: root.appendingPathComponent("data")),
                                   trash: { _ in Issue.record("Trash would break another bottle's path") })
        let parent = try await manager.createBottle(name: "Parent", customDirectory: root.appendingPathComponent("Parent"))
        let outside = root.appendingPathComponent("Outside", isDirectory: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: false)
        let hop = parent.path.appendingPathComponent("Hop", isDirectory: true)
        try fm.createSymbolicLink(at: hop, withDestinationURL: outside)
        let alias = root.appendingPathComponent("Alias", isDirectory: true)
        try fm.createSymbolicLink(at: alias, withDestinationURL: hop)
        let child = try await manager.createBottle(name: "Child", customDirectory: alias.appendingPathComponent("Child"))
        await #expect(throws: CleanupError.self) {
            try await manager.trashBottle(id: parent.id, expectedPath: parent.path)
        }
        #expect(try await manager.listBottles().count == 2)
        #expect(fm.fileExists(atPath: child.driveCURL.path))
    }

    @Test(arguments: [false, true])
    func trashUpdatesIndexOnlyAfterSuccess(shouldFail: Bool) async throws {
        let temp = NSTemporaryDirectory()
        let root = URL(fileURLWithPath: temp.hasPrefix("/var/") ? "/private" + temp : temp)
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = LicourPaths(baseDirectory: root)
        let destination = root.appendingPathComponent("test-trash")
        let manager = BottleManager(paths: paths, trash: { url in
            if shouldFail { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.moveItem(at: url, to: destination)
        })
        let bottle = try await manager.createBottle(name: "Example")
        let sentinel = bottle.path.appendingPathComponent("save.dat")
        try Data([1]).write(to: sentinel)
        let supervisor = WineProcessSupervisor(paths: paths)
        if shouldFail {
            await #expect(throws: CocoaError.self) {
                try await supervisor.trashBottle(id: bottle.id, expectedPath: bottle.path, manager: manager)
            }
            #expect(try Data(contentsOf: sentinel) == Data([1]))
        } else {
            try await supervisor.trashBottle(id: bottle.id, expectedPath: bottle.path, manager: manager)
            #expect(try Data(contentsOf: destination.appendingPathComponent("save.dat")) == Data([1]))
        }
        #expect(try await BottleManager(paths: paths).listBottles().contains { $0.id == bottle.id } == shouldFail)
    }

    @Test func refusesTrashWhenWineActivityCannotBeRuledOut() async throws {
        let temp = NSTemporaryDirectory()
        let root = URL(fileURLWithPath: temp.hasPrefix("/var/") ? "/private" + temp : temp)
            .appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = LicourPaths(baseDirectory: root)
        let manager = BottleManager(paths: paths, trash: { _ in Issue.record("Trash called with Wine still active") }, wineIsIdle: { false })
        let bottle = try await manager.createBottle(name: "Unsupervised")
        let supervisor = WineProcessSupervisor(paths: paths)
        await #expect(throws: BottleManagerError.self) {
            try await supervisor.trashBottle(id: bottle.id, expectedPath: bottle.path, manager: manager)
        }
        #expect(try await manager.listBottles().contains { $0.id == bottle.id })
    }

    @Test func refusesToTrashActiveBottle() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = LicourPaths(baseDirectory: root)
        let manager = BottleManager(paths: paths, trash: { _ in Issue.record("Trash called for active bottle") })
        let bottle = try await manager.createBottle(name: "Active")
        let supervisor = WineProcessSupervisor(paths: paths)
        let engine = InstalledEngine(id: "fake", name: "Fake", version: "1", kind: .wineCX,
                                     source: .localImport, rootURL: root, wineBinaryURL: URL(fileURLWithPath: "/bin/sleep"))
        let process = try await supervisor.launch(LaunchRequest(bottle: bottle, engine: engine, executable: "10", useRosetta: false))
        await #expect(throws: BottleManagerError.self) {
            try await supervisor.trashBottle(id: bottle.id, expectedPath: bottle.path, manager: manager)
        }
        #expect(await supervisor.runningProcesses(forBottle: bottle.id).contains { $0.id == process.id })
        _ = await supervisor.terminateProcess(id: process.id, force: true)
        _ = await supervisor.waitForExit(processID: process.id, timeoutSeconds: 5)
        #expect(try await manager.listBottles().count == 1)
    }
}
