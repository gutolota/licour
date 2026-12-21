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
}
