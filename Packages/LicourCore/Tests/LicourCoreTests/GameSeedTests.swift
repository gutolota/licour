import Foundation
import CryptoKit
import Testing
@testable import LicourCore

struct GameSeedTests {
    @Test func inventoryReadsCompleteBlocksAndRejectsTruncation() throws {
        let fm = FileManager.default
        let base = try #require(realpath(fm.temporaryDirectory.path, nil))
        defer { free(base) }
        let root = URL(filePath: String(cString: base)).appending(path: UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let url = root.appending(path: "archive.bin")
        let data = Data(repeating: 0x5a, count: 131072) + Data([1, 2, 3])
        try data.write(to: url)
        let directory = try GameSeedNode.bottle(root)
        #expect(try directory.inventory().files["archive.bin"] == Data(SHA256.hash(data: data)))
        let opened = try directory.child("archive.bin", directory: false)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 65536)
        try handle.close()
        #expect(throws: GamePreparation.Failure.changed) { _ = try opened.readAll() }
    }

    @Test func isolatedSeed() throws {
        let fm = FileManager.default
        let base = try #require(realpath(fm.temporaryDirectory.path, nil))
        defer { free(base) }
        let root = URL(filePath: String(cString: base)).appending(path: UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        let apps = root.appending(path: "A/drive_c/Program Files (x86)/Steam/steamapps")
        let drive = root.appending(path: "B/drive_c")
        let common = drive.appending(path: "Program Files (x86)/Steam/steamapps/common")
        let source = apps.appending(path: "common/Test")
        for dir in [source, common] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        let original = source.appending(path: "game.exe")
        try Data([1]).write(to: original)
        let acf = #"""
        "AppState" { "appid" "42" "StateFlags" "4" "buildid" "1" "SizeOnDisk" "1" "installdir" "Test" }
        """#
        try Data(acf.utf8).write(to: apps.appending(path: "appmanifest_42.acf"))
        let job = GamePreparation(appID: 42, apps: apps, drive: drive)
        let snapshot = try #require(try job.snapshot())
        let updating = apps.appending(path: "temp/42")
        try fm.createDirectory(at: updating, withIntermediateDirectories: true)
        #expect(try job.snapshot() == nil)
        try fm.removeItem(at: updating)
        let partial = common.deletingLastPathComponent().appending(path: "temp/42")
        try fm.createDirectory(at: partial, withIntermediateDirectories: true)
        #expect(throws: GamePreparation.Failure.conflict) { try job.seedEmptyLibrary(snapshot) }
        #expect(!fm.fileExists(atPath: common.appending(path: "Test").path))
        try fm.removeItem(at: partial)

        let copy = try job.seedEmptyLibrary(snapshot).appending(path: "game.exe")
        #expect(copy.path == common.appending(path: "Test/game.exe").path)
        #expect(try Data(contentsOf: copy) == Data([1]))
        #expect(!fm.fileExists(atPath: common.deletingLastPathComponent().appending(path: "appmanifest_42.acf").path))
        let handle = try FileHandle(forWritingTo: copy)
        try handle.write(contentsOf: Data([2]))
        try handle.close()
        #expect(try Data(contentsOf: original) == Data([1]))
        #expect(throws: GamePreparation.Failure.conflict) { try job.seedEmptyLibrary(snapshot) }
        #expect(try Data(contentsOf: copy) == Data([2]))
    }
}
