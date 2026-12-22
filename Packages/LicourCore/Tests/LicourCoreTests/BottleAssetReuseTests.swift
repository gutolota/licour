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
    }
}
