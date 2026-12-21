import Foundation

/// A discovered Steam game paired with the bottle it lives in and any auto-matched Level 2 recipe.
public struct InstalledGame: Codable, Sendable, Equatable, Identifiable {
    public let bottleID: UUID
    public let bottleName: String
    public let bottlePath: URL
    public let manifest: SteamAppManifest
    public let appliedRecipe: GameRecipe?

    public var id: String {
        "\(bottleID.uuidString)-\(manifest.appID)"
    }

    public var effectiveGraphicsBackend: GraphicsBackend {
        appliedRecipe?.graphicsBackend ?? .dxmt
    }

    public var effectiveSyncMode: SyncMode {
        appliedRecipe?.syncMode ?? .msync
    }

    public var isSteamOverlayDisabled: Bool {
        appliedRecipe?.disableSteamOverlay ?? false
    }

    public init(
        bottleID: UUID,
        bottleName: String,
        bottlePath: URL,
        manifest: SteamAppManifest,
        appliedRecipe: GameRecipe? = nil
    ) {
        self.bottleID = bottleID
        self.bottleName = bottleName
        self.bottlePath = bottlePath
        self.manifest = manifest
        self.appliedRecipe = appliedRecipe
    }
}

/// Strategy used when launching a Steam game.
public enum GameLaunchMode: String, Sendable, Equatable {
    case smartSteamFirst
    case directExecutablePreferred
    case viaSteamClient
}

/// Scans accessible bottles for Steam games, matches `GameRecipe` entries, and resolves game executables.
public struct GameLibraryService: Sendable {
    private let scanner = SteamLibraryScanner()

    public init() {}

    /// Collapses copies of the same installation seen from several bottles (e.g. the Licour shared
    /// library linked into every Steam bottle), keeping the first. Play still routes via `GameBottleChoice`.
    public static func uniqueByInstallation(_ games: [InstalledGame]) -> [InstalledGame] {
        var seen = Set<String>()
        return games.filter {
            seen.insert("\($0.manifest.appID)|\($0.manifest.installDirectoryURL.standardizedFileURL.path)").inserted
        }
    }

    /// Resolve against current manifests in just the requested bottle, never a UI snapshot or another bottle.
    public func resolveShortcut(
        _ play: LicourURL.Play, bottleManager: BottleManager, recipeStore: RecipeStore? = nil
    ) async throws -> InstalledGame? {
        let statuses = try await bottleManager.listBottleStatuses()
        guard let status = statuses.first(where: { $0.bottle.id == play.bottleID && $0.isAccessibleOnDisk }) else {
            return nil
        }
        return try scanGames(in: status.bottle, recipeStore: recipeStore).first { $0.manifest.appID == play.appID }
    }

    /// Scans all accessible bottles managed by `bottleManager` and returns discovered games sorted by name.
    public func scanAllGames(
        bottleManager: BottleManager,
        recipeStore: RecipeStore? = nil
    ) async throws -> [InstalledGame] {
        let statuses = try await bottleManager.listBottleStatuses()
        var allGames: [InstalledGame] = []

        for status in statuses where status.isAccessibleOnDisk {
            let games = try scanGames(in: status.bottle, recipeStore: recipeStore)
            allGames.append(contentsOf: games)
        }

        return allGames.sorted {
            $0.manifest.name.localizedCaseInsensitiveCompare($1.manifest.name) == .orderedAscending
        }
    }

    /// Scans a single bottle's Steam libraries and matches Level 2 recipes by Steam AppID.
    public func scanGames(
        in bottle: Bottle,
        recipeStore: RecipeStore? = nil
    ) throws -> [InstalledGame] {
        let manifests = try scanner.scanInstalledGames(inBottle: bottle.path)
            .filter { $0.appID != 228980 } // Skip Steamworks Common Redistributables
        let gameRecipes = (try? recipeStore?.loadGameRecipes()) ?? []

        return manifests.map { manifest in
            let matchedRecipe = gameRecipes.first { $0.steamAppID == manifest.appID }
            return InstalledGame(
                bottleID: bottle.id,
                bottleName: bottle.name,
                bottlePath: bottle.path,
                manifest: manifest,
                appliedRecipe: matchedRecipe
            )
        }
    }

    /// Resolves the primary `.exe` for an installed game (recipe hint first, then heuristics).
    public func resolvePrimaryExecutable(for game: InstalledGame) -> URL? {
        let fm = FileManager.default
        let installDir = game.manifest.installDirectoryURL

        if let relativePath = game.appliedRecipe?.executableRelativePath, !relativePath.isEmpty {
            let normalized = relativePath.replacingOccurrences(of: "\\", with: "/")
            let explicit = installDir.appendingPathComponent(normalized, isDirectory: false)
            if fm.fileExists(atPath: explicit.path) {
                return explicit
            }
        }

        guard fm.fileExists(atPath: installDir.path),
              let entries = try? fm.contentsOfDirectory(
                  at: installDir,
                  includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                  options: [.skipsHiddenFiles]
              ) else {
            return nil
        }

        let ignoredTokens = ["crashhandler", "unins", "unitycrash", "vc_redist", "dxsetup", "dotnet"]
        let candidates = entries.filter { url in
            guard url.pathExtension.lowercased() == "exe" else { return false }
            let loweredName = url.lastPathComponent.lowercased()
            return !ignoredTokens.contains { loweredName.contains($0) }
        }

        guard !candidates.isEmpty else { return nil }

        let folderToken = game.manifest.installDir.lowercased()
        let nameToken = game.manifest.name
            .lowercased()
            .filter { $0.isLetter || $0.isNumber }

        if let preferred = candidates.first(where: { url in
            let base = url.deletingPathExtension().lastPathComponent
                .lowercased()
                .filter { $0.isLetter || $0.isNumber }
            return base == folderToken || (!nameToken.isEmpty && base == nameToken)
        }) {
            return preferred
        }

        return candidates.max { lhs, rhs in
            let lSize = (try? lhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let rSize = (try? rhs.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return lSize < rSize
        }
    }
}
