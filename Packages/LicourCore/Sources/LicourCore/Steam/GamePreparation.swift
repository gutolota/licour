import Foundation
import CryptoKit
import Darwin

public struct GamePreparation: Sendable {
    public enum Outcome: String, Sendable { case created, reused, updated }
    public enum Failure: String, LocalizedError {
        case unsafe = "Unsafe path, link or unexpected file. No copy was published."
        case changed = "Installation changed during preparation. Try again after Steam finishes."
        case conflict = "Local files differ or are unmanaged. Move the local folder aside before retrying."
        case clone = "Cloning requires source and destination on the same APFS volume. Check permissions and free space."
        case timeout = "Installation is missing or incomplete. Check Steam and retry."
        public var errorDescription: String? { rawValue }
    }

    let appID: UInt32
    let apps: URL
    let drive: URL
    private var fm: FileManager { .default }
    public var destination: URL { drive.appending(path: "Licour Games/\(appID)") }

    public init(appID: UInt32, apps: URL, drive: URL) {
        self.appID = appID
        self.apps = apps
        self.drive = drive
    }

    struct Snapshot: Equatable, Sendable {
        let source: URL
        let manifest: Data
        let build: UInt64
        let size: UInt64
    }

    private struct Receipt: Codable, Equatable {
        let id: UInt32
        let build: UInt64
        let files: [String: Data]
    }

    private func check(_ url: URL, _ type: FileAttributeType = .typeDirectory) throws {
        let attrs = try fm.attributesOfItem(atPath: url.path)
        guard attrs[.type] as? FileAttributeType == type,
              type != .typeRegular || (attrs[.referenceCount] as? NSNumber)?.intValue == 1,
              url.standardizedFileURL.path == url.resolvingSymlinksInPath().path else { throw Failure.unsafe }
    }

    func snapshot() throws -> Snapshot? {
        guard appID > 0, apps.isFileURL, drive.isFileURL, apps.lastPathComponent == "steamapps",
              drive.lastPathComponent == "drive_c" else { throw Failure.unsafe }
        try check(drive)
        let steam = apps.deletingLastPathComponent().standardizedFileURL.path.lowercased() + "/"
        let target = drive.standardizedFileURL.path.lowercased() + "/"
        guard !target.hasPrefix(steam), !steam.hasPrefix(target) else { throw Failure.unsafe }
        let acf = apps.appending(path: "appmanifest_\(appID).acf")
        guard fm.fileExists(atPath: acf.path) else { return nil }
        try check(apps)
        try check(acf, .typeRegular)
        let data = try Data(contentsOf: acf)
        guard let text = String(data: data, encoding: .utf8),
              let state = (try? VDFParser().parse(text))?[caseInsensitive: "AppState"] else { return nil }
        func field(_ key: String) -> String? { state[caseInsensitive: key]?.stringValue }
        guard field("appid") == String(appID), field("StateFlags") == "4",
              let build = UInt64(field("buildid") ?? ""), build > 0,
              let size = UInt64(field("SizeOnDisk") ?? ""), size > 0,
              let name = field("installdir"), !name.isEmpty else { return nil }
        guard !name.hasPrefix("."), !name.contains(where: { "/\\:".contains($0) }) else { throw Failure.unsafe }
        for (total, done) in [("BytesToDownload", "BytesDownloaded"), ("BytesToStage", "BytesStaged")] {
            guard let amount = UInt64(field(total) ?? "0"),
                  let progress = UInt64(field(done) ?? "0"), amount == 0 || progress == amount else { return nil }
        }
        guard field("UpdateResult") ?? "0" == "0" else { return nil }
        for directory in ["temp", "downloading"] {
            var info = stat()
            let path = apps.appending(path: "\(directory)/\(appID)").path
            guard lstat(path, &info) != 0, errno == ENOENT else { return nil }
        }
        let source = apps.appending(path: "common").appending(component: name)
        guard fm.fileExists(atPath: source.path) else { return nil }
        try check(source)
        return Snapshot(source: source, manifest: data, build: build, size: size)
    }

    /// Steam owns installation. Require two matching observations before staging.
    public func waitAndPrepare() async throws -> Outcome {
        var previous: Snapshot?
        for _ in 0..<4320 {
            try Task.checkCancellation()
            let current = try snapshot()
            if let current, current == previous {
                return try prepare(current)
            }
            previous = current
            try await Task.sleep(for: .seconds(5))
        }
        throw Failure.timeout
    }

