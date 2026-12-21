import Foundation
import Testing
@testable import LicourCore

struct GameStorageTests {
    private let existing = """
    "libraryfolders"
    {
    \t"0"
    \t{
    \t\t"path"\t\t"C:\\\\Program Files (x86)\\\\Steam"
    \t\t"label"\t\t""
    \t\t"contentid"\t\t"123456789"
    \t\t"totalsize"\t\t"0"
    \t\t"apps"
    \t\t{
    \t\t\t"228980"\t\t"1234"
    \t\t\t"620"\t\t"9999"
    \t\t}
    \t}
    \t"1"
    \t{
    \t\t"path"\t\t"Z:\\\\Volumes\\\\SSD\\\\SteamLibrary"
    \t\t"label"\t\t"SSD"
    \t\t"contentid"\t\t"42"
    \t\t"apps"
    \t\t{
    \t\t}
    \t}
    }

    """

    private func fixture() async throws -> (URL, SteamIntegrationService, Bottle, Bottle, URL) {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appending(path: "licour-storage-\(UUID().uuidString)")
        let service = SteamIntegrationService(paths: LicourPaths(baseDirectory: root.appending(path: "data")))
        let src = root.appending(path: "fake")
        try fm.createDirectory(at: src.appending(path: "bin"), withIntermediateDirectories: true)
        for (name, body) in ["wine": "echo \"$* $ExtraMarker\" >> \"\(root.path)/commands\"; exit 1", "wineserver": "[ \"$*\" = -w ] || exit 2"] {
            let url = src.appending(path: "bin/\(name)")
            try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        let engine = try await service.engineManager.importEngine(from: src, name: "Fake", version: "1", kind: .wineCX)
        let a = try await service.bottleManager.createBottle(name: "A", engineID: engine.id)
        let b = try await service.bottleManager.createBottle(name: "B", engineID: engine.id)
        for bottle in [a, b] {
            try fm.createDirectory(at: bottle.defaultSteamDirectoryURL, withIntermediateDirectories: true)
            try Data().write(to: service.steamExecutableURL(in: bottle))
        }
        let vdf = a.defaultSteamDirectoryURL.appending(path: "steamapps/libraryfolders.vdf")
        return (root, service, a, b, vdf)
    }

    private func entries(_ vdf: URL) throws -> [String: VDFNode] {
        let root = try VDFParser().parse(String(contentsOf: vdf, encoding: .utf8))
        return root[caseInsensitive: "libraryfolders"]?.dictionaryValue ?? [:]
    }

    @Test func sharedPreservesFieldsAndIsIdempotent() async throws {
        let (root, service, a, _, vdf) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: vdf.deletingLastPathComponent(), withIntermediateDirectories: true)
        try existing.write(to: vdf, atomically: true, encoding: .utf8)

        try await service.applyGameStorage(.shared, to: a)
        let shared = service.sharedSteamLibraryURL
        #expect(FileManager.default.fileExists(atPath: shared.appending(path: "steamapps").path))
        #expect(try String(contentsOf: vdf.appendingPathExtension("licour-bak"), encoding: .utf8) == existing)
        let text = try String(contentsOf: vdf, encoding: .utf8)
        #expect(text.hasPrefix(String(existing.dropLast(3)))) // original body untouched
        let parsed = try entries(vdf)
        #expect(parsed.count == 3)
        #expect(parsed["0"]?[caseInsensitive: "contentid"]?.stringValue == "123456789")
        #expect(parsed["0"]?[caseInsensitive: "apps"]?[caseInsensitive: "620"]?.stringValue == "9999")
        #expect(parsed["1"]?[caseInsensitive: "label"]?.stringValue == "SSD")
        #expect(parsed["2"]?[caseInsensitive: "label"]?.stringValue == "Licour Shared")
        let mapped = SteamLibraryScanner.mapWindowsPath(parsed["2"]?[caseInsensitive: "path"]?.stringValue ?? "", inBottle: a.path)
        #expect(mapped.standardizedFileURL.path == shared.standardizedFileURL.path)

        try await service.applyGameStorage(.shared, to: a)
        #expect(try String(contentsOf: vdf, encoding: .utf8) == text)

        try await service.applyGameStorage(.isolated, to: a)
        #expect(try String(contentsOf: vdf, encoding: .utf8) == existing)
        try await service.applyGameStorage(.isolated, to: a)
        #expect(try String(contentsOf: vdf, encoding: .utf8) == existing)
    }

    @Test func isolatedKeepsGameFilesAndCreatesMissingVDF() async throws {
        let (root, service, a, _, vdf) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!FileManager.default.fileExists(atPath: vdf.path))
        try await service.applyGameStorage(.shared, to: a)
        let parsed = try entries(vdf)
        #expect(parsed["0"]?[caseInsensitive: "path"]?.stringValue == "C:\\Program Files (x86)\\Steam")
        #expect(parsed["1"]?[caseInsensitive: "label"]?.stringValue == "Licour Shared")

