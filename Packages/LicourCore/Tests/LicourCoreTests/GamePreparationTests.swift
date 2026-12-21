import Foundation
import Testing
@testable import LicourCore

struct GamePreparationTests {
    @Test func isolatedCopy() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: UUID().uuidString).resolvingSymlinksInPath()
        defer { try? fm.removeItem(at: root) }
        let apps = root.appending(path: "Steam/steamapps")
        let game = apps.appending(path: "common/Test")
        let drive = root.appending(path: "Bottle/drive_c")
        for dir in [game, drive] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        let file = game.appending(path: "game.exe")
        try Data([1]).write(to: file)
        let acf = apps.appending(path: "appmanifest_42.acf")
        let text = #"""
        "AppState" { "appid" "42" "StateFlags" "4" "buildid" "1" "SizeOnDisk" "1" "installdir" "Test" }
        """#
        try Data(text.utf8).write(to: acf)
        let job = GamePreparation(appID: 42, apps: apps, drive: drive)
        let snapshot = try #require(try job.snapshot())
        #expect(try await job.waitAndPrepare() == .created)
        let foreign = root.appending(path: "Outside")
        try fm.createDirectory(at: foreign, withIntermediateDirectories: false)
        let redirect = root.appending(path: "Redirect/drive_c")
        try fm.createDirectory(at: redirect.deletingLastPathComponent(), withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: redirect, withDestinationURL: foreign)
        #expect(throws: GamePreparation.Failure.unsafe) {
            try GamePreparation(appID: 42, apps: apps, drive: redirect).prepare(snapshot)
        }
        #expect(try job.prepare(snapshot) == .reused)
        let copy = job.destination.appending(path: "Game/game.exe")
        let partial = text.replacingOccurrences(of: "}", with: #""BytesToDownload" "10" "BytesDownloaded" "3" }"#)
        try Data(partial.utf8).write(to: acf)
        #expect(try job.snapshot() == nil)
        #expect(throws: GamePreparation.Failure.changed) { try job.prepare(snapshot) }
        try Data(text.utf8).write(to: acf)
        let link = game.appending(path: "link")
        try fm.createSymbolicLink(at: link, withDestinationURL: acf)
        #expect(throws: GamePreparation.Failure.unsafe) { try job.prepare(snapshot) }
        try fm.removeItem(at: link)
        try Data([3]).write(to: file)
        #expect(try job.prepare(snapshot) == .updated)
        #expect(try Data(contentsOf: copy) == Data([3]))
        try Data([2]).write(to: copy)
        #expect(try Data(contentsOf: file) == Data([3]))
        #expect(throws: GamePreparation.Failure.conflict) { try job.prepare(snapshot) }
    }
}
