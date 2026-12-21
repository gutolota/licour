import Foundation
import Darwin
import CryptoKit
import Testing
@testable import LicourCore

struct GameSeedSafetyTests {
    private let fm = FileManager.default
    private func fixture(_ body: (GamePreparation, URL) async throws -> Void) async throws {
        let base = try #require(realpath(fm.temporaryDirectory.path, nil))
        defer { free(base) }
        let root = URL(filePath: String(cString: base)).appending(path: UUID().uuidString)
        let apps = root.appending(path: "A/drive_c/Program Files (x86)/Steam/steamapps")
        let drive = root.appending(path: "B/drive_c")
        let target = drive.appending(path: "Program Files (x86)/Steam/steamapps")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }
        for dir in [apps.appending(path: "common/Test/bin"), target.appending(path: "common")] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try Data([1]).write(to: apps.appending(path: "common/Test/bin/game.exe"))
        let acf = #"""
        "AppState" { "appid" "42" "StateFlags" "4" "buildid" "1" "SizeOnDisk" "1" "installdir" "Test" }
        """#
        try Data(acf.utf8).write(to: apps.appending(path: "appmanifest_42.acf"))
        try await body(GamePreparation(appID: 42, apps: apps, drive: drive), target)
    }

    @Test func rejectsRedirectedPendingParent() async throws {
        try await fixture { job, target in
            let snapshot = try #require(try job.snapshot())
            try fm.createSymbolicLink(at: target.appending(path: "downloading"), withDestinationURL: job.apps)
            #expect(throws: GamePreparation.Failure.unsafe) { try job.seedEmptyLibrary(snapshot) }
            #expect(!fm.fileExists(atPath: target.appending(path: "common/Test").path))
        }
    }

    @Test func lockedBottle() async throws {
        try await fixture { job, target in
            let snapshot = try #require(try job.snapshot())
            let fd = open(job.drive.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY)
            defer { close(fd) }
            try #require(flock(fd, LOCK_EX | LOCK_NB) == 0)
            #expect(throws: GamePreparation.Failure.conflict) { try job.seedEmptyLibrary(snapshot) }
            #expect(!fm.fileExists(atPath: target.appending(path: "common/Test").path))
        }
    }

    @Test func foreignStagingStaysIntact() async throws {
        try await fixture { job, target in
            let snapshot = try #require(try job.snapshot())
            let unknown = target.appending(path: "common/.licour-seed-unknown")
            try fm.createDirectory(at: unknown, withIntermediateDirectories: false)
            try Data([9]).write(to: unknown.appending(path: "user.dat"))
            #expect(throws: GamePreparation.Failure.conflict) { try job.seedEmptyLibrary(snapshot) }
            #expect(try Data(contentsOf: unknown.appending(path: "user.dat")) == Data([9]))
        }
    }

    @Test func recoversOwnedPartialStageOnly() async throws {
        try await fixture { job, target in
            let snapshot = try #require(try job.snapshot())
            let common = target.appending(path: "common")
            let stageName = ".licour-seed-" + UUID().uuidString
            let stage = common.appending(path: stageName)
            try fm.createDirectory(at: stage.appending(path: "bin"), withIntermediateDirectories: true)
            let digest = Data(SHA256.hash(data: Data([1])))
            let claim = GameSeedClaim(version: 1, appID: 42, build: 1,
                files: ["bin/": Data(), "bin/game.exe": digest], sizes: ["bin/game.exe": 1], bytes: 1)
            try JSONEncoder().encode(claim).write(to: common.appending(path: stageName + ".claim"))
            #expect(try job.seedEmptyLibrary(snapshot).lastPathComponent == "Test")
            #expect(!fm.fileExists(atPath: stage.path))
            #expect(!fm.fileExists(atPath: common.appending(path: stageName + ".claim").path))

            let changed = ".licour-seed-" + UUID().uuidString
            let dir = common.appending(path: changed)
            try fm.createDirectory(at: dir, withIntermediateDirectories: false)
            try Data([9]).write(to: dir.appending(path: "foreign.dat"))
            try JSONEncoder().encode(claim).write(to: common.appending(path: changed + ".claim"))
            // A claim cannot authorize removal of an unlisted file.
            #expect(throws: GamePreparation.Failure.conflict) { try job.seedEmptyLibrary(snapshot) }
            #expect(try Data(contentsOf: dir.appending(path: "foreign.dat")) == Data([9]))
        }
    }

    @Test func publicAPISeedsStableInstalledGame() async throws {
        try await fixture { job, target in
            let copy = try await job.seedInstalledGame()
            #expect(copy.path == target.appending(path: "common/Test").path)
            #expect(try Data(contentsOf: copy.appending(path: "bin/game.exe")) == Data([1]))
        }
    }
}
