import Foundation

public enum BottleAssetReuseError: Error, LocalizedError, Sendable {
    case sameBottle
    case sourceMissing(URL)
    case destinationMissing(URL)
    case cloneFailed(String)

    public var errorDescription: String? {
        switch self {
        case .sameBottle:
            return "Source and destination bottles must be different."
        case .sourceMissing(let url):
            return "Source bottle directory not found: \(url.path)"
        case .destinationMissing(let url):
            return "Destination bottle directory not found: \(url.path)"
        case .cloneFailed(let detail):
            return "Failed to reuse bottle assets: \(detail)"
        }
    }
}

public struct BottleLayerMetadata: Codable, Sendable, Equatable {
    public let baseBottleID: UUID
    public let baseBottleName: String
    public let clonedAt: Date
    public let steamCloned: Bool
    public let appDataItemsCloned: [String]
    public let usedAPFSClone: Bool
}

public struct BottleReuseReport: Sendable, Equatable {
    public let steamCloned: Bool
    public let appDataItemsCloned: [String]
    public let usedAPFSClone: Bool

    public init(steamCloned: Bool, appDataItemsCloned: [String], usedAPFSClone: Bool) {
        self.steamCloned = steamCloned
        self.appDataItemsCloned = appDataItemsCloned
        self.usedAPFSClone = usedAPFSClone
    }

    public var summary: String {
        var parts: [String] = []
        if steamCloned { parts.append("Steam client + login/config") }
        if !appDataItemsCloned.isEmpty { parts.append("\(appDataItemsCloned.count) game AppData folder(s)") }
        let mode = usedAPFSClone ? "APFS CoW (0 B)" : "copy"
        return parts.isEmpty ? "no reusable items found" : "\(parts.joined(separator: " + ")) via \(mode)"
    }
}

/// Reuses Steam client binaries, login/config, shared library registration, and non-OS game AppData
/// across bottles using instant APFS Copy-on-Write clones (`cp -cR`, 0 extra disk bytes).
///
/// Strictly architecture-safe (`x86_64` <-> `arm64`): never touches `drive_c/windows` or `.reg` files.
public struct BottleAssetReuseService: Sendable {
    private static let ignoredAppDataDirs: Set<String> = [
        "microsoft", "wine", "steam", "temp", "crashdumps", "d3dscache",
        "nvidia", "amd", "intel", "cef", "valve", "packages", "programs"
    ]

    public init() {}

    /// Reuses Steam and game AppData from `source` into `destination` via APFS CoW cloning.
    public func reuseAssets(
        from source: Bottle,
        to destination: Bottle,
        overwriteSteam: Bool = false
    ) throws -> BottleReuseReport {
        guard source.id != destination.id,
              source.path.standardizedFileURL != destination.path.standardizedFileURL else {
            throw BottleAssetReuseError.sameBottle
        }
        let fm = FileManager.default
        guard fm.fileExists(atPath: source.driveCURL.path) else {
            throw BottleAssetReuseError.sourceMissing(source.driveCURL)
        }
        guard fm.fileExists(atPath: destination.driveCURL.path) else {
            throw BottleAssetReuseError.destinationMissing(destination.driveCURL)
        }

        var usedAPFS = false
        var steamCloned = false

        // 1. Reuse Steam client installation (`drive_c/Program Files (x86)/Steam`)
        let srcSteam = source.defaultSteamDirectoryURL
        let dstSteam = destination.defaultSteamDirectoryURL
        let srcHasSteam = fm.fileExists(atPath: srcSteam.appendingPathComponent("steam.exe").path)
        let dstHasSteam = fm.fileExists(atPath: dstSteam.appendingPathComponent("steam.exe").path)

        if srcHasSteam && (!dstHasSteam || overwriteSteam) {
            try fm.createDirectory(at: dstSteam.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: dstSteam.path) {
                try fm.removeItem(at: dstSteam)
            }
            let apfs = try cloneDirectory(from: srcSteam, to: dstSteam)
            usedAPFS = usedAPFS || apfs
            steamCloned = true
            cleanEphemeralSteamFiles(in: dstSteam)
        }

        // 2. Reuse non-OS game AppData (`LocalLow`, `Roaming`, `Saved Games`) across user profile names
        //    (e.g. `crossover` on x86_64 Licour Wine -> `tamiosso` on ARM64 MetalSharp-Wine).
        var clonedAppData: [String] = []
        if let srcUserDir = resolvePrimaryUserProfile(in: source.driveCURL),
           let dstUserDir = resolvePrimaryUserProfile(in: destination.driveCURL, createIfMissing: true) {
            for rel in ["AppData/LocalLow", "AppData/Roaming", "Saved Games"] {
                let srcSub = srcUserDir.appendingPathComponent(rel, isDirectory: true)
                let dstSub = dstUserDir.appendingPathComponent(rel, isDirectory: true)
                guard let children = try? fm.contentsOfDirectory(at: srcSub, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
                    continue
                }
                for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                    let name = child.lastPathComponent
                    if Self.ignoredAppDataDirs.contains(name.lowercased()) {
                        continue
                    }
                    let dstChild = dstSub.appendingPathComponent(name, isDirectory: false)
                    if fm.fileExists(atPath: dstChild.path) {
                        continue
                    }
                    try fm.createDirectory(at: dstSub, withIntermediateDirectories: true)
                    let apfs = try cloneDirectory(from: child, to: dstChild)
                    usedAPFS = usedAPFS || apfs
                    clonedAppData.append("\(rel)/\(name)")
                }
            }
        }