    private func inventory(_ root: URL, hash: Bool) throws -> (files: [String: Data], bytes: UInt64) {
        try check(root)
        var files = [String: Data]()
        var bytes: UInt64 = 0
        func visit(_ dir: URL, prefix: String) throws {
            for name in try fm.contentsOfDirectory(atPath: dir.path) {
                try Task.checkCancellation()
                let item = dir.appending(component: name)
                let key = prefix + name
                let attrs = try fm.attributesOfItem(atPath: item.path)
                if attrs[.type] as? FileAttributeType == .typeDirectory {
                    files[key + "/"] = Data()
                    try visit(item, prefix: key + "/")
                } else {
                    guard attrs[.type] as? FileAttributeType == .typeRegular,
                          (attrs[.referenceCount] as? NSNumber)?.intValue == 1,
                          let size = attrs[.size] as? NSNumber else { throw Failure.unsafe }
                    bytes += size.uint64Value
                    if hash {
                        let handle = try FileHandle(forReadingFrom: item)
                        defer { try? handle.close() }
                        var digest = SHA256()
                        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                            try Task.checkCancellation()
                            digest.update(data: chunk)
                        }
                        files[key] = Data(digest.finalize())
                    }
                }
            }
        }
        try visit(root, prefix: "")
        return (files, bytes)
    }

    private func existing() throws -> Receipt? {
        guard fm.fileExists(atPath: destination.path) else { return nil }
        try check(destination)
        let receipt = destination.appending(path: "receipt.json")
        guard Set(try fm.contentsOfDirectory(atPath: destination.path)) == ["Game", "receipt.json"] else { throw Failure.conflict }
        try check(receipt, .typeRegular)
        guard let saved = try? JSONDecoder().decode(Receipt.self, from: Data(contentsOf: receipt)),
              saved.id == appID,
              try inventory(destination.appending(path: "Game"), hash: true).files == saved.files else { throw Failure.conflict }
        return saved
    }

    func prepare(_ expected: Snapshot) throws -> Outcome {
        guard try snapshot() == expected, try inventory(expected.source, hash: false).bytes >= expected.size else { throw Failure.changed }
        let parent = destination.deletingLastPathComponent()
        if !fm.fileExists(atPath: parent.path) { try fm.createDirectory(at: parent, withIntermediateDirectories: false) }
        try check(parent)
        let old = try existing()
        let stage = parent.appending(path: ".stage-\(UUID())")
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        var published = false
        defer { if !published { try? fm.removeItem(at: stage) } }
        let game = stage.appending(path: "Game")
        guard clonefile(expected.source.path, game.path, UInt32(CLONE_NOFOLLOW)) == 0 else { throw Failure.clone }
        let copy = try inventory(game, hash: true)
        let next = Receipt(id: appID, build: expected.build, files: copy.files)
        guard copy.bytes >= expected.size, try snapshot() == expected else { throw Failure.changed }
        if old == next { return .reused }
        try JSONEncoder().encode(next).write(to: stage.appending(path: "receipt.json"))
        guard try existing() == old else { throw Failure.conflict }
        try Task.checkCancellation()
        guard try snapshot() == expected else { throw Failure.changed }
        // Keep the swapped-out tree: a writer may still hold a descriptor to it.
        guard renamex_np(stage.path, destination.path, UInt32(old == nil ? RENAME_EXCL : RENAME_SWAP)) == 0 else { throw Failure.conflict }
        published = true
        return old == nil ? .created : .updated
    }
}
extension GamePreparation {
    /// Seeds the target library with a private APFS clone. Both bottles must already be
    /// confirmed idle by the caller (see `seedInstalledGame()`), with Steam closed.
    /// Requires a stable snapshot, internal common/ already present, and no target
    /// manifest, active temp/downloading entry, or unknown staging content. Never
    /// writes a manifest and never overwrites a target. Failed private stages are
    /// recovered on the next call only when a private claim matches their inventory.
    func seedEmptyLibrary(_ expected: Snapshot) throws -> URL {
        let parts = apps.standardizedFileURL.pathComponents
        guard parts.suffix(2).elementsEqual(["Steam", "steamapps"]),
              parts.dropLast(2).last == "Program Files (x86)",
              drive.lastPathComponent == "drive_c" else { throw Failure.unsafe }
        let sourceDrive = apps.deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        return try GameSeedNode.locked(
            [sourceDrive, sourceDrive.deletingLastPathComponent()],
            [drive, drive.deletingLastPathComponent()]) { sourceRoot, targetRoot in
            return try seedLocked(expected, sourceRoot: sourceRoot, sourceURL: sourceDrive,
                           targetRoot: targetRoot, targetURL: drive)
        }
    }

