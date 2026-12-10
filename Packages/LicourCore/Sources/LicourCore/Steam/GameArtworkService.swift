import Foundation
import ImageIO

public enum GameArtwork {
    public enum Kind: String, Sendable, CaseIterable {
        case header = "header.jpg"
        case capsule = "library_600x900.jpg"
        case hero = "library_hero.jpg"
        case logo = "logo.png"
    }

    public static func remoteURL(appID: Int, kind: Kind) -> URL {
        URL(string: "https://cdn.cloudflare.steamstatic.com/steam/apps/\(appID)/\(kind.rawValue)")!
    }
}

public actor GameArtworkService {
    public typealias Fetch = @Sendable (URL) async throws -> Data
    private let root: URL
    private let fetch: Fetch

    public init(paths: LicourPaths, fetch: Fetch? = nil) {
        root = paths.cacheDirectory.appendingPathComponent("Artwork", isDirectory: true)
        self.fetch = fetch ?? Self.download
    }

    public nonisolated func localURL(appID: Int, kind: GameArtwork.Kind) -> URL {
        root.appendingPathComponent(String(appID), isDirectory: true).appendingPathComponent(kind.rawValue)
    }

    public func artwork(appID: Int, kind: GameArtwork.Kind, steamDirectory: URL? = nil) async throws -> URL? {
        guard appID > 0 else { return nil }
        if let steamDirectory, let local = Self.steamArtwork(appID: appID, kind: kind, in: steamDirectory) {
            return local
        }
        let local = localURL(appID: appID, kind: kind)
        guard cachePathIsSafe(local) else { return nil }
        if Self.isValidFile(local, kind: kind) { return local }
        guard let data = try? await fetch(GameArtwork.remoteURL(appID: appID, kind: kind)),
              !Task.isCancelled, Self.isValid(data, kind: kind) else { return nil }
        // Recheck after awaiting: another card may have populated the same entry.
        guard cachePathIsSafe(local) else { return nil }
        if Self.isValidFile(local, kind: kind) { return local }
        try makeRoom(for: local)
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: local, options: .atomic)
        return local
    }

    private func cachePathIsSafe(_ file: URL) -> Bool {
        let fm = FileManager.default
        return [root.deletingLastPathComponent(), root, file.deletingLastPathComponent(), file].allSatisfy {
            (try? fm.destinationOfSymbolicLink(atPath: $0.path)) == nil
        }
    }

    private static func steamArtwork(appID: Int, kind: GameArtwork.Kind, in steamDirectory: URL) -> URL? {
        let cache = steamDirectory.appendingPathComponent("appcache/librarycache", isDirectory: true)
        let game = cache.appendingPathComponent(String(appID), isDirectory: true)
        let names = kind == .header ? ["library_header.jpg", kind.rawValue] : [kind.rawValue]
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        let subdirectories = ((try? FileManager.default.contentsOfDirectory(at: game, includingPropertiesForKeys: Array(keys))) ?? [])
            .compactMap { url -> (URL, Date)? in
                let hash = url.lastPathComponent
                guard hash.utf8.count == 40, hash.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                      let values = try? url.resourceValues(forKeys: keys),
                      values.isDirectory == true, values.isSymbolicLink != true else { return nil }
                return (url, values.contentModificationDate ?? .distantPast)
            }
            .sorted { $0.1 == $1.1 ? $0.0.path < $1.0.path : $0.1 > $1.1 }
        for directory in [game] + subdirectories.map(\.0) {
            for name in names {
                let file = directory.appendingPathComponent(name)
                if isValidFile(file, kind: kind) { return file }
            }
        }
        // Older clients used an AppID-qualified filename in the cache root.
        return names.lazy.map { cache.appendingPathComponent("\(appID)_\($0)") }
            .first { isValidFile($0, kind: kind) }
    }

    // At most 64 files, each no larger than 8 MiB. Limit decoded dimensions separately.
    private static let maxBytes = 8 * 1024 * 1024
    private static let maxEntries = 64

    private func makeRoom(for incoming: URL) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: root.path) else { return }
        let directoryKeys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        let fileKeys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
        var entries: [(URL, Date)] = []
        for directory in try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(directoryKeys)) {
            guard let id = Int(directory.lastPathComponent), id > 0, String(id) == directory.lastPathComponent,
                  let info = try? directory.resourceValues(forKeys: directoryKeys),
                  info.isDirectory == true, info.isSymbolicLink != true else { continue }
            for kind in GameArtwork.Kind.allCases {
                let file = directory.appendingPathComponent(kind.rawValue)
                guard file.path != incoming.path,
                      let info = try? file.resourceValues(forKeys: fileKeys),
                      info.isRegularFile == true, info.isSymbolicLink != true else { continue }
                entries.append((file, info.contentModificationDate ?? .distantPast))
            }
        }
        let ordered = entries.sorted { $0.1 == $1.1 ? $0.0.path < $1.0.path : $0.1 < $1.1 }
        for (file, _) in ordered.prefix(max(0, entries.count - Self.maxEntries + 1)) {
            try fm.removeItem(at: file)
            let directory = file.deletingLastPathComponent()
            _ = rmdir(directory.path) // Empty directories only; never delete other contents.
        }
    }

    private static func isValidFile(_ url: URL, kind: GameArtwork.Kind) -> Bool {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, size > 0, size <= maxBytes,
              let data = try? Data(contentsOf: url) else { return false }
        return isValid(data, kind: kind)
    }

    private static func isValid(_ data: Data, kind: GameArtwork.Kind) -> Bool {
        guard !data.isEmpty, data.count <= maxBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source),
              (type as String) == (kind == .logo ? "public.png" : "public.jpeg"),
              CGImageSourceGetCount(source) == 1,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, (1...4096).contains(width),
              let height = properties[kCGImagePropertyPixelHeight] as? Int, (1...4096).contains(height),
              CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) != nil
        else { return false }
        return CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 20
        return URLSession(configuration: config)
    }()

    private static func download(_ url: URL) async throws -> Data {
        let (bytes, response) = try await session.bytes(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              response.expectedContentLength <= Int64(maxBytes) else {
            bytes.task.cancel()
            throw URLError(.badServerResponse)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maxBytes else {
                bytes.task.cancel()
                throw URLError(.dataLengthExceedsMaximum)
            }
            data.append(byte)
        }
        return data
    }
}
