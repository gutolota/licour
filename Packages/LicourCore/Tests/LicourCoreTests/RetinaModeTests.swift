import Foundation
import Testing
@testable import LicourCore

@Suite
struct RetinaModeTests {
    @Test func followsMacBackingScaleOnlyWithRetina() {
        var config = BottleConfiguration(retinaMode: true)
        func wantsHiDPI(_ scale: Double) -> Bool {
            SteamIntegrationService.DisplaySettings(config, backingScale: scale).compensate
        }
        #expect(wantsHiDPI(2))
        #expect(!wantsHiDPI(1))
        #expect(!wantsHiDPI(.nan))
        config.retinaMode = false
        #expect(!wantsHiDPI(2))
        config.retinaMode = true
        config.retinaDPICompensation = false
        #expect(!wantsHiDPI(2))
    }

    @Test func regArgumentsForEnabled() {
        #expect(RetinaMode.regArguments(enabled: true) ==
            ["add", "HKCU\\Software\\Wine\\Mac Driver", "/v", "RetinaMode", "/t", "REG_SZ", "/d", "y", "/f"])
    }

    @Test func regArgumentsForDisabled() {
        let args = RetinaMode.regArguments(enabled: false)
        #expect(args.contains("n"))
        #expect(!args.contains("y"))
    }

    @Test func oldBottleJSONWithoutFieldDecodesAsDisabled() throws {
        let json = #"{"windowsVersion":"win10","graphicsBackend":"dxmt","syncMode":"msync","metalHUDEnabled":false,"environmentVariables":{},"dllOverrides":{}}"#
        let config = try JSONDecoder().decode(BottleConfiguration.self, from: Data(json.utf8))
        #expect(config.retinaMode == false)
        #expect(config.retinaDPICompensation == false)
    }

    @Test func roundTripKeepsRetinaMode() throws {
        var config = BottleConfiguration()
        config.retinaMode = true
        config.retinaDPICompensation = true
        let back = try JSONDecoder().decode(BottleConfiguration.self, from: JSONEncoder().encode(config))
        #expect(back.retinaMode)
        #expect(back.retinaDPICompensation)
    }

    @Test func steamRecipeEnablesRetinaByDefault() throws {
        let json = #"{"schemaVersion":1,"id":"x","name":"X","windowsVersion":"win10","graphicsBackend":"dxmt","syncMode":"msync","environmentVariables":{},"dllOverrides":{},"retinaMode":true}"#
        let recipe = try JSONDecoder().decode(BottleRecipe.self, from: Data(json.utf8))
        #expect(recipe.makeConfiguration().retinaMode)
        #expect(recipe.makeConfiguration().retinaDPICompensation)
        let legacy = json.replacingOccurrences(of: #","retinaMode":true"#, with: "")
        #expect(try JSONDecoder().decode(BottleRecipe.self, from: Data(legacy.utf8)).makeConfiguration().retinaMode == false)
    }
}
