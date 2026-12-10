import Foundation
import Testing
@testable import LicourCore

@Suite
struct VDFParserTests {
    @Test
    func parsesNestedObjectsCommentsAndEscapes() throws {
        let sample = """
        // Comment at top
        "AppState"
        {
            "appid"     "3241660"
            "name"      "R.E.P.O. \\"Co-op\\""
            "UserConfig"
            {
                "language"  "english"
                "path"      "C:\\\\Program Files (x86)\\\\Steam"
            }
        }
        """

        let root = try VDFParser().parse(sample)
        let appState = root[caseInsensitive: "appstate"]
        #expect(appState?[caseInsensitive: "appid"]?.stringValue == "3241660")
        #expect(appState?[caseInsensitive: "name"]?.stringValue == "R.E.P.O. \"Co-op\"")
        #expect(
            appState?[caseInsensitive: "UserConfig"]?[caseInsensitive: "path"]?.stringValue
                == "C:\\Program Files (x86)\\Steam"
        )
    }

    @Test
    func mapsWindowsPathsToBottleAndExternalMacPaths() {
        let bottleURL = URL(fileURLWithPath: "/tmp/Licour/Bottles/Steam", isDirectory: true)

        let cPath = SteamLibraryScanner.mapWindowsPath(
            "C:\\Program Files (x86)\\Steam",
            inBottle: bottleURL
        )
        #expect(cPath.path == "/tmp/Licour/Bottles/Steam/drive_c/Program Files (x86)/Steam")

        let zPath = SteamLibraryScanner.mapWindowsPath(
            "Z:\\Volumes\\ExternalSSD\\SteamLibrary",
            inBottle: bottleURL
        )
        #expect(zPath.path == "/Volumes/ExternalSSD/SteamLibrary")
    }

    @Test
    func scansModernAndLegacyLibraryFoldersAndManifests() throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("licour-vdf-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let bottleURL = tempRoot.appendingPathComponent("SteamBottle", isDirectory: true)
        let primarySteam = bottleURL
            .appendingPathComponent("drive_c/Program Files (x86)/Steam", isDirectory: true)
        let primarySteamapps = primarySteam.appendingPathComponent("steamapps", isDirectory: true)
        let externalLibrary = tempRoot.appendingPathComponent("ExternalSSD/SteamLibrary", isDirectory: true)
        let externalSteamapps = externalLibrary.appendingPathComponent("steamapps", isDirectory: true)

        try fm.createDirectory(at: primarySteamapps, withIntermediateDirectories: true)
        try fm.createDirectory(at: externalSteamapps, withIntermediateDirectories: true)

        let escapedExternalWinPath = "Z:" + externalLibrary.path.replacingOccurrences(of: "/", with: "\\\\")
        let libraryVDF = """
        "libraryfolders"
        {
            "0"
            {
                "path"      "C:\\\\Program Files (x86)\\\\Steam"
                "label"     ""
            }
            "1"
            {
                "path"      "\(escapedExternalWinPath)"
                "label"     "SSD"
            }
        }
        """
        try libraryVDF.write(
            to: primarySteamapps.appendingPathComponent("libraryfolders.vdf"),
            atomically: true,
            encoding: .utf8
        )

        let repoACF = """
        "AppState"
        {
            "appid"         "3241660"
            "name"          "R.E.P.O."
            "StateFlags"    "4"
            "installdir"    "REPO"
            "SizeOnDisk"    "123456789"
        }
        """
        try repoACF.write(
            to: externalSteamapps.appendingPathComponent("appmanifest_3241660.acf"),
            atomically: true,
            encoding: .utf8
        )

        // Also test legacy libraryfolders format directly
        let legacyVDF = """
        "LibraryFolders"
        {
            "TimeNextStatsReport" "1700000000"
            "1" "\(escapedExternalWinPath)"
        }
        """
        let legacyURL = tempRoot.appendingPathComponent("legacy_libraryfolders.vdf")
        try legacyVDF.write(to: legacyURL, atomically: true, encoding: .utf8)

        let scanner = SteamLibraryScanner()
        let legacyFolders = try scanner.parseLibraryFolders(vdfURL: legacyURL, bottleURL: bottleURL)
        #expect(legacyFolders.map(\.path) == [externalLibrary.standardizedFileURL.path])

        let games = try scanner.scanInstalledGames(inBottle: bottleURL)
        #expect(games.count == 1)
        let repo = try #require(games.first)
        #expect(repo.appID == 3241660)
        #expect(repo.name == "R.E.P.O.")
        #expect(repo.installDir == "REPO")
        #expect(repo.sizeOnDisk == 123_456_789)
        #expect(
            repo.installDirectoryURL.path
                == externalSteamapps.appendingPathComponent("common/REPO").standardizedFileURL.path
        )
    }

    @Test
    func throwsOnMalformedVDF() {
        let invalid = """
        "AppState"
        {
            "appid" "3241660"
        """
        #expect(throws: VDFParserError.self) {
            _ = try VDFParser().parse(invalid)
        }
    }
}
