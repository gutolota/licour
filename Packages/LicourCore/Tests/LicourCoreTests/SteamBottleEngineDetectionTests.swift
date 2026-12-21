import Foundation
import Testing
import LicourCore

struct SteamBottleEngineDetectionTests {
    private let prefix = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var system: URL { prefix.appendingPathComponent("drive_c/windows/system32") }

    private func engine(_ id: String) -> InstalledEngine {
        let root = prefix.appendingPathComponent("\(id).app/Contents")
        return InstalledEngine(id: id, name: id, version: "16", kind: .wineCX, source: .localImport,
                               rootURL: root, wineBinaryURL: root.appendingPathComponent("bin/wine"))
    }

    private func populate(_ directory: URL, kernel: String = "kernel") throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("ntdll".utf8).write(to: directory.appendingPathComponent("ntdll.dll"))
        try Data(kernel.utf8).write(to: directory.appendingPathComponent("kernel32.dll"))
    }

    @Test func rejectsMissingEmptyAndAmbiguousEvidence() throws {
        defer { try? FileManager.default.removeItem(at: prefix) }
        let first = engine("first"), second = engine("second")
        let directory = "lib/wine/x86_64-windows"
        try populate(first.rootURL.appendingPathComponent(directory), kernel: "")
        #expect(SteamBottleEngineDetection.suggestedEngine(at: prefix, among: [first]) == nil)
        try populate(system, kernel: "")
        #expect(SteamBottleEngineDetection.suggestedEngine(at: prefix, among: [first]) == nil)
        try populate(system)
        try populate(first.rootURL.appendingPathComponent(directory))
        try populate(second.rootURL.appendingPathComponent(directory))
        #expect(SteamBottleEngineDetection.suggestedEngine(at: prefix, among: [first, second]) == nil)
    }

    @Test func rejectsLinksSplitAcrossIdenticalBundles() throws {
        defer { try? FileManager.default.removeItem(at: prefix) }
        let first = engine("first"), second = engine("second")
        try FileManager.default.createDirectory(at: system, withIntermediateDirectories: true)
        for (candidate, name) in [(first, "ntdll.dll"), (second, "kernel32.dll")] {
            let directory = candidate.rootURL.appendingPathComponent("lib/wine/x86_64-windows")
            try populate(directory)
            try FileManager.default.createSymbolicLink(at: system.appendingPathComponent(name),
                                                       withDestinationURL: directory.appendingPathComponent(name))
        }
        #expect(SteamBottleEngineDetection.suggestedEngine(at: prefix, among: [first]) == nil)
        let kernel = system.appendingPathComponent("kernel32.dll")
        try FileManager.default.removeItem(at: kernel)
        try FileManager.default.createSymbolicLink(at: kernel, withDestinationURL:
            first.rootURL.appendingPathComponent("lib/wine/x86_64-windows/kernel32.dll"))
        #expect(SteamBottleEngineDetection.suggestedEngine(at: prefix, among: [second, first]) == first)
    }

    @Test func matchesCopiedWineLibraries() throws {
        defer { try? FileManager.default.removeItem(at: prefix) }
        let expected = engine("lab"), other = engine("other")
        try populate(system)
        try populate(expected.rootURL.appendingPathComponent("lib/wine/aarch64-windows"))
        try populate(other.rootURL.appendingPathComponent("lib/wine/x86_64-windows"), kernel: "different")
        #expect(SteamBottleEngineDetection.suggestedEngine(at: prefix, among: [other, expected]) == expected)
    }
}
