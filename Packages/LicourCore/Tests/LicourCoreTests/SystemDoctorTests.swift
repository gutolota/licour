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
    }
}
