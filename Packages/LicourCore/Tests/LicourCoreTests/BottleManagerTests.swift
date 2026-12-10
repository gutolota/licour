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

        // Delete Steam bottle keeping files vs removing files
        try await reloaded.deleteBottle(id: steamBottle.id, removeFiles: true)
        #expect(!fm.fileExists(atPath: steamBottle.path.path))
        #expect(try await reloaded.listBottles().count == 1)
    }
}
