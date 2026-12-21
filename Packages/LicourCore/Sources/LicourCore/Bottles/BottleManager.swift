import Foundation

/// Errors thrown by `BottleManager`.
public enum BottleManagerError: Error, LocalizedError, Sendable {
    case invalidBottleName(String)
    case duplicateBottleName(String)
    case bottleNotFound(String)
    case directoryAlreadyContainsBottle(URL)
    case externalLocationUnavailable(URL)
    case bottleBusy(URL)
    case architectureMismatch(bottle: EngineArchitecture, engine: EngineArchitecture)

    public var errorDescription: String? {
        switch self {
        case .invalidBottleName(let name):
            return "Invalid bottle name: '\(name)'."
        case .duplicateBottleName(let name):
            return "A bottle named '\(name)' already exists."
        case .bottleNotFound(let query):
            return "Bottle '\(query)' not found."
        case .directoryAlreadyContainsBottle(let url):
            return "Directory already contains a Licour bottle: \(url.path)"
        case .externalLocationUnavailable(let url):
            return "Bottle directory is not accessible on disk (SSD unmounted?): \(url.path)"
        case .bottleBusy(let url):
            return "Close Steam, games, and other Wine processes before moving this bottle to Trash: \(url.path)"
        case .architectureMismatch(let bottle, let engine):
            return "This bottle was created with an \(bottle.displayName) engine and cannot switch to an \(engine.displayName) engine. Create a new bottle with that engine instead."
        }
    }
}

/// Lightweight entry persisted in `bottles.json` so external-disk bottles remain tracked when unmounted.
public struct BottleIndexEntry: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var path: URL
    public var isExternalLocation: Bool

    public init(id: UUID, name: String, path: URL, isExternalLocation: Bool) {
        self.id = id
        self.name = name
        self.path = path
        self.isExternalLocation = isExternalLocation
    }
}

/// Bottle paired with disk accessibility status (handles unmounted external drives gracefully).
public struct BottleStatus: Sendable, Equatable, Identifiable {
    public let bottle: Bottle
    public let isAccessibleOnDisk: Bool

    public var id: UUID { bottle.id }

    public init(bottle: Bottle, isAccessibleOnDisk: Bool) {
        self.bottle = bottle
        self.isAccessibleOnDisk = isAccessibleOnDisk
    }
}

