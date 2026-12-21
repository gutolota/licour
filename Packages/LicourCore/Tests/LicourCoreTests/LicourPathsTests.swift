import Foundation
import Testing
@testable import LicourCore

@Suite
struct LicourPathsTests {
    @Test
    func licourHomeOverridesDefaultBaseDirectory() {
        #expect(LicourPaths(environment: ["LICOUR_HOME": "/tmp/lh"]).baseDirectory.path == "/tmp/lh")
        #expect(LicourPaths(environment: ["LICOUR_HOME": "/tmp/lh"]).enginesIndexFile.path == "/tmp/lh/engines.json")

        let defaultPath = LicourPaths(environment: [:]).baseDirectory.path
        #expect(defaultPath.hasSuffix("/Library/Application Support/Licour"))
        #expect(LicourPaths(environment: ["LICOUR_HOME": ""]).baseDirectory.path == defaultPath)

        // An explicit base directory always wins over the environment.
        let explicit = URL(fileURLWithPath: "/tmp/explicit", isDirectory: true)
        #expect(LicourPaths(baseDirectory: explicit, environment: ["LICOUR_HOME": "/tmp/lh"]).baseDirectory == explicit)
    }
}
