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
        let service = CleanupService(paths: paths)
        #expect(try service.bytes(in: .installers) == 13)
        try service.clear(.installers)
        #expect(try service.bytes(in: .installers) == 0)
        #expect(fm.fileExists(atPath: cache.path))
        #expect(try Data(contentsOf: log) == Data([1]))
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
