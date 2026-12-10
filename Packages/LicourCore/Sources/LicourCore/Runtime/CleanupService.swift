import Darwin
import Foundation

public enum CleanupCache: String, CaseIterable, Identifiable, Sendable {
    case installers = "Installers"
    case artwork = "Artwork"

    public var id: Self { self }
}

public enum CleanupError: LocalizedError {
    case unsafePath(URL)

    public var errorDescription: String? {
        switch self {
        case .unsafePath(let url): return "Unsafe storage location: \(url.path)"
        }
    }
}

public struct CleanupService: Sendable {
    private let paths: LicourPaths

    public init(paths: LicourPaths) { self.paths = paths }

    public func directory(for cache: CleanupCache) -> URL {
        paths.cacheDirectory.appendingPathComponent(cache.rawValue, isDirectory: true)
    }

    public func bytes(in cache: CleanupCache) throws -> Int64 {
        try inspectCache(cache, clear: false)
    }

    public func clear(_ cache: CleanupCache) throws {
        _ = try inspectCache(cache, clear: true)
    }

    private struct Artifact {
        let folder: String?
        let folderInfo: stat?
        let name: String
        let info: stat
    }

    private func inspectCache(_ cache: CleanupCache, clear: Bool) throws -> Int64 {
        let target = directory(for: cache)
        guard let rootFD = try Self.openDirectory(target) else { return 0 }
        defer { _ = Darwin.close(rootFD) }
        for entry in try BottleManager.readIndex(paths: paths) {
            if try StoragePath.overlaps(target, entry.path) { throw CleanupError.unsafePath(entry.path) }
        }

        var artifacts: [Artifact] = []
        for child in try FileManager.default.contentsOfDirectory(at: target, includingPropertiesForKeys: nil) {
            let name = child.lastPathComponent
            guard let info = try Self.entryInfo(rootFD, name) else { continue }
            let type = info.st_mode & S_IFMT
            if type == S_IFLNK { throw CleanupError.unsafePath(child) }
            switch cache {
            case .installers:
                if type == S_IFREG, ["exe", "msi"].contains(child.pathExtension.lowercased()) {
                    artifacts.append(Artifact(folder: nil, folderInfo: nil, name: name, info: info))
                }
            case .artwork:
                guard type == S_IFDIR, let id = Int(name), id > 0, String(id) == name else { continue }
                let fd = try Self.openChild(rootFD, name, matching: info, target: target)
                defer { _ = Darwin.close(fd) }
                for kind in GameArtwork.Kind.allCases {
                    guard let file = try Self.entryInfo(fd, kind.rawValue) else { continue }
                    let fileType = file.st_mode & S_IFMT
                    if fileType == S_IFLNK { throw CleanupError.unsafePath(child.appendingPathComponent(kind.rawValue)) }
                    if fileType == S_IFREG {
                        artifacts.append(Artifact(folder: name, folderInfo: info, name: kind.rawValue, info: file))
                    }
                }
            }
        }
        if clear {
            guard let currentFD = try Self.openDirectory(target) else { throw CleanupError.unsafePath(target) }
            defer { _ = Darwin.close(currentFD) }
            var original = stat()
            var current = stat()
            guard fstat(rootFD, &original) == 0, fstat(currentFD, &current) == 0,
                  Self.sameIdentity(original, current) else { throw CleanupError.unsafePath(target) }
            for artifact in artifacts {
                let fd: Int32
                if let folder = artifact.folder, let info = artifact.folderInfo {
                    fd = try Self.openChild(rootFD, folder, matching: info, target: target)
                } else {
                    fd = rootFD
                }
                defer { if fd != rootFD { _ = Darwin.close(fd) } }
                guard let current = try Self.entryInfo(fd, artifact.name),
                      current.st_mode & S_IFMT == S_IFREG, Self.sameIdentity(current, artifact.info) else { continue }
                // Never recurse, even if a directory is substituted after the check.
                if unlinkat(fd, artifact.name, 0) != 0, errno != ENOENT {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
        }
        return artifacts.reduce(0) { $0 + $1.info.st_size }
    }

    private static let directoryFlags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC

    private static func entryInfo(_ fd: Int32, _ name: String) throws -> stat? {
        var info = stat()
        if fstatat(fd, name, &info, AT_SYMLINK_NOFOLLOW) == 0 { return info }
        if errno == ENOENT { return nil }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    private static func sameIdentity(_ lhs: stat, _ rhs: stat) -> Bool {
        lhs.st_dev == rhs.st_dev && lhs.st_ino == rhs.st_ino
    }

    private static func openChild(_ parent: Int32, _ name: String, matching info: stat, target: URL) throws -> Int32 {
        let fd = openat(parent, name, directoryFlags)
        guard fd >= 0 else { throw CleanupError.unsafePath(target.appendingPathComponent(name)) }
        var opened = stat()
        guard fstat(fd, &opened) == 0, sameIdentity(info, opened) else {
            _ = Darwin.close(fd)
            throw CleanupError.unsafePath(target.appendingPathComponent(name))
        }
        return fd
    }

    /// Pin the directory and prohibit symlink traversal on every component.
    private static func openDirectory(_ url: URL) throws -> Int32? {
        guard url.isFileURL, !url.pathComponents.contains("..") else { throw CleanupError.unsafePath(url) }
        var fd = open("/", directoryFlags)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        for part in url.pathComponents.dropFirst() {
            let child = openat(fd, part, directoryFlags)
            let code = errno
            _ = Darwin.close(fd)
            if child < 0 {
                if code == ENOENT { return nil }
                throw CleanupError.unsafePath(url)
            }
            fd = child
        }
        return fd
    }

    public static func size(of directory: URL) throws -> Int64 {
        guard try isSafeDirectory(directory) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSURLErrorKey: directory])
        }
        let keys: Set<URLResourceKey> = [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey]
        var failure: (any Error)?
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys), errorHandler: { _, error in
            failure = error
            return false
        }) else { throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: directory]) }
        var bytes: Int64 = 0
        for case let file as URL in files {
            let values = try file.resourceValues(forKeys: keys)
            if values.isSymbolicLink == true {
                files.skipDescendants()
            } else if values.isRegularFile == true {
                bytes += Int64(values.fileSize ?? 0)
            }
        }
        if let failure { throw failure }
        return bytes
    }

    static func isSafeDirectory(_ directory: URL) throws -> Bool {
        guard let fd = try openDirectory(directory) else { return false }
        _ = Darwin.close(fd)
        return true
    }
}

