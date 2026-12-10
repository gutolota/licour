import Foundation

/// Category of an entry inside `engines-catalog.json`.
public enum EngineCatalogCategory: String, Codable, Sendable, Equatable {
    case engine
    case dxmt
    case dxvk
}

/// Downloadable engine or graphics layer described in `engines-catalog.json`.
public struct EngineCatalogEntry: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let version: String
    public let category: EngineCatalogCategory
    public let kind: EngineKind
    public let downloadURL: URL?
    public let sha256: String?
    public let githubRepo: String?
    public let assetPattern: String?
    public let notes: String?

    public init(
        id: String,
        name: String,
        version: String,
        category: EngineCatalogCategory,
        kind: EngineKind,
        downloadURL: URL? = nil,
        sha256: String? = nil,
        githubRepo: String? = nil,
        assetPattern: String? = nil,
        notes: String? = nil
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.category = category
        self.kind = kind
        self.downloadURL = downloadURL
        self.sha256 = sha256
        self.githubRepo = githubRepo
        self.assetPattern = assetPattern
        self.notes = notes
    }
}

/// Root document of `engines-catalog.json`.
public struct EngineCatalog: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let entries: [EngineCatalogEntry]

    public init(schemaVersion: Int = 1, entries: [EngineCatalogEntry]) {
        self.schemaVersion = schemaVersion
        self.entries = entries
    }
}

/// Errors thrown when loading or resolving entries from the engine catalog.
public enum EngineCatalogError: Error, LocalizedError, Sendable {
    case catalogNotFound(URL)
    case noDownloadSource(entryID: String)
    case githubAPIError(statusCode: Int, repo: String)
    case matchingAssetNotFound(repo: String, pattern: String)

    public var errorDescription: String? {
        switch self {
        case .catalogNotFound(let url):
            return "Catálogo de engines não encontrado em \(url.path)."
        case .noDownloadSource(let id):
            return "Entrada '\(id)' não possui downloadURL nem githubRepo configurado."
        case .githubAPIError(let code, let repo):
            return "GitHub Releases API retornou HTTP \(code) para '\(repo)'."
        case .matchingAssetNotFound(let repo, let pattern):
            return "Nenhum asset compatível com '\(pattern)' encontrado na última release de '\(repo)'."
        }
    }
}

/// Loads `engines-catalog.json` and resolves GitHub Release asset URLs.
public struct EngineCatalogStore: Sendable {
    public let catalogURL: URL

    public init(catalogURL: URL) {
        self.catalogURL = catalogURL
    }

    public init(recipesDirectory: URL) {
        self.catalogURL = recipesDirectory.appendingPathComponent("engines-catalog.json", isDirectory: false)
    }

    public func loadCatalog() throws -> EngineCatalog {
        guard FileManager.default.fileExists(atPath: catalogURL.path) else {
            throw EngineCatalogError.catalogNotFound(catalogURL)
        }
        let data = try Data(contentsOf: catalogURL)
        return try JSONDecoder().decode(EngineCatalog.self, from: data)
    }

    public func entry(id: String) throws -> EngineCatalogEntry? {
        try loadCatalog().entries.first { $0.id == id }
    }

    /// Resolves the concrete download URL (either `entry.downloadURL` or latest GitHub release asset).
    public func resolveDownloadURL(for entry: EngineCatalogEntry) async throws -> URL {
        if let direct = entry.downloadURL {
            return direct
        }
        guard let repo = entry.githubRepo, !repo.isEmpty else {
            throw EngineCatalogError.noDownloadSource(entryID: entry.id)
        }
        guard let apiURL = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else {
            throw EngineCatalogError.noDownloadSource(entryID: entry.id)
        }

        var request = URLRequest(url: apiURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Licour/0.1", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw EngineCatalogError.githubAPIError(statusCode: http.statusCode, repo: repo)
        }

        struct GitHubAsset: Decodable {
            let name: String
            let browser_download_url: URL
        }
        struct GitHubRelease: Decodable {
            let assets: [GitHubAsset]
        }

        let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
        let pattern = entry.assetPattern ?? ".*"
        let regex = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])

        let matchingAssets = release.assets.filter { asset in
            let range = NSRange(asset.name.startIndex..<asset.name.endIndex, in: asset.name)
            return regex.firstMatch(in: asset.name, range: range) != nil
        }

        if let latestAsset = matchingAssets.sorted(by: {
            $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }).last {
            return latestAsset.browser_download_url
        }

        throw EngineCatalogError.matchingAssetNotFound(repo: repo, pattern: pattern)
    }
}
