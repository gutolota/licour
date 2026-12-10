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
        case .unsafePath(let url): return "Refused to clean an unsafe path: \(url.path)"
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
        try inspectCache(cache)?.bytes ?? 0
    }

    public func clear(_ cache: CleanupCache) throws {
        guard let inspection = try inspectCache(cache) else { return }
        for child in inspection.children {
            try FileManager.default.removeItem(at: child)
        }
    }

    private func inspectCache(_ cache: CleanupCache) throws -> (children: [URL], bytes: Int64)? {
        let target = directory(for: cache)
        guard try Self.isSafeDirectory(target) else { return nil }
        let children = try FileManager.default.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)
        return (children, try Self.measure(target, rejectLinks: true))
    }

    public static func size(of directory: URL) throws -> Int64 {
        guard try isSafeDirectory(directory) else {
            throw CocoaError(.fileReadNoSuchFile, userInfo: [NSURLErrorKey: directory])
        }
        return try measure(directory, rejectLinks: false)
    }

    /// Validate from the root down; standardizing by resolving symlinks first would hide them.
    static func isSafeDirectory(_ directory: URL) throws -> Bool {
        guard directory.isFileURL, !directory.pathComponents.contains("..") else {
            throw CleanupError.unsafePath(directory)
        }
        var current = URL(fileURLWithPath: "/", isDirectory: true)
        for component in directory.pathComponents.dropFirst() {
            current.appendPathComponent(component, isDirectory: true)
            do {
                let attributes = try FileManager.default.attributesOfItem(atPath: current.path)
                guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                    throw CleanupError.unsafePath(current)
                }
            } catch CocoaError.fileReadNoSuchFile {
                return false
            } catch CocoaError.fileNoSuchFile {
                return false
            }
        }
        return true
    }

    private static func measure(_ directory: URL, rejectLinks: Bool) throws -> Int64 {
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
                if rejectLinks { throw CleanupError.unsafePath(file) }
                files.skipDescendants()
            } else if values.isRegularFile == true {
                bytes += Int64(values.fileSize ?? 0)
            }
        }
        if let failure { throw failure }
        return bytes
    }
}
