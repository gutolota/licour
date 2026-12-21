import Foundation
import Testing
@testable import LicourCore

@Suite
struct EngineArchitectureTests {
    @Test
    func legacyEngineJSONDecodesAsX86() throws {
        let json = #"{"id":"e","name":"E","version":"1","kind":"wineCX","source":"localImport","rootURL":"file:///tmp/e/","wineBinaryURL":"file:///tmp/e/bin/wine","supportsDXMT":true,"supportsD3DMetal":false,"installedAt":0}"#
        let e = try JSONDecoder().decode(InstalledEngine.self, from: Data(json.utf8))
        #expect(e.architecture == nil)
        #expect(e.effectiveArchitecture == .x86_64)
    }

    @Test
    func arm64RoundTrips() throws {
        let e = InstalledEngine(id: "a", name: "A", version: "16.0", kind: .wineUpstream, source: .localImport,
                                rootURL: URL(fileURLWithPath: "/tmp/a"), wineBinaryURL: URL(fileURLWithPath: "/tmp/a/bin/wine"),
                                architecture: .arm64)
        let back = try JSONDecoder().decode(InstalledEngine.self, from: JSONEncoder().encode(e))
        #expect(back.effectiveArchitecture == .arm64)
    }

    /// arm64 is opt-in: name sorting puts "MetalSharp-Wine" before "Wine 11", so every
    /// implicit default must skip arm64 engines unless the bottle itself is arm64.
    @Test
    func implicitDefaultEngineIsNeverArm64ForX86() async throws {
        func engine(_ id: String, _ name: String, _ version: String, _ arch: EngineArchitecture?) -> InstalledEngine {
            InstalledEngine(id: id, name: name, version: version, kind: .wineCX, source: .localImport,
                            rootURL: URL(fileURLWithPath: "/tmp/\(id)"), wineBinaryURL: URL(fileURLWithPath: "/tmp/\(id)/bin/wine"),
                            architecture: arch)
        }
        let ms = engine("ms", "MetalSharp-Wine 16.0", "16.0", .arm64)
        let cx = engine("cx", "WineCX", "24.0", nil)
        let w11 = engine("w11", "Wine 11", "wine-11.0", .x86_64)
        #expect(InstalledEngine.implicitDefault(in: [ms, cx, w11])?.id == "w11")
        #expect(InstalledEngine.implicitDefault(in: [ms, cx])?.id == "cx")
        #expect(InstalledEngine.implicitDefault(in: [ms]) == nil)
        #expect(InstalledEngine.implicitDefault(in: [ms, cx], architecture: .arm64)?.id == "ms")

        // Steam's fallback for a bottle without engineID follows the bottle's architecture.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("licour-default-engine-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = LicourPaths(baseDirectory: root)
        let engines = EngineManager(paths: paths)
        for (name, header) in [("MetalSharp-Wine", Self.arm64Header), ("WineCX", Self.x86Header)] {
            let bin = root.appendingPathComponent("src/\(name)/bin")
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            try Data(header).write(to: bin.appendingPathComponent("wine"))
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("wine").path)
            _ = try await engines.importEngine(from: bin.deletingLastPathComponent(), name: name, version: "1")
        }
        let service = SteamIntegrationService(paths: paths, engineManager: engines)
        for arch in [EngineArchitecture.x86_64, .arm64] {
            var bottle = Bottle(name: "B", path: root.appendingPathComponent("b"))
            bottle.configuration.engineArchitecture = arch
            let resolved = try await service.resolveEngine(for: bottle)
            #expect(resolved.effectiveArchitecture == arch)
            bottle.configuration.engineID = "missing"
            do {
                _ = try await service.resolveEngine(for: bottle)
                Issue.record("Substituted a different engine for a missing pin")
            } catch EngineManagerError.engineNotFound(let id) {
                #expect(id == "missing")
            }
        }
    }

    static let arm64Header: [UInt8] = [0xcf, 0xfa, 0xed, 0xfe, 0x0c, 0x00, 0x00, 0x01]
    static let x86Header: [UInt8] = [0xcf, 0xfa, 0xed, 0xfe, 0x07, 0x00, 0x00, 0x01]

    @Test
    func detectsMachOArchitecture() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("macho-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func write(_ name: String, _ bytes: [UInt8]) throws -> URL {
            let u = dir.appendingPathComponent(name); try Data(bytes).write(to: u); return u
        }
        let arm = try write("arm", Self.arm64Header)
        let x86 = try write("x86", Self.x86Header)
        let sh = try write("sh", Array("#!/bin/sh\n".utf8))
        #expect(MachOArchitecture.detect(arm) == .arm64)
        #expect(MachOArchitecture.detect(x86) == .x86_64)
        #expect(MachOArchitecture.detect(sh) == nil)
        // /usr/bin/true is a universal (fat) binary on current macOS: fat binaries return nil.
        #expect(MachOArchitecture.detect(URL(fileURLWithPath: "/usr/bin/true")) == nil)
    }

    /// The MetalSharp-Wine 16.0 tarball's `bin/wine` is a shell script that execs the arm64
    /// `bin/wine-launcher`; `bin/wineserver` is arm64 too. Detection must look past the script.
    @Test
    func detectsEngineArchitectureBehindWineShellScript() throws {
        let bin = FileManager.default.temporaryDirectory.appendingPathComponent("macho-eng-\(UUID().uuidString)/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bin.deletingLastPathComponent()) }
        let wine = bin.appendingPathComponent("wine")
        try Data("#!/bin/sh\nexec \"$here/bin/wine-launcher\" \"$@\"\n".utf8).write(to: wine)
        #expect(MachOArchitecture.detectEngine(wineBinary: wine) == nil)

        try Data(Self.arm64Header).write(to: bin.appendingPathComponent("wineserver"))
        #expect(MachOArchitecture.detectEngine(wineBinary: wine) == .arm64)

        try Data(Self.x86Header).write(to: wine)
        #expect(MachOArchitecture.detectEngine(wineBinary: wine) == .x86_64)
    }
}
