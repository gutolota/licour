import Foundation
import Testing
@testable import LicourCore

struct SteamBottleImportTests {
    private let fm = FileManager.default
    private let root: URL = {
        let temp = NSTemporaryDirectory()
        return URL(fileURLWithPath: temp.hasPrefix("/var/") ? "/private" + temp : temp)
            .appendingPathComponent(UUID().uuidString)
    }()
    private var paths: LicourPaths { LicourPaths(baseDirectory: root.appendingPathComponent("Data")) }
    private var prefix: URL { root.appendingPathComponent("External") }
    private let exe = "drive_c/Program Files (x86)/Steam/steam.exe"

    private func fixture(_ url: URL) throws {
        for file in [exe, "system.reg", "user.reg"] {
            let target = url.appendingPathComponent(file)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: target)
        }
        try fm.createDirectory(at: url.appendingPathComponent("dosdevices"), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: url.appendingPathComponent("dosdevices/c:").path,
                                  withDestinationPath: "../drive_c")
    }

    private func setup() async throws -> InstalledEngine {
        try fixture(prefix)
        let bin = root.appendingPathComponent("Wine/bin")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let wine = bin.appendingPathComponent("wine")
        try Data(EngineArchitectureTests.arm64Header).write(to: wine)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wine.path)
        return try await EngineManager(paths: paths).importEngine(from: bin.deletingLastPathComponent(), name: "Test", version: "1")
    }

    @Test func rejectsOverlapsAndChangesOfOwnership() async throws {
        defer { try? fm.removeItem(at: root) }
        let engine = try await setup()
        let nested = prefix.appendingPathComponent("other")
        try fixture(nested)
        let manager = BottleManager(paths: paths)
        var bottle = try await manager.importSteamBottle(at: prefix, name: "Lab", engine: engine)
        let sibling = root.appendingPathComponent("External2")
        try fixture(sibling)
        await #expect(throws: BottleManagerError.self) {
            try await manager.importSteamBottle(at: sibling, name: " lab ", engine: engine)
        }
        await #expect(throws: BottleManagerError.self) {
            try await manager.importSteamBottle(at: sibling, name: "  ", engine: engine)
        }
        var stale = engine
        stale.architecture = .x86_64
        await #expect(throws: EngineManagerError.self) {
            try await manager.importSteamBottle(at: sibling, name: "Stale", engine: stale)
        }
        for url in [prefix, nested] {
            await #expect(throws: (any Error).self) {
                try await manager.importSteamBottle(at: url, name: UUID().uuidString, engine: engine)
            }
        }
        await #expect(throws: (any Error).self) {
            try await manager.createBottle(name: "Managed", customDirectory: prefix)
        }
        bottle.isExternalLocation = false
        await #expect(throws: (any Error).self) { try await manager.updateBottle(bottle) }
        #expect(try await manager.listBottles().count == 1)
    }

    @Test(arguments: ["system.reg", "user.reg", "drive_c", "dosdevices/c:", "steam.exe", "root", "engine", "metadata", "missing"])
    func rejectsInvalidSource(_ component: String) async throws {
        defer { try? fm.removeItem(at: root) }
        let engine = try await setup()
        var url = prefix
        switch component {
        case "root":
            url = root.appendingPathComponent("Alias")
            try fm.createSymbolicLink(at: url, withDestinationURL: prefix)
        case "engine": try fm.removeItem(at: engine.wineBinaryURL)
        case "metadata": try Data().write(to: prefix.appendingPathComponent(BottleManager.metadataFilename))
        case "missing": try fm.removeItem(at: prefix.appendingPathComponent(exe))
        default:
            let item = prefix.appendingPathComponent(component == "steam.exe" ? exe : component)
            let outside = root.appendingPathComponent("Outside")
            if component == "dosdevices/c:" {
                try fm.removeItem(at: item)
                try fm.createDirectory(at: outside, withIntermediateDirectories: true)
            } else {
                try fm.moveItem(at: item, to: outside)
            }
            try fm.createSymbolicLink(at: item, withDestinationURL: outside)
        }
        let manager = BottleManager(paths: paths)
        await #expect(throws: (any Error).self) {
            try await manager.importSteamBottle(at: url, name: "Lab", engine: engine)
        }
        #expect(try await manager.listBottles().isEmpty)
    }

    @Test func roundTrip() async throws {
        defer { try? fm.removeItem(at: root) }
        let engine = try await setup()
        let before = try fm.subpathsOfDirectory(atPath: prefix.path).sorted()
        let manager = BottleManager(paths: paths)
        var bottle = try await manager.importSteamBottle(at: prefix, name: " Lab ", engine: engine)
        #expect(bottle.name == "Lab" && bottle.isExternalLocation)
        #expect(bottle.path.path == prefix.path)
        #expect(bottle.recipeID == "steam")
        #expect(bottle.configuration.engineID == engine.id)
        #expect(bottle.configuration.engineArchitecture == .arm64)
        #expect(bottle.configuration.retinaMode && bottle.configuration.retinaDPICompensation)
        #expect(bottle.configuration.steamOptions != nil)
        bottle.name = "Edited"
        _ = try await manager.updateBottle(bottle)
        let reopened = BottleManager(paths: paths, trash: { _ in Issue.record("Unexpected trash") })
        let saved = try await reopened.bottle(idOrName: "Edited")
        #expect(saved?.configuration == bottle.configuration)
        #expect(try fm.subpathsOfDirectory(atPath: prefix.path).sorted() == before)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(bottle).write(to: prefix.appendingPathComponent(BottleManager.metadataFilename))
        await #expect(throws: CleanupError.self) { try await reopened.trashBottle(id: bottle.id, expectedPath: prefix) }
        try await reopened.unregisterBottle(id: bottle.id)
        #expect(try await reopened.listBottles().isEmpty)
        #expect(try Data(contentsOf: prefix.appendingPathComponent(exe)) == Data("fixture".utf8))
    }
}