/// Manages creation, indexing, configuration, and deletion of Wine bottles (`WINEPREFIX`).
public actor BottleManager {
    public static let metadataFilename = "licour-bottle.json"
    public let paths: LicourPaths
    private let trash: @Sendable (URL) throws -> Void
    private let wineIsIdle: @Sendable () -> Bool

    public init(paths: LicourPaths = LicourPaths()) {
        self.init(paths: paths, trash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) },
                  wineIsIdle: Self.noWineServersRunning)
    }

    init(paths: LicourPaths, trash: @escaping @Sendable (URL) throws -> Void,
         wineIsIdle: @escaping @Sendable () -> Bool = { true }) {
        self.paths = paths
        self.trash = trash
        self.wineIsIdle = wineIsIdle
    }

    /// A wineserver can outlive the monitored launcher or belong to another Licour instance.
    /// If we cannot establish that Wine is idle, do not move the directory.
    private static func noWineServersRunning() -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        process.arguments = ["-i", "wineserver"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationReason == .exit && process.terminationStatus == 1
    }

    // MARK: - Queries

    public func listBottleStatuses() throws -> [BottleStatus] {
        let entries = try loadIndex()
        let fm = FileManager.default
        var statuses: [BottleStatus] = []

        for entry in entries {
            let metadataURL = entry.path.appendingPathComponent(Self.metadataFilename, isDirectory: false)
            if fm.fileExists(atPath: entry.path.path), fm.fileExists(atPath: metadataURL.path),
               let loaded = try? decodeBottle(at: metadataURL) {
                statuses.append(BottleStatus(bottle: loaded, isAccessibleOnDisk: true))
            } else {
                let accessible = fm.fileExists(atPath: entry.path.path)
                let fallback = Bottle(
                    id: entry.id,
                    name: entry.name,
                    path: entry.path,
                    isExternalLocation: entry.isExternalLocation
                )
                statuses.append(BottleStatus(bottle: fallback, isAccessibleOnDisk: accessible))
            }
        }

        return statuses.sorted {
            $0.bottle.name.localizedCaseInsensitiveCompare($1.bottle.name) == .orderedAscending
        }
    }

    public func listBottles() throws -> [Bottle] {
        try listBottleStatuses().map(\.bottle)
    }

    public func bottle(idOrName: String) throws -> Bottle? {
        let trimmed = idOrName.trimmingCharacters(in: .whitespacesAndNewlines)
        let statuses = try listBottleStatuses()
        if let uuid = UUID(uuidString: trimmed) {
            return statuses.first { $0.bottle.id == uuid }?.bottle
        }
        return statuses.first {
            $0.bottle.name.localizedCaseInsensitiveCompare(trimmed) == .orderedSame
        }?.bottle
    }

    // MARK: - Mutations

    public func createBottle(
        name: String,
        customDirectory: URL? = nil,
        recipe: BottleRecipe? = nil,
        engineID: String? = nil
    ) throws -> Bottle {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw BottleManagerError.invalidBottleName(name)
        }

        var index = try loadIndex()
        if index.contains(where: { $0.name.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame }) {
            throw BottleManagerError.duplicateBottleName(trimmedName)
        }

        let fm = FileManager.default
        let isExternal = customDirectory != nil
        let targetURL: URL
        if let customDirectory {
            targetURL = customDirectory.standardizedFileURL
            try validateBottleLocation(targetURL)
        } else {
            let slug = Self.slugify(trimmedName)
            var candidate = paths.bottlesDirectory.appendingPathComponent(slug, isDirectory: true)
            if fm.fileExists(atPath: candidate.path) {
                candidate = paths.bottlesDirectory.appendingPathComponent(
                    "\(slug)-\(UUID().uuidString.prefix(6).lowercased())",
                    isDirectory: true
                )
            }
            targetURL = candidate.standardizedFileURL
        }

        let metadataURL = targetURL.appendingPathComponent(Self.metadataFilename, isDirectory: false)
        if fm.fileExists(atPath: metadataURL.path) {
            throw BottleManagerError.directoryAlreadyContainsBottle(targetURL)
        }

        try fm.createDirectory(at: targetURL, withIntermediateDirectories: true)
        let driveCURL = targetURL.appendingPathComponent("drive_c", isDirectory: true)
        if !fm.fileExists(atPath: driveCURL.path) {
            try fm.createDirectory(at: driveCURL, withIntermediateDirectories: true)
        }

        var config = recipe?.makeConfiguration(engineID: engineID)
            ?? BottleConfiguration(engineID: engineID)
        if let engineID {
            config.engineArchitecture = installedEngineArchitecture(id: engineID)
        }

        let now = Date()
        let bottle = Bottle(
            name: trimmedName,
            path: targetURL,
            isExternalLocation: isExternal,
            recipeID: recipe?.id,
            configuration: config,
            createdAt: now,
            updatedAt: now
        )

        try encodeBottle(bottle, to: metadataURL)

        index.append(
            BottleIndexEntry(
                id: bottle.id,
                name: bottle.name,
                path: bottle.path,
                isExternalLocation: bottle.isExternalLocation
            )
        )
        try saveIndex(index)
        return bottle
    }

    @discardableResult
    public func updateBottle(_ bottle: Bottle) throws -> Bottle {
        let fm = FileManager.default
        guard fm.fileExists(atPath: bottle.path.path) else {
            throw BottleManagerError.externalLocationUnavailable(bottle.path)
        }

        var index = try loadIndex()
        guard let idx = index.firstIndex(where: { $0.id == bottle.id }) else {
            throw BottleManagerError.bottleNotFound(bottle.id.uuidString)
        }
        if index[idx].path.path != bottle.path.path {
            try validateBottleLocation(bottle.path)
        }

        var updated = bottle
        updated.updatedAt = Date()

        let metadataURL = updated.path.appendingPathComponent(Self.metadataFilename, isDirectory: false)
        let stored = try? decodeBottle(at: metadataURL)
        if let newEngineID = bottle.configuration.engineID, newEngineID != stored?.configuration.engineID,
           let newArchitecture = installedEngineArchitecture(id: newEngineID) {
            let current = (stored ?? bottle).configuration.effectiveEngineArchitecture
            let initialized = fm.fileExists(atPath: bottle.driveCURL.appendingPathComponent("windows").path)
            if initialized, current != newArchitecture {
                throw BottleManagerError.architectureMismatch(bottle: current, engine: newArchitecture)
            }
            updated.configuration.engineArchitecture = newArchitecture
        }
        try encodeBottle(updated, to: metadataURL)

        index[idx].name = updated.name
        index[idx].path = updated.path
        index[idx].isExternalLocation = updated.isExternalLocation
        try saveIndex(index)

        return updated
    }

    public func unregisterBottle(id: UUID) throws {
        try removeBottle(id: id, trashExpectedPath: nil)
    }

    func trashBottle(id: UUID, expectedPath: URL) throws {
        try removeBottle(id: id, trashExpectedPath: expectedPath)
    }

    private func removeBottle(id: UUID, trashExpectedPath: URL?) throws {
        var index = try loadIndex()
        guard let idx = index.firstIndex(where: { $0.id == id }) else {
            throw BottleManagerError.bottleNotFound(id.uuidString)
        }

        let entry = index[idx]
        if let trashExpectedPath {
            guard entry.path.path == trashExpectedPath.path, entry.path.path != "/",
                  try CleanupService.isSafeDirectory(entry.path),
                  try !StoragePath.contains(entry.path, paths.baseDirectory),
                  try !StoragePath.contains(entry.path, FileManager.default.homeDirectoryForCurrentUser) else {
                throw CleanupError.unsafePath(entry.path)
            }
            // Endpoint ancestry misses intermediate symlink hops. Refuse to trash
            // anything while another registration's directory cannot be verified.
            for other in index where other.id != id {
                guard try CleanupService.isSafeDirectory(other.path),
                      try !StoragePath.overlaps(entry.path, other.path) else {
                    throw CleanupError.unsafePath(entry.path)
                }
            }
            let metadata = entry.path.appendingPathComponent(Self.metadataFilename)
            let attrs = try FileManager.default.attributesOfItem(atPath: metadata.path)
            guard attrs[.type] as? FileAttributeType == .typeRegular,
                  try decodeBottle(at: metadata).id == id else {
                throw CleanupError.unsafePath(entry.path)
            }
            guard wineIsIdle() else { throw BottleManagerError.bottleBusy(entry.path) }
            try trash(entry.path)
        }
        index.remove(at: idx)
        try saveIndex(index)
    }

    // MARK: - Persistence Helpers

    /// Architecture of an installed engine, or nil if the engine is not in `engines.json`.
    private func installedEngineArchitecture(id: String) -> EngineArchitecture? {
        (try? EngineManager.readEngines(paths: paths))?.first { $0.id == id }?.effectiveArchitecture
    }

    private func validateBottleLocation(_ url: URL) throws {
        if try StoragePath.overlaps(url, paths.cacheDirectory) { throw CleanupError.unsafePath(url) }
    }

    private func loadIndex() throws -> [BottleIndexEntry] {
        try Self.readIndex(paths: paths)
    }

    static func readIndex(paths: LicourPaths) throws -> [BottleIndexEntry] {
        let data: Data
        do {
            data = try Data(contentsOf: paths.bottlesIndexFile)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
        return try JSONDecoder().decode([BottleIndexEntry].self, from: data)
    }

    private func saveIndex(_ entries: [BottleIndexEntry]) throws {
        try FileManager.default.createDirectory(at: paths.baseDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(entries)
        try data.write(to: paths.bottlesIndexFile, options: .atomic)
    }

    private func decodeBottle(at url: URL) throws -> Bottle {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Bottle.self, from: data)
    }

    private func encodeBottle(_ bottle: Bottle, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(bottle)
        try data.write(to: url, options: .atomic)
    }

    private static func slugify(_ input: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let mapped = input.lowercased().unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(mapped)
            .split(separator: "-")
            .joined(separator: "-")
        return collapsed.isEmpty ? "bottle" : collapsed
    }
}
