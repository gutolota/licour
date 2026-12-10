import Darwin
import Foundation
import Testing
@testable import LicourCore

@Suite struct GameArtworkServiceTests {
    private func fixtureRoot() throws -> URL {
        // macOS may spell this directory through the system /var symlink.
        let path = try #require(realpath(FileManager.default.temporaryDirectory.path, nil))
        defer { free(path) }
        return URL(fileURLWithFileSystemRepresentation: path, isDirectory: true, relativeTo: nil)
            .appendingPathComponent(UUID().uuidString)
    }

    private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAACklEQVR4nGMAAQAABQABDQottAAAAABJRU5ErkJggg==")!

    @Test func usesIdentifiableSteamArtworkBeforeNetwork() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let steam = root.appendingPathComponent("Steam")
        let directory = steam.appendingPathComponent("appcache/librarycache/42/0792bd657a88c95b72c337de40de3f80151557a1")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let logo = directory.appendingPathComponent("logo.png")
        try png.write(to: logo)
        let service = GameArtworkService(paths: LicourPaths(baseDirectory: root)) { _ in
            Issue.record("Identifiable Steam artwork should not use the network")
            throw URLError(.notConnectedToInternet)
        }
        let resolved = try await service.artwork(appID: 42, kind: .logo, steamDirectory: steam)
        #expect(resolved?.resolvingSymlinksInPath() == logo.resolvingSymlinksInPath())
        #expect(!FileManager.default.fileExists(atPath: service.localURL(appID: 42, kind: .logo).path))
    }

    @Test func rejectsInvalidAndOversizedDownloads() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = GameArtworkService(paths: LicourPaths(baseDirectory: root)) { [png] url in
            url.path.contains("/1/") ? Data("<html>not artwork</html>".utf8)
                : png + Data(count: 8 * 1024 * 1024)
        }
        for id in [1, 2] {
            #expect(try await service.artwork(appID: id, kind: .logo) == nil)
            #expect(!FileManager.default.fileExists(atPath: service.localURL(appID: id, kind: .logo).path))
        }
    }

    @Test func corruptCacheFallsBackOffline() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = GameArtworkService(paths: LicourPaths(baseDirectory: root)) { _ in
            throw URLError(.notConnectedToInternet)
        }
        let local = service.localURL(appID: 1, kind: .header)
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: local)
        #expect(try await service.artwork(appID: 1, kind: .header) == nil)
    }

    @Test func replacesCorruptArtworkInFullCache() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = LicourPaths(baseDirectory: root)
        let service = GameArtworkService(paths: paths) { [png] _ in png }
        for id in 1...64 {
            let url = service.localURL(appID: id, kind: .logo)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try (id == 1 ? Data("corrupt".utf8) : png).write(to: url)
        }
        let url = service.localURL(appID: 1, kind: .logo)
        #expect(try await service.artwork(appID: 1, kind: .logo) == url)
        #expect(try Data(contentsOf: url) == png)
        let offline = GameArtworkService(paths: paths) { _ in throw URLError(.notConnectedToInternet) }
        #expect(try await offline.artwork(appID: 1, kind: .logo) == url)
        #expect(try await service.artwork(appID: 65, kind: .logo) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: url.deletingLastPathComponent().path) == [url.lastPathComponent])
    }

    @Test func preservesSymlinkAtArtworkDestination() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = GameArtworkService(paths: LicourPaths(baseDirectory: root)) { [png] _ in png }
        let url = service.localURL(appID: 1, kind: .logo)
        let outside = root.appendingPathComponent("outside")
        let sentinel = Data("outside cache".utf8)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try sentinel.write(to: outside)
        try FileManager.default.createSymbolicLink(at: url, withDestinationURL: outside)
        #expect(try await service.artwork(appID: 1, kind: .logo) == nil)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: url.path) == outside.path)
        #expect(try Data(contentsOf: outside) == sentinel)
    }

    @Test func cacheRejectsSymlinkAboveCacheDirectory() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let outside = root.appendingPathComponent("outside")
        let link = root.appendingPathComponent("linked")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        let service = GameArtworkService(paths: LicourPaths(baseDirectory: link.appendingPathComponent("nested"))) { [png] _ in png }
        #expect(try await service.artwork(appID: 1, kind: .logo) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
    }

    @Test func fullCachePreservesExistingEntries() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = GameArtworkService(paths: LicourPaths(baseDirectory: root)) { [png] _ in png }
        for id in 1...64 {
            _ = try #require(try await service.artwork(appID: id, kind: .logo), "Entry \(id) should fit")
        }
        #expect(try await service.artwork(appID: 65, kind: .logo) == nil)
        #expect(FileManager.default.fileExists(atPath: service.localURL(appID: 1, kind: .logo).path))
        #expect(FileManager.default.fileExists(atPath: service.localURL(appID: 2, kind: .logo).path))
    }

    @Test func downloadedArtworkIsReusedOffline() async throws {
        let root = try fixtureRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = LicourPaths(baseDirectory: root)
        let service = GameArtworkService(paths: paths) { [png] url in
            #expect(url.absoluteString == "https://cdn.cloudflare.steamstatic.com/steam/apps/42/logo.png")
            return png
        }
        let local = try #require(try await service.artwork(appID: 42, kind: .logo))
        #expect(try Data(contentsOf: local) == png)
        let offline = GameArtworkService(paths: paths) { _ in
            Issue.record("Valid cached artwork should not use the network")
            throw URLError(.notConnectedToInternet)
        }
        #expect(try await offline.artwork(appID: 42, kind: .logo) == local)
    }
}
