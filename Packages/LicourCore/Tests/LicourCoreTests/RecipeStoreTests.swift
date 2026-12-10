import Foundation
import Testing
@testable import LicourCore

@Suite
struct RecipeStoreTests {
    private func repoRecipesDirectory() throws -> URL {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let found = RecipeStore.defaultRecipesDirectory(startingFrom: testFileURL.deletingLastPathComponent())
        return try #require(found, "Expected to locate repository Recipes/ directory")
    }

    @Test
    func loadsRealSteamAndRepoRecipes() throws {
        let recipesDir = try repoRecipesDirectory()
        let store = RecipeStore(recipesDirectory: recipesDir)

        let bottleRecipes = try store.loadBottleRecipes()
        let steam = try #require(bottleRecipes.first { $0.id == "steam" })
        #expect(steam.name == "Steam")
        #expect(steam.windowsVersion == .win10)
        #expect(steam.graphicsBackend == .dxmt)
        #expect(steam.syncMode == .msync)
        #expect(steam.installer?.filename == "SteamSetup.exe")
        #expect(steam.steamOptions?.registerURLScheme == true)
        #expect(steam.steamOptions?.disableCEFGPUAcceleration == false)

        let gameRecipe = try #require(try store.gameRecipe(forSteamAppID: 3241660))
        #expect(gameRecipe.id == "steam-3241660-repo")
        #expect(gameRecipe.name == "R.E.P.O.")
        #expect(gameRecipe.graphicsBackend == .dxmt)
        #expect(gameRecipe.syncMode == .msync)
        #expect(gameRecipe.disableSteamOverlay)
        #expect(gameRecipe.dllOverrides["gameoverlayrenderer64"] == .disabled)
        #expect(gameRecipe.dllOverrides["gameoverlayrenderer"] == .disabled)

        let config = steam.makeConfiguration(engineID: "winecx-24")
        let env = config.resolvedEnvironment(gameRecipe: gameRecipe)
        #expect(env["WINEMSYNC"] == "1")
        #expect(env["WINEESYNC"] == nil)
        #expect(env["WINEDLLOVERRIDES"] == "gameoverlayrenderer=d;gameoverlayrenderer64=d")
    }

    @Test
    func resolvedEnvironmentHandlesESyncNoneAndMetalHUD() {
        let base = BottleConfiguration(
            windowsVersion: .win10,
            graphicsBackend: .dxmt,
            syncMode: .esync,
            metalHUDEnabled: true,
            environmentVariables: ["CUSTOM_VAR": "base"],
            dllOverrides: ["d3d11": .nativeThenBuiltin]
        )

        let envESync = base.resolvedEnvironment()
        #expect(envESync["WINEESYNC"] == "1")
        #expect(envESync["WINEMSYNC"] == nil)
        #expect(envESync["MTL_HUD_ENABLED"] == "1")
        #expect(envESync["WINEDLLOVERRIDES"] == "d3d11=n,b")

        let overrideRecipe = GameRecipe(
            id: "test-game",
            name: "Test",
            syncMode: SyncMode.none,
            disableSteamOverlay: true,
            dllOverrides: ["d3d11": .builtin],
            environmentVariables: ["CUSTOM_VAR": "game"]
        )
        let envGame = base.resolvedEnvironment(gameRecipe: overrideRecipe)
        #expect(envGame["WINEESYNC"] == nil)
        #expect(envGame["WINEMSYNC"] == nil)
        #expect(envGame["CUSTOM_VAR"] == "game")
        #expect(envGame["WINEDLLOVERRIDES"] == "d3d11=b;gameoverlayrenderer=d;gameoverlayrenderer64=d")
    }
}
