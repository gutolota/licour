import Darwin
import Foundation
import CryptoKit

/// Keeps each ancestor alive; recheck the directory entries before publication.
final class GameSeedNode {
    typealias Failure = GamePreparation.Failure
    let handle: FileHandle
    var fd: Int32 { handle.fileDescriptor }
    let info: stat
    let parent: GameSeedNode?
    let name: String

    private init(_ name: String, parent: GameSeedNode? = nil, directory: Bool = true,
                 sameVolume: Bool = true) throws {
        guard !name.utf8.contains(0), parent == nil || (!name.isEmpty && !name.contains("/") && name != "." && name != "..")
        else { throw Failure.unsafe }
        let flags = O_NOFOLLOW | O_RDONLY | O_CLOEXEC | O_NONBLOCK | (directory ? O_DIRECTORY : 0)
        let raw = openat(parent?.fd ?? AT_FDCWD, name, flags)
        guard raw >= 0 else { throw Failure.unsafe }
        handle = FileHandle(fileDescriptor: raw, closeOnDealloc: true)
        var value = stat()
        guard fstat(raw, &value) == 0,
              value.st_mode & S_IFMT == (directory ? S_IFDIR : S_IFREG),
              directory || value.st_nlink == 1 else { throw Failure.unsafe }
        if sameVolume, let parent, value.st_dev != parent.info.st_dev { throw Failure.clone }
        self.info = value
        self.parent = parent
        self.name = name
    }

    static func bottle(_ url: URL) throws -> GameSeedNode {
        guard url.isFileURL, url.path.hasPrefix("/"), url.path != "/" else { throw Failure.unsafe }
        var node = try GameSeedNode("/")
        for component in url.path.split(separator: "/") {
            node = try GameSeedNode(String(component), parent: node, sameVolume: false)
        }
        var fs = statfs()
        guard fstatfs(node.fd, &fs) == 0,
              withUnsafeBytes(of: fs.f_fstypename, { $0.prefix(5).elementsEqual("apfs\0".utf8) })
        else { throw Failure.clone }
        return node
    }

    func validate() throws {
        guard let parent else { return }
        try parent.validate()
        guard let current = try parent.entry(name), current.st_dev == info.st_dev,
              current.st_ino == info.st_ino else { throw Failure.changed }
    }

    func entry(_ name: String) throws -> stat? {
        var value = stat()
        if fstatat(fd, name, &value, AT_SYMLINK_NOFOLLOW) == 0 { return value }
        guard errno == ENOENT else { throw Failure.unsafe }
        return nil
    }

    func child(_ name: String, directory: Bool = true) throws -> GameSeedNode {
        try GameSeedNode(name, parent: self, directory: directory)
    }

    static func locked<T>(_ rootsA: [URL], _ rootsB: [URL],
                          _ body: (GameSeedNode, GameSeedNode) throws -> T) throws -> T {
        let all = try (rootsA + rootsB).map(bottle)
        let source = all[0], target = all[rootsA.count]
        guard all.allSatisfy({ $0.info.st_dev == source.info.st_dev }) else { throw Failure.clone }
        let sourceBottle = all[rootsA.count - 1], targetBottle = all.last!
        func contains(_ root: GameSeedNode, _ child: GameSeedNode) -> Bool {
            var item: GameSeedNode? = child
            while let node = item {
                if node.info.st_dev == root.info.st_dev && node.info.st_ino == root.info.st_ino { return true }
                item = node.parent
            }
            return false
        }
        guard !contains(sourceBottle, targetBottle), !contains(targetBottle, sourceBottle) else { throw Failure.unsafe }
        let unique = Dictionary(grouping: all, by: { "\($0.info.st_ino)" }).values.compactMap { $0.first }
        let ordered = unique.sorted { $0.info.st_ino < $1.info.st_ino }
        var locked: [GameSeedNode] = []
        defer { for node in locked { flock(node.fd, LOCK_UN) } }
        for node in ordered {
            guard flock(node.fd, LOCK_EX | LOCK_NB) == 0 else { throw Failure.conflict }
            locked.append(node)
        }
        for node in all { try node.validate() }
        return try body(source, target)
    }
}
