import Foundation
import Testing
@testable import LicourCore

@Suite
struct BottleAssetReuseTests {
    @Test
    func reusesSteamAndCrossUsernameAppDataWithoutTouchingSystemFiles() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("licour-reuse-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }

        let srcPath = tmp.appendingPathComponent("src-x86", isDirectory: true)
        let dstPath = tmp.appendingPathComponent("dst-arm64", isDirectory: true)

        // Build source x86_64 bottle with Steam + crossover user AppData + x86 system.reg
        let srcSteam = srcPath.appendingPathComponent("drive_c/Program Files (x86)/Steam", isDirectory: true)
        try fm.createDirectory(at: srcSteam.appendingPathComponent("logs"), withIntermediateDirectories: true)
        try fm.createDirectory(at: srcSteam.appendingPathComponent("config"), withIntermediateDirectories: true)
        try Data("steam-bin".utf8).write(to: srcSteam.appendingPathComponent("steam.exe"))
        try Data("login-vdf".utf8).write(to: srcSteam.appendingPathComponent("config/loginusers.vdf"))
        try Data("old-log".utf8).write(to: srcSteam.appendingPathComponent("logs/connection_log.txt"))
        try Data("x86-reg".utf8).write(to: srcPath.appendingPathComponent("system.reg"))

        let srcAppData = srcPath.appendingPathComponent("drive_c/users/crossover/AppData", isDirectory: true)
        try fm.createDirectory(at: srcAppData.appendingPathComponent("LocalLow/semiwork/REPO"), withIntermediateDirectories: true)
        try fm.createDirectory(at: srcAppData.appendingPathComponent("Roaming/Insomniac Games/Spider-Man"), withIntermediateDirectories: true)
        try fm.createDirectory(at: srcAppData.appendingPathComponent("Roaming/Microsoft/Windows"), withIntermediateDirectories: true)
        try Data("repo-save".utf8).write(to: srcAppData.appendingPathComponent("LocalLow/semiwork/REPO/save.es3"))
        try Data("pso-cache".utf8).write(to: srcAppData.appendingPathComponent("Roaming/Insomniac Games/Spider-Man/cache.pso"))

        // Build destination ARM64 bottle with `tamiosso` user profile & its own system.reg
        try fm.createDirectory(at: dstPath.appendingPathComponent("drive_c/users/tamiosso/AppData/Roaming"), withIntermediateDirectories: true)
        try Data("arm64-reg".utf8).write(to: dstPath.appendingPathComponent("system.reg"))

        let srcBottle = Bottle(name: "Steam x86", path: srcPath, configuration: BottleConfiguration(engineArchitecture: .x86_64))
        let dstBottle = Bottle(name: "Steam ARM64", path: dstPath, configuration: BottleConfiguration(engineArchitecture: .arm64))

        let report = try BottleAssetReuseService().reuseAssets(from: srcBottle, to: dstBottle)
        #expect(report.steamCloned == true)
        #expect(fm.fileExists(atPath: dstBottle.defaultSteamDirectoryURL.appendingPathComponent("steam.exe").path))
        #expect(fm.fileExists(atPath: dstBottle.defaultSteamDirectoryURL.appendingPathComponent("config/loginusers.vdf").path))
        // Ephemeral Steam logs are cleaned so fresh bottle launches cleanly
        #expect(!fm.fileExists(atPath: dstBottle.defaultSteamDirectoryURL.appendingPathComponent("logs").path))

        // Game AppData mapped from `crossover` -> `tamiosso`, skipping Microsoft/OS dirs
        #expect(fm.fileExists(atPath: dstPath.appendingPathComponent("drive_c/users/tamiosso/AppData/LocalLow/semiwork/REPO/save.es3").path))
        #expect(fm.fileExists(atPath: dstPath.appendingPathComponent("drive_c/users/tamiosso/AppData/Roaming/Insomniac Games/Spider-Man/cache.pso").path))
        #expect(!fm.fileExists(atPath: dstPath.appendingPathComponent("drive_c/users/tamiosso/AppData/Roaming/Microsoft").path))
        #expect(report.appDataItemsCloned.contains("AppData/LocalLow/semiwork"))
        #expect(report.appDataItemsCloned.contains("AppData/Roaming/Insomniac Games"))

        // Destination architecture registry untouched!
        let dstReg = try String(contentsOf: dstPath.appendingPathComponent("system.reg"), encoding: .utf8)
        #expect(dstReg == "arm64-reg")

        // Layer provenance metadata written cleanly
        let layer = try #require(BottleAssetReuseService.layerMetadata(for: dstBottle))
        #expect(layer.baseBottleID == srcBottle.id)
        #expect(layer.baseBottleName == "Steam x86")
        #expect(layer.steamCloned == true)
    }

    @Test
    func autoDisablesSteamCEFGPUOnARM64D3DMetalOnly() {
        let root = URL(fileURLWithPath: "/tmp/engine", isDirectory: true)
        let arm64Engine = InstalledEngine(
            id: "metalsharp-16",
            name: "MetalSharp",
            version: "16.0",
            kind: .wineCX,
            source: .localImport,
            rootURL: root,
            wineBinaryURL: root.appendingPathComponent("bin/wine"),
            architecture: .arm64
        )
        let x86Engine = InstalledEngine(
            id: "licour-wine-x86",
            name: "Licour Wine",
            version: "26.3.0-2",
            kind: .wineCX,
            source: .localImport,
            rootURL: root,
            wineBinaryURL: root.appendingPathComponent("bin/wine"),
            architecture: .x86_64
        )
        let d3dBottle = Bottle(
            name: "ARM64 D3DMetal",
            path: URL(fileURLWithPath: "/tmp/b1", isDirectory: true),
            configuration: BottleConfiguration(
                graphicsBackend: .d3dmetal,
                steamOptions: SteamBottleOptions(disableCEFGPUAcceleration: false),
                engineArchitecture: .arm64
            )
        )
        let dxmtBottle = Bottle(
            name: "ARM64 DXMT",
            path: URL(fileURLWithPath: "/tmp/b2", isDirectory: true),
            configuration: BottleConfiguration(
                graphicsBackend: .dxmt,
                steamOptions: SteamBottleOptions(disableCEFGPUAcceleration: false),
                engineArchitecture: .arm64
            )
        )

        let arm64D3DArgs = SteamIntegrationService.effectiveSteamLaunchArguments(for: d3dBottle, engine: arm64Engine)
        #expect(arm64D3DArgs.contains("-cef-disable-gpu"))

        // No duplicate when already requested via bottle option
        var alreadyDisabled = d3dBottle
        alreadyDisabled.configuration.steamOptions = SteamBottleOptions(disableCEFGPUAcceleration: true)
        let dedupArgs = SteamIntegrationService.effectiveSteamLaunchArguments(for: alreadyDisabled, engine: arm64Engine)
        #expect(dedupArgs.filter { $0 == "-cef-disable-gpu" }.count == 1)

        // x86_64 + D3DMetal and ARM64 + DXMT are unaffected
        #expect(!SteamIntegrationService.effectiveSteamLaunchArguments(for: d3dBottle, engine: x86Engine).contains("-cef-disable-gpu"))
        #expect(!SteamIntegrationService.effectiveSteamLaunchArguments(for: dxmtBottle, engine: arm64Engine).contains("-cef-disable-gpu"))
    }
}
