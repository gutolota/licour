import Foundation
import Testing
@testable import LicourCore

@Suite
struct SystemDoctorTests {
    @Test
    func systemDoctorProducesAllExpectedChecks() {
        let report = SystemDoctor().run()
        #expect(!report.checks.isEmpty)

        let ids = Set(report.checks.map(\.id))
        #expect(ids.contains("architecture"))
        #expect(ids.contains("macos-version"))
        #expect(ids.contains("rosetta2"))
        #expect(ids.contains("cli-tools"))
        #expect(ids.contains("local-layers"))
        #expect(!ids.contains { $0.hasPrefix("fex-") })  // no arm64 engines, no FEX checks
    }

    @Test
    func reportsFEXForArm64EnginesOnly() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("licour-doctor-fex-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        func engine(_ id: String, _ arch: EngineArchitecture?, fex: Bool) throws -> InstalledEngine {
            let engineRoot = root.appendingPathComponent(id, isDirectory: true)
            let dir = engineRoot.appendingPathComponent("lib/wine/aarch64-windows", isDirectory: true)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            if fex { try Data("MZ".utf8).write(to: dir.appendingPathComponent("libarm64ecfex.dll")) }
            return InstalledEngine(id: id, name: id, version: "16.0", kind: .wineUpstream, source: .localImport,
                                   rootURL: engineRoot, wineBinaryURL: engineRoot.appendingPathComponent("bin/wine"),
                                   architecture: arch)
        }
        let ok = try engine("ms-ok", .arm64, fex: true)
        let missing = try engine("ms-missing", .arm64, fex: false)
        let legacy = try engine("legacy", nil, fex: false)

        let report = SystemDoctor().run(engines: [ok, missing, legacy])
        let fex = report.checks.filter { $0.id.hasPrefix("fex-") }
        #expect(fex.map(\.id) == ["fex-ms-ok", "fex-ms-missing"])
        #expect(fex[0].status == .pass)
        #expect(fex[0].summary.hasPrefix("FEX: ok"))
        #expect(fex[1].status == .fail)
        #expect(fex[1].summary.hasPrefix("FEX: missing"))
        #expect(report.hasFailures)
    }
}