        let game = service.sharedSteamLibraryURL.appending(path: "steamapps/common/Game/game.exe")
        try FileManager.default.createDirectory(at: game.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("MZ".utf8).write(to: game)
        try await service.applyGameStorage(.isolated, to: a)
        let after = try entries(vdf)
        #expect(after.count == 1)
        #expect(after["0"] != nil)
        #expect(FileManager.default.fileExists(atPath: game.path))
    }

    @Test
    func storageReservationBlocksDirectLaunchRetryAndPrefixInitOnlyForItsBottle() async throws {
        let (root, service, a, b, _) = try await fixture()
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let supervisor = await service.supervisor
        let engine = try await service.resolveEngine(for: a)
        let recipes = RecipeEngine(paths: await service.paths, supervisor: supervisor)
        let probeFile = root.appending(path: "commands")
        let direct = LaunchRequest(bottle: a, engine: engine, executable: "demo.exe", useRosetta: false,
                                   extraEnvironment: ["ExtraMarker": "direct"])
        let retry = try #require(direct.applying(.disableSync))
        let aliasURL = root.appending(path: "alias")
        try FileManager.default.createSymbolicLink(at: aliasURL, withDestinationURL: a.path)
        let alias = LaunchRequest(bottle: Bottle(name: "Alias", path: aliasURL), engine: engine, executable: "demo.exe")
        let other = LaunchRequest(bottle: b, engine: engine, executable: "other.exe", useRosetta: false,
                                  extraEnvironment: ["ExtraMarker": "other"])
        try await service.withIdleBottle(a) {
            for request in [direct, retry, alias] {
                do {
                    let process = try await supervisor.launch(request)
                    _ = await supervisor.waitForExit(processID: process.id, timeoutSeconds: 5)
                    Issue.record("Direct launch accepted during storage edit")
                } catch BottleManagerError.bottleBusy { }
            }
            await #expect(throws: BottleManagerError.self) {
                try await recipes.initializePrefix(bottle: a, engine: engine, useRosetta: false)
            }
            let helperRequest = LaunchRequest(bottle: a, engine: engine, executable: "demo.exe",
                                              useRosetta: false, extraEnvironment: ["ExtraMarker": "helper"])
            let helper = try await supervisor.withInternalMaintenance(bottle: a) {
                try await supervisor.launchAndWait(helperRequest, timeoutSeconds: 5)
            }
            #expect(helper.exitCode == 1)
            let result = try await supervisor.launchAndWait(other, timeoutSeconds: 5)
            #expect(result.exitCode == 1)
            #expect(try String(contentsOf: probeFile, encoding: .utf8) == "demo.exe helper\nother.exe other\n")
        }
        let logs = await supervisor.recentLogs(forBottle: a.id)
        #expect(logs.filter { $0.stream == .system && $0.message.hasPrefix("Started demo.exe") }.count == 1)
        #expect(try String(contentsOf: probeFile, encoding: .utf8) == "demo.exe helper\nother.exe other\n")
        let result = try await supervisor.launchAndWait(direct, timeoutSeconds: 5)
        #expect(result.exitCode == 1)
        #expect(try String(contentsOf: probeFile, encoding: .utf8) == "demo.exe helper\nother.exe other\ndemo.exe direct\n")
    }

    @Test func refusesBusyBottleWithoutWriting() async throws {
        let (root, service, a, b, vdf) = try await fixture()
        defer { try? FileManager.default.removeItem(at: root) }
        try await service.withIdleBottles(a, b) {
            await #expect(throws: BottleManagerError.self) {
                try await service.applyGameStorage(.shared, to: a)
            }
        }
        #expect(!FileManager.default.fileExists(atPath: vdf.path))
        let noSteam = try await service.bottleManager.createBottle(name: "C", engineID: a.configuration.engineID)
        await #expect(throws: SteamIntegrationError.self) {
            try await service.applyGameStorage(.shared, to: noSteam)
        }
    }

    @Test func sharedGamesAreListedOnce() throws {
        let lib = URL(fileURLWithPath: "/tmp/shared-\(UUID())")
        func game(_ bottle: String, _ path: URL) -> InstalledGame {
            InstalledGame(bottleID: UUID(), bottleName: bottle, bottlePath: URL(fileURLWithPath: "/tmp/\(bottle)"),
                          manifest: SteamAppManifest(appID: 7, name: "G", installDir: "G", libraryPath: path))
        }
        let games = [game("A", lib), game("B", lib), game("C", URL(fileURLWithPath: "/tmp/C/steam"))]
        let unique = GameLibraryService.uniqueByInstallation(games)
        #expect(unique.map(\.bottleName) == ["A", "C"])
    }
}
