import Darwin
import Foundation
import CryptoKit

/// Descriptor-relative tree copied only with APFS clonefileat. No byte-copy fallback.
struct GameSeedTree {
    typealias Failure = GamePreparation.Failure
    let root: GameSeedNode
    let relative: [String]

    init(root: GameSeedNode, relative: [String]) {
        self.root = root
        self.relative = relative
    }

    static func at(_ url: URL, root: GameSeedNode, rootURL: URL) throws -> GameSeedTree {
        let rootPath = rootURL.path
        guard url.isFileURL, url.path.hasPrefix(rootPath + "/") else { throw Failure.unsafe }
        return try at(Array(url.path.dropFirst(rootPath.count + 1).split(separator: "/").map(String.init)), root: root)
    }

    static func at(_ components: [String], root: GameSeedNode) throws -> GameSeedTree {
        var node = root
        for part in components { node = try node.child(part) }
        return GameSeedTree(root: root, relative: components)
    }

    func node() throws -> GameSeedNode {
        var node = root
        for part in relative { node = try node.child(part) }
        return node
    }
}

/// A seed stage is ours only while its exact cloned inventory matches its private claim.
struct GameSeedClaim: Codable, Equatable {
    typealias Failure = GamePreparation.Failure
    let version: Int
    let appID: UInt32
    let build: UInt64
    let files: [String: Data]
    let sizes: [String: UInt64]
    let bytes: UInt64

    static let prefix = ".licour-seed-"
    static let suffix = ".claim"

    static func claimName(_ stage: String) -> String { stage + suffix }
    static func stageName(_ uuid: String) -> String { prefix + uuid }
    static func isStage(_ name: String) -> Bool { name.hasPrefix(prefix) && UUID(uuidString: String(name.dropFirst(prefix.count))) != nil }

    static func recover(in common: GameSeedNode, appID: UInt32, build: UInt64) throws {
        let names = try common.names()
        for name in names where isStage(name) {
            let claimName = claimName(name)
            guard names.contains(claimName) else { throw Failure.conflict }
            let claimFD = try common.child(claimName, directory: false)
            let data = try claimFD.readAll()
            guard let claim = try? JSONDecoder().decode(GameSeedClaim.self, from: data),
                  claim.version == 1, claim.appID == appID, claim.build == build,
                  claim.files.count > 1 else { throw Failure.conflict }
            let stage = try common.child(name)
            let actual = try stage.inventory()
            guard claim.owns(actual) else { throw Failure.conflict }
            // Delete through stage descriptor. A concurrent replacement refuses instead of following it.
            try common.removeTree(name)
            try common.remove(claimName, directory: false, expected: claimFD.info)
        }
    }
}

extension GameSeedClaim {
    /// True only when the stage is exactly the claimed tree or a clone prefix of it.
    func owns(_ actual: (files: [String: Data], sizes: [String: UInt64], bytes: UInt64)) -> Bool {
        var expectedBytes: UInt64 = 0
        for (key, digest) in actual.files {
            guard let claimed = files[key] else { return false }
            if key.hasSuffix("/") {
                guard digest.isEmpty else { return false }
            } else {
                guard digest == claimed, let size = sizes[key] else { return false }
                expectedBytes += size
            }
        }
        return actual.bytes == expectedBytes && Set(files.keys).isSuperset(of: actual.files.keys)
    }
}

extension GameSeedNode {
    func names() throws -> [String] {
        try validate()
        let copy = dup(fd)
        guard copy >= 0, let dir = fdopendir(copy) else { throw Failure.unsafe }
        rewinddir(dir)
        defer { closedir(dir) }
        var result: [String] = []
        while let entry = readdir(dir) {
            let name = withUnsafePointer(to: entry.pointee.d_name) {
                $0.withMemoryRebound(to: CChar.self, capacity: Int(NAME_MAX) + 1) { String(cString: $0) }
            }
            if name != "." && name != ".." { result.append(name) }
        }
        try validate()
        return result.sorted()
    }

    private func readChunks(_ consume: (UnsafeRawBufferPointer) -> Void) throws {
        try validate()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        var total: off_t = 0
        while true {
            let count = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            if count == 0 { break }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { throw Failure.unsafe }
            total += off_t(count)
            guard total <= info.st_size else { throw Failure.changed }
            buffer.withUnsafeBytes { consume(UnsafeRawBufferPointer(rebasing: $0.prefix(count))) }
        }
        guard total == info.st_size else { throw Failure.changed }
        try validate()
    }

    func readAll() throws -> Data {
        var data = Data()
        try readChunks { data.append(contentsOf: $0) }
        return data
    }

    func requireAbsent(_ name: String) throws {
        try validate()
        guard try entry(name) == nil else { throw Failure.conflict }
    }

    func makeDirectory(_ name: String) throws {
        try validate()
        guard mkdirat(fd, name, 0o700) == 0 else { throw Failure.conflict }
    }

    func inventory() throws -> (files: [String: Data], sizes: [String: UInt64], bytes: UInt64) {
        try validate()
        var files = [String: Data]()
        var sizes = [String: UInt64]()
        var bytes: UInt64 = 0
        func visit(_ dir: GameSeedNode, _ prefix: String) throws {
            for name in try dir.names() {
                let key = prefix + name
                let isDirectory = (try dir.entry(name)?.st_mode ?? 0) & S_IFMT == S_IFDIR
                let item = try dir.child(name, directory: isDirectory)
                if isDirectory {
                    files[key + "/"] = Data()
                    try visit(item, key + "/")
                } else {
                    guard item.info.st_mode & S_IFMT == S_IFREG, item.info.st_nlink == 1 else { throw Failure.unsafe }
                    sizes[key] = UInt64(item.info.st_size)
                    bytes += UInt64(item.info.st_size)
                    var digest = SHA256()
                    try item.readChunks { digest.update(bufferPointer: $0) }
                    files[key] = Data(digest.finalize())
                }
            }
        }
        try visit(self, "")
        return (files, sizes, bytes)
    }

    func removeTree(_ name: String) throws {
        let item = try child(name, directory: true)
        for entry in try item.names() {
            let mode = try item.entry(entry)?.st_mode ?? 0
            if mode & S_IFMT == S_IFDIR { try item.removeTree(entry) }
            else {
                let file = try item.child(entry, directory: false)
                try item.remove(entry, directory: false, expected: file.info)
            }
        }
        try remove(name, directory: true, expected: item.info)
    }

    func remove(_ name: String, directory: Bool, expected: stat) throws {
        try validate()
        let item = try child(name, directory: directory)
        guard item.info.st_ino == expected.st_ino, item.info.st_dev == expected.st_dev,
              item.info.st_mode == expected.st_mode else { throw Failure.changed }
        guard unlinkat(fd, name, directory ? AT_REMOVEDIR : 0) == 0 else { throw Failure.conflict }
    }
}