/// Compare filesystem identities, rather than spellings, of existing ancestors.
/// For future paths, compare the missing suffix relative to its deepest existing ancestor.
enum StoragePath {
    private struct Identity: Equatable {
        let device: dev_t
        let inode: ino_t
    }

    private struct Location {
        let ancestors: [Identity]
        let missing: [String]
        let caseSensitive: Bool

        init(_ url: URL) throws {
            guard url.isFileURL, !url.pathComponents.contains("..") else { throw CleanupError.unsafePath(url) }
            var existing = url.standardizedFileURL
            let physicalURL: URL
            var suffix: [String] = []
            while true {
                if let physical = realpath(existing.path, nil) {
                    physicalURL = URL(fileURLWithPath: String(cString: physical))
                    free(physical)
                    break
                }
                // A dangling symlink may point inside either tree once its target exists.
                var link = stat()
                guard errno == ENOENT, lstat(existing.path, &link) != 0, errno == ENOENT,
                      existing.path != "/" else { throw CleanupError.unsafePath(url) }
                suffix.insert(existing.lastPathComponent, at: 0)
                existing.deleteLastPathComponent()
            }
            missing = suffix
            caseSensitive = (try? existing.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]))?
                .volumeSupportsCaseSensitiveNames == true
            func ancestry(_ start: URL) throws -> [Identity] {
                var current = start
                var identities: [Identity] = []
                while true {
                    var info = stat()
                    guard stat(current.path, &info) == 0 else { throw CleanupError.unsafePath(url) }
                    identities.append(Identity(device: info.st_dev, inode: info.st_ino))
                    if current.path == "/" { return identities }
                    current.deleteLastPathComponent()
                }
            }
            // A containing directory can also own a symlink another bottle depends on.
            ancestors = try ancestry(physicalURL) + (physicalURL.path == existing.path ? [] : ancestry(existing))
        }

        func contains(_ other: Location) -> Bool {
            if missing.isEmpty { return other.ancestors.contains(ancestors[0]) }
            guard ancestors[0] == other.ancestors[0] else { return false }
            return other.missing.starts(with: missing, by: { lhs, rhs in
                caseSensitive ? lhs == rhs : lhs.caseInsensitiveCompare(rhs) == .orderedSame
            })
        }
    }

    static func contains(_ parent: URL, _ child: URL) throws -> Bool {
        try Location(parent).contains(Location(child))
    }

    static func overlaps(_ lhs: URL, _ rhs: URL) throws -> Bool {
        let left = try Location(lhs)
        let right = try Location(rhs)
        return left.contains(right) || right.contains(left)
    }
}
