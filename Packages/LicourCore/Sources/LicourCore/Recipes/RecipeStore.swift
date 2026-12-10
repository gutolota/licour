import Foundation

/// Errors thrown while loading declarative recipes from disk.
public enum RecipeStoreError: Error, LocalizedError, Sendable {
    case directoryNotFound(URL)
    case invalidJSON(file: URL, underlying: String)

    public var errorDescription: String? {
        switch self {
        case .directoryNotFound(let url):
            return "Diretório de receitas não encontrado: \(url.path)"
        case .invalidJSON(let file, let underlying):
            return "Falha ao decodificar receita '\(file.lastPathComponent)': \(underlying)"
        }
    }
}

/// Loads Level 1 (`bottles/`) and Level 2 (`games/`) JSON recipes from a directory.
public struct RecipeStore: Sendable {
    public let recipesDirectory: URL

    public init(recipesDirectory: URL) {
        self.recipesDirectory = recipesDirectory
    }

    /// Walks up from `startingFrom` (and checks app bundle resources) to locate a `Recipes/` directory.
    public static func defaultRecipesDirectory(
        startingFrom: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    ) -> URL? {
        let fm = FileManager.default

        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("Recipes", isDirectory: true),
           fm.fileExists(atPath: bundled.path) {
            return bundled
        }

        var current = startingFrom.standardizedFileURL
        for _ in 0..<8 {
            let candidate = current.appendingPathComponent("Recipes", isDirectory: true)
            let bottlesSubdir = candidate.appendingPathComponent("bottles", isDirectory: true)
            let gamesSubdir = candidate.appendingPathComponent("games", isDirectory: true)
            if fm.fileExists(atPath: bottlesSubdir.path) || fm.fileExists(atPath: gamesSubdir.path) {
                return candidate
            }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path {
                break
            }
            current = parent
        }
        return nil
    }

    public func loadBottleRecipes() throws -> [BottleRecipe] {
        let dir = recipesDirectory.appendingPathComponent("bottles", isDirectory: true)
        return try loadRecipes(from: dir, as: BottleRecipe.self)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func loadGameRecipes() throws -> [GameRecipe] {
        let dir = recipesDirectory.appendingPathComponent("games", isDirectory: true)
        return try loadRecipes(from: dir, as: GameRecipe.self)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func bottleRecipe(id: String) throws -> BottleRecipe? {
        try loadBottleRecipes().first { $0.id == id }
    }

    public func gameRecipe(forSteamAppID appID: Int) throws -> GameRecipe? {
        try loadGameRecipes().first { $0.steamAppID == appID }
    }

    public func gameRecipe(id: String) throws -> GameRecipe? {
        try loadGameRecipes().first { $0.id == id }
    }

    private func loadRecipes<T: Decodable>(from directory: URL, as type: T.Type) throws -> [T] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else {
            return []
        }
        let entries = try fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )
        let jsonFiles = entries
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        let decoder = JSONDecoder()
        return try jsonFiles.map { fileURL in
            let data = try Data(contentsOf: fileURL)
            do {
                return try decoder.decode(T.self, from: data)
            } catch {
                throw RecipeStoreError.invalidJSON(file: fileURL, underlying: error.localizedDescription)
            }
        }
    }
}
