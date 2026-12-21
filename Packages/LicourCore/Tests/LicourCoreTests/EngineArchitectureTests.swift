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
