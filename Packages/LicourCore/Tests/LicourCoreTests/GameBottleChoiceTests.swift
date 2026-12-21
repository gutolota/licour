import Foundation
import Testing
@testable import LicourCore

struct GameBottleChoiceTests {
    @Test func routesOnlyExactInstalledCopyAndNeverFallsBackSilently() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func copy(_ app: Int, _ flags: Int = 4) -> InstalledGame {
            let id = UUID(), path = root.appendingPathComponent(UUID().uuidString)
            return InstalledGame(bottleID: id, bottleName: "Test", bottlePath: path,
                manifest: SteamAppManifest(appID: app, name: "Test", installDir: "Test", stateFlags: flags, libraryPath: path))
        }
        let a = copy(42), b = copy(42), other = copy(43), downloading = copy(42, 1026), missing = copy(42)
        let games = [a, b, other, downloading, missing]
        for game in games.dropLast() {
            let dir = game.manifest.installDirectoryURL
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data("MZ".utf8).write(to: dir.appendingPathComponent("game.exe"))
        }
        #expect(GameBottleChoice.resolve(missing, preferred: nil, in: games) == nil)
        #expect(GameBottleChoice.resolve(downloading, preferred: nil, in: games) == nil)
        let choices = GameBottleChoice.candidates(for: a, in: games)
        #expect(choices.map(\.id) == [a.id, b.id])
        #expect(GameBottleChoice.resolve(a, preferred: nil, in: games) == a)
        #expect(GameBottleChoice.resolve(a, preferred: b.bottleID, in: games) == b)
        #expect(GameBottleChoice.resolve(a, preferred: b.bottleID, in: [a]) == nil)
        #expect(GameBottleChoice.resolve(a, preferred: other.bottleID, in: games) == nil)
        #expect(GameBottleChoice.resolve(a, preferred: downloading.bottleID, in: games) == nil)
        #expect(GameBottleChoice.resolve(a, preferred: missing.bottleID, in: games) == nil)
        #expect(GameBottleChoice.resolve(b, preferred: nil, in: games) == b)
    }
}