    private func seedLocked(_ expected: Snapshot, sourceRoot: GameSeedNode, sourceURL: URL,
                            targetRoot: GameSeedNode, targetURL: URL) throws -> URL {
        guard try snapshot() == expected else { throw Failure.changed }
        let sourceTree = try GameSeedTree.at(expected.source, root: sourceRoot, rootURL: sourceURL)
        let source = try sourceTree.node()
        let targetApps = try GameSeedTree.at(
            ["Program Files (x86)", "Steam", "steamapps"], root: targetRoot)
        let targetAppsNode = try targetApps.node()
        guard let commonInfo = try targetAppsNode.entry("common"),
              commonInfo.st_mode & S_IFMT == S_IFDIR else { throw Failure.conflict }
        let common = try targetAppsNode.child("common")
        for directory in ["temp", "downloading"] {
            if let value = try targetAppsNode.entry(directory) {
                guard value.st_mode & S_IFMT == S_IFDIR else { throw Failure.unsafe }
            }
        }
        let name = expected.source.lastPathComponent
        let manifest = "appmanifest_\(appID).acf"
        func checkPending(_ directory: String) throws {
            if let value = try targetAppsNode.entry(directory) {
                guard value.st_mode & S_IFMT == S_IFDIR else { throw Failure.unsafe }
                let dir = try targetAppsNode.child(directory)
                try dir.requireAbsent(String(appID))
            }
        }
        func checkTargetAbsent() throws {
            try common.requireAbsent(name)
            try targetAppsNode.requireAbsent(manifest)
            try checkPending("downloading")
            try checkPending("temp")
        }
        try checkTargetAbsent()
        try GameSeedClaim.recover(in: common, appID: appID, build: expected.build)
        guard !(try common.names().contains(where: { $0.hasPrefix(GameSeedClaim.prefix) })) else { throw Failure.conflict }
        try common.requireAbsent(name)
        let before = try source.inventory()
        guard before.bytes == expected.size else { throw Failure.changed }
        let uuid = UUID().uuidString
        let stageName = GameSeedClaim.stageName(uuid)
        let claimName = GameSeedClaim.claimName(stageName)
        let claim = GameSeedClaim(version: 1, appID: appID, build: expected.build,
                                  files: before.files, sizes: before.sizes, bytes: before.bytes)
        try Task.checkCancellation()
        try common.makeDirectory(stageName)
        try common.writeExclusive(claimName, data: try JSONEncoder().encode(claim))
        let stage = try common.child(stageName)
        defer {
            // Cleanup only our private, fully matching stage. Unknown data is preserved.
            if let actual = try? stage.inventory(), claim.owns(actual),
               let current = try? common.entry(stageName), current.st_ino == stage.info.st_ino,
               (try? common.entry(claimName)) != nil {
                try? common.removeTree(stageName)
                if let claimInfo = try? common.child(claimName, directory: false).info {
                    try? common.remove(claimName, directory: false, expected: claimInfo)
                }
            }
        }
        try GameSeedTree.cloneTree(from: source, into: stage)
        let staged = try stage.inventory()
        guard staged.files == before.files, staged.bytes == before.bytes,
              try source.inventory().files == before.files,
              try snapshot() == expected else { throw Failure.changed }
        try sourceRoot.validate()
        try targetRoot.validate()
        try source.validate()
        try targetAppsNode.validate()
        try common.validate()
        try Task.checkCancellation()
        try checkTargetAbsent()
        try targetAppsNode.validate()
        try common.validate()
        guard renameatx_np(common.fd, stageName, common.fd, name, UInt32(RENAME_EXCL)) == 0 else {
            throw (errno == EEXIST || errno == ENOTEMPTY) ? Failure.conflict : Failure.unsafe
        }
        // The published tree now belongs to Steam. Remove only our claim marker.
        if let claimInfo = try? common.child(claimName, directory: false).info {
            _ = try? common.remove(claimName, directory: false, expected: claimInfo)
        }
        return targetURL.appending(path: "Program Files (x86)/Steam/steamapps/common/\(name)")
    }

    /// Public entry point for a caller that has already confirmed both bottles idle
    /// (closed Steam/game processes and no pending display launch). Waits for one
    /// stable valid snapshot, then delegates to the guarded APFS seed. It does not
    /// wait for downloads. Caller must also keep the bottles from being opened
    /// concurrently until this returns.
    public func seedInstalledGame() async throws -> URL {
        try Task.checkCancellation()
        var previous: Snapshot?
        for attempt in 0..<2 {
            let current = try snapshot()
            if let current, current == previous {
                return try seedEmptyLibrary(current)
            }
            previous = current
            if attempt == 0 { try await Task.sleep(for: .seconds(1)) }
        }
        throw Failure.changed
    }
}

extension GameSeedNode {
    func writeExclusive(_ name: String, data: Data) throws {
        try validate()
        let raw = openat(fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard raw >= 0 else { throw Failure.conflict }
        let handle = FileHandle(fileDescriptor: raw, closeOnDealloc: true)
        try handle.write(contentsOf: data)
        try handle.synchronize()
        try handle.close()
    }
}

extension GameSeedTree {
    static func cloneTree(from source: GameSeedNode, into destination: GameSeedNode) throws {
        try source.validate()
        try destination.validate()
        for name in try source.names() {
            try Task.checkCancellation()
            let isDirectory = (try source.entry(name)?.st_mode ?? 0) & S_IFMT == S_IFDIR
            if isDirectory {
                try destination.makeDirectory(name)
                try cloneTree(from: try source.child(name), into: try destination.child(name))
            } else {
                let file = try source.child(name, directory: false)
                guard file.info.st_nlink == 1 else { throw Failure.unsafe }
                try destination.validate()
                guard fclonefileat(file.fd, destination.fd, name, UInt32(CLONE_NOFOLLOW)) == 0 else {
                    throw Failure.clone
                }
            }
        }
    }
}
