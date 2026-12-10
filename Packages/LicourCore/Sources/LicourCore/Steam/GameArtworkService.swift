import Darwin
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
        if let steamDirectory, let local = Self.steamArtwork(appID: appID, names: Self.steamNames(for: kind), in: steamDirectory) {
            return local
        }
        let local = localURL(appID: appID, kind: kind)
        if hasCachedArtwork(appID: appID, kind: kind) { return local }
        guard let data = try? await fetch(GameArtwork.remoteURL(appID: appID, kind: kind)),
              !Task.isCancelled, Self.isValid(data, kind: kind) else { return nil }
        return try store(data, appID: appID, kind: kind) ? local : nil
    }

    /// Local-only: creating a shortcut should not wait on Steam's CDN.
    public func shortcutArtwork(appID: Int, steamDirectory: URL?) -> [URL] {
        guard appID > 0 else { return [] }
        let kinds: [GameArtwork.Kind] = [.capsule, .header]
        var entries: [URL] = []
        if let steamDirectory {
            for names in [["icon.jpg", "icon.png"]] + kinds.map(Self.steamNames) {
                if let file = Self.steamArtwork(appID: appID, names: names, in: steamDirectory) {
                    entries.append(file)
                }
            }
        }
        return entries + kinds.filter { hasCachedArtwork(appID: appID, kind: $0) }
            .map { localURL(appID: appID, kind: $0) }
    }

    private static func steamNames(for kind: GameArtwork.Kind) -> [String] {
        kind == .header ? ["library_header.jpg", kind.rawValue] : [kind.rawValue]
    }

    private static func steamArtwork(appID: Int, names: [String], in steamDirectory: URL) -> URL? {
        let cache = steamDirectory.appendingPathComponent("appcache/librarycache", isDirectory: true)
        let game = cache.appendingPathComponent(String(appID), isDirectory: true)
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
                if isValidSteamFile(file) { return file }
            }
        }
        // Older clients used an AppID-qualified filename in the cache root.
        return names.lazy.map { cache.appendingPathComponent("\(appID)_\($0)") }
            .first { isValidSteamFile($0) }
    }

    // At most 64 files, each no larger than 8 MiB. Limit decoded dimensions separately.
    private static let maxBytes = 8 * 1024 * 1024
    private static let maxEntries = 64
    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

    private func openCache(create: Bool) -> Int32 {
        guard root.isFileURL, root.path.hasPrefix("/") else { return -1 }
        let components = root.path.split(separator: "/")
        guard !components.contains("."), !components.contains("..") else { return -1 }
        var fd = open("/", Self.directoryFlags)
        for component in components where fd >= 0 {
            let next = Self.openDirectory(String(component), in: fd, create: create)
            close(fd)
            fd = next
        }
        return fd
    }

    private static func openDirectory(_ name: String, in parent: Int32, create: Bool = false) -> Int32 {
        let fd = openat(parent, name, directoryFlags)
        guard fd < 0, errno == ENOENT, create else { return fd }
        guard mkdirat(parent, name, 0o700) == 0 || errno == EEXIST else { return -1 }
        return openat(parent, name, directoryFlags)
    }

    private func hasCachedArtwork(appID: Int, kind: GameArtwork.Kind) -> Bool {
        let cache = openCache(create: false)
        guard cache >= 0 else { return false }
        defer { close(cache) }
        let game = Self.openDirectory(String(appID), in: cache)
        guard game >= 0 else { return false }
        defer { close(game) }
        return Self.isValidCachedArtwork(kind, in: game)
    }

    private static func isValidCachedArtwork(_ kind: GameArtwork.Kind, in directory: Int32) -> Bool {
        let fd = openat(directory, kind.rawValue, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return false }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_size > 0, info.st_size <= maxBytes,
              let data = try? file.read(upToCount: maxBytes + 1) else { return false }
        return isValid(data, kind: kind)
    }

    private func store(_ data: Data, appID: Int, kind: GameArtwork.Kind) throws -> Bool {
        let cache = openCache(create: true)
        guard cache >= 0 else { return false }
        defer { close(cache) }
        // Serialize admission across service instances, without ever evicting existing files.
        guard flock(cache, LOCK_EX | LOCK_NB) == 0 else { return false }
        defer { flock(cache, LOCK_UN) }
        let name = String(appID)
        var game = Self.openDirectory(name, in: cache)
        if game < 0 {
            guard errno == ENOENT, Self.cacheHasRoom(in: cache) else { return false }
            game = Self.openDirectory(name, in: cache, create: true)
        }
        guard game >= 0 else { return false }
        defer { close(game) }
        let destination = kind.rawValue
        var original = stat()
        let replacing = fstatat(game, destination, &original, AT_SYMLINK_NOFOLLOW) == 0
        if replacing {
            guard original.st_mode & S_IFMT == S_IFREG else { return false }
            if Self.isValidCachedArtwork(kind, in: game) { return true }
        } else {
            guard errno == ENOENT, Self.cacheHasRoom(in: cache) else { return false }
        }

        // Stage beside the destination, so readers see only the complete image.
        let temporary = ".artwork-\(UUID().uuidString).tmp"
        let fd = openat(game, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return false }
        var published = false
        defer { if !published { _ = unlinkat(game, temporary, 0) } }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try file.write(contentsOf: data)
        try file.close()
        if replacing {
            var current = stat()
            guard fstatat(game, destination, &current, AT_SYMLINK_NOFOLLOW) == 0,
                  current.st_mode & S_IFMT == S_IFREG,
                  current.st_dev == original.st_dev, current.st_ino == original.st_ino else { return false }
            // renameat replaces a directory entry; it never follows its final component.
            published = renameat(game, temporary, game, destination) == 0
        } else {
            published = renameatx_np(game, temporary, game, destination, UInt32(RENAME_EXCL)) == 0
        }
        return published
    }

    private static func cacheHasRoom(in cache: Int32) -> Bool {
        let scan = openat(cache, ".", directoryFlags)
        guard scan >= 0 else { return false }
        guard let directory = fdopendir(scan) else { close(scan); return false }
        defer { closedir(directory) }
        var count = 0
        while true {
            errno = 0
            guard let entry = readdir(directory) else { return errno == 0 }
            let length = Int(entry.pointee.d_namlen)
            let name = withUnsafeBytes(of: &entry.pointee.d_name) {
                String(decoding: $0.prefix(length), as: UTF8.self)
            }
            guard let id = Int(name), id > 0, String(id) == name else { continue }
            let game = openDirectory(name, in: cache)
            guard game >= 0 else { continue }
            defer { close(game) }
            for kind in GameArtwork.Kind.allCases {
                var info = stat()
                if fstatat(game, kind.rawValue, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & S_IFMT == S_IFREG {
                    count += 1
                    if count >= maxEntries { return false }
                }
            }
        }
    }

    private static func isValidSteamFile(_ url: URL) -> Bool {
        guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, size > 0, size <= maxBytes,
              let data = try? Data(contentsOf: url) else { return false }
        return isValid(data, kind: url.pathExtension == "png" ? .logo : .header)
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
