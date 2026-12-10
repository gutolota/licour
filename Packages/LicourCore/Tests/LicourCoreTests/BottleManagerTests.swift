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
