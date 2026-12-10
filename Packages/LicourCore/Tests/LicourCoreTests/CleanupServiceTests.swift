import Foundation
import Testing
@testable import LicourCore

struct CleanupServiceTests {
    private func fixtureRoot() -> URL {
        let temp = NSTemporaryDirectory()
        // macOS can spell the system temp directory with the /var symlink.
        let physicalTemp = temp.hasPrefix("/var/") ? "/private" + temp : temp
        return URL(fileURLWithPath: physicalTemp).appendingPathComponent(UUID().uuidString)
    }

    @Test func clearsOnlyAllowlistedCache() throws {
        let root = fixtureRoot()
        let paths = LicourPaths(baseDirectory: root)
        let cache = paths.cacheDirectory.appendingPathComponent("Installers")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        try fm.createDirectory(at: paths.logsDirectory, withIntermediateDirectories: true)
        let log = paths.logsDirectory.appendingPathComponent("keep")
        try Data([1]).write(to: log)
        try Data(count: 13).write(to: cache.appendingPathComponent("installer.exe"))
        let other = cache.appendingPathComponent("notes.txt")
        try Data([2]).write(to: other)
        let directory = cache.appendingPathComponent("directory.exe")
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        let nested = directory.appendingPathComponent("save.dat")
        try Data([3]).write(to: nested)
        let service = CleanupService(paths: paths)
        #expect(try service.bytes(in: .installers) == 13)
        try service.clear(.installers)
        #expect(try service.bytes(in: .installers) == 0)
        #expect(fm.fileExists(atPath: cache.path))
        #expect(try Data(contentsOf: log) == Data([1]))
        #expect(try Data(contentsOf: other) == Data([2]))
        #expect(try Data(contentsOf: nested) == Data([3]))
    }

    @Test func artworkCleanupProtectsRegisteredLegacyBottle() throws {
        let root = fixtureRoot()
        let paths = LicourPaths(baseDirectory: root)
        let service = CleanupService(paths: paths)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let artwork = service.directory(for: .artwork)
        let bottle = artwork.appendingPathComponent("42", isDirectory: true)
        try fm.createDirectory(at: bottle, withIntermediateDirectories: true)
        let protected = bottle.appendingPathComponent("header.jpg")
        try Data([7]).write(to: protected)
        let normal = artwork.appendingPathComponent("43", isDirectory: true)
        try fm.createDirectory(at: normal, withIntermediateDirectories: true)
        let cached = normal.appendingPathComponent("header.jpg")
        try Data([8, 9]).write(to: cached)
        let alias = root.appendingPathComponent("artwork-alias", isDirectory: true)
        try fm.createSymbolicLink(at: alias, withDestinationURL: artwork)
        let entry = BottleIndexEntry(id: UUID(), name: "Legacy", path: alias.appendingPathComponent("42"), isExternalLocation: true)
        try JSONEncoder().encode([entry]).write(to: paths.bottlesIndexFile)
        #expect(throws: CleanupError.self) { try service.bytes(in: .artwork) }
        #expect(throws: CleanupError.self) { try service.clear(.artwork) }
        #expect(try Data(contentsOf: protected) == Data([7]))
        #expect(try Data(contentsOf: cached) == Data([8, 9]))
        try JSONEncoder().encode([BottleIndexEntry]()).write(to: paths.bottlesIndexFile)
        #expect(try service.bytes(in: .artwork) == 3)
        try service.clear(.artwork)
        #expect(!fm.fileExists(atPath: cached.path))
        #expect(fm.fileExists(atPath: normal.path))
    }

    @Test(arguments: ["Cache", "Installers", "nested"])
    func rejectsSymlinksWithoutTouchingSentinel(component: String) throws {
        let root = fixtureRoot()
        let paths = LicourPaths(baseDirectory: root)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let outside = root.appendingPathComponent("outside")
        let sentinel = outside.appendingPathComponent("sentinel")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data([7]).write(to: sentinel)
        let cache = paths.cacheDirectory.appendingPathComponent("Installers")
        let link = switch component {
        case "Cache": paths.cacheDirectory
        case "Installers": cache
        default: cache.appendingPathComponent("nested")
        }
        try fm.createDirectory(at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: outside)
        let service = CleanupService(paths: paths)
        #expect(throws: CleanupError.self) { try service.clear(.installers) }
        #expect(try Data(contentsOf: sentinel) == Data([7]))
    }
}