        if steamCloned || !clonedAppData.isEmpty {
            let meta = BottleLayerMetadata(
                baseBottleID: source.id,
                baseBottleName: source.name,
                clonedAt: Date(),
                steamCloned: steamCloned,
                appDataItemsCloned: clonedAppData,
                usedAPFSClone: usedAPFS
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(meta) {
                try? data.write(to: destination.path.appendingPathComponent("licour-layer.json"), options: .atomic)
            }
        }

        return BottleReuseReport(
            steamCloned: steamCloned,
            appDataItemsCloned: clonedAppData,
            usedAPFSClone: usedAPFS
        )
    }

    /// Reads the APFS layer inheritance metadata for `bottle`, if it was seeded from another bottle.
    public static func layerMetadata(for bottle: Bottle) -> BottleLayerMetadata? {
        let url = bottle.path.appendingPathComponent("licour-layer.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(BottleLayerMetadata.self, from: data)
    }

    private func cleanEphemeralSteamFiles(in steamDir: URL) {
        let fm = FileManager.default
        for rel in ["logs", "dumps", ".crash", "steam.pid"] {
            let p = steamDir.appendingPathComponent(rel)
            if fm.fileExists(atPath: p.path) {
                try? fm.removeItem(at: p)
            }
        }
    }

    /// Picks the active Windows user profile directory inside `drive_c/users`.
    func resolvePrimaryUserProfile(in driveC: URL, createIfMissing: Bool = false) -> URL? {
        let fm = FileManager.default
        let usersDir = driveC.appendingPathComponent("users", isDirectory: true)
        guard let entries = try? fm.contentsOfDirectory(at: usersDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return nil
        }
        let systemUsers: Set<String> = ["public", "default", "all users"]
        let candidates = entries.filter { url in
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return isDir && !systemUsers.contains(url.lastPathComponent.lowercased())
        }
        if candidates.isEmpty {
            if createIfMissing {
                let fallback = usersDir.appendingPathComponent(NSUserName(), isDirectory: true)
                try? fm.createDirectory(at: fallback, withIntermediateDirectories: true)
                return fallback
            }
            return nil
        }
        if candidates.count == 1 {
            return candidates[0]
        }
        // Prefer whichever profile holds more game data inside AppData/LocalLow + Roaming
        func score(_ dir: URL) -> Int {
            ["AppData/LocalLow", "AppData/Roaming"].reduce(0) { acc, sub in
                let items = (try? fm.contentsOfDirectory(atPath: dir.appendingPathComponent(sub).path)) ?? []
                let filtered = items.filter { !Self.ignoredAppDataDirs.contains($0.lowercased()) }
                return acc + filtered.count
            }
        }
        return candidates.sorted {
            let s0 = score($0), s1 = score($1)
            if s0 != s1 { return s0 > s1 }
            return $0.lastPathComponent == "crossover"
        }.first
    }

    private func cloneDirectory(from src: URL, to dst: URL) throws -> Bool {
        // Try instant APFS copy-on-write clone first (`cp -cR`), falling back to regular copy on non-APFS.
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/cp")
        proc.arguments = ["-cR", src.path, dst.path]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus == 0 {
            return true
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: dst.path) {
            try? fm.removeItem(at: dst)
        }
        do {
            try fm.copyItem(at: src, to: dst)
            return false
        } catch {
            throw BottleAssetReuseError.cloneFailed(error.localizedDescription)
        }
    }
}
