import Foundation
import Testing
@testable import LicourCore

private actor RecordingTransport: CommunityAOTProfileTransport {
    private(set) var uploads: [(CommunityAOTProfile, URL)] = []

    func upload(_ profile: CommunityAOTProfile, to endpoint: URL) async throws {
        uploads.append((profile, endpoint))
    }
}

@Suite
struct CommunityAOTProfileTests {
    @Test
    func telemetryUploadIsDisabledByDefaultAndNeverCallsNetwork() async throws {
        let cfg = CommunityTelemetryConfiguration()
        #expect(cfg.downloadEnabled == true)
        #expect(cfg.profilesBaseURL.absoluteString.contains("gutolota/licour-aot-profiles"))
        #expect(cfg.uploadEnabled == false)
        #expect(cfg.endpointURL == nil)
        #expect(cfg.isRemoteActive == false)

        let transport = RecordingTransport()
        let service = CommunityAOTProfileService(configuration: cfg, transport: transport)
        let sha = String(repeating: "a", count: 64)
        let profile = CommunityAOTProfile(peSHA256: sha, moduleName: "Spider-Man.exe", hotRVAs: ["0x1000"])

        let shareURL = service.githubShareURL(for: profile)
        #expect(shareURL.absoluteString.contains("gutolota/licour-aot-profiles/issues/new"))
        #expect(shareURL.absoluteString.contains("Spider-Man.exe"))

        let res = try await service.submitIfEnabled(profile)
        #expect(res == .skippedDisabled)
        #expect(await transport.uploads.isEmpty)
    }

    @Test
    func exportSanitizesPIIAndImportMergesWithQuarantineWinning() throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("licour-comm-prof-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmp) }

        let paths = LicourPaths(baseDirectory: tmp)
        try fm.createDirectory(at: paths.aotCacheDirectory, withIntermediateDirectories: true)
        let sha = String(repeating: "b", count: 64)
        let cacheURL = paths.aotCacheDirectory.appendingPathComponent("\(String(sha.prefix(16))).licourcache.json")
        let fakeCacheJSON = """
        {
          "schema": 1,
          "pe_path": "/Users/secretuser/PrivateGames/Spider-Man.exe",
          "pe_sha256": "\(sha)",
          "module_name": "Spider-Man.exe",
          "compiled_rvas": ["0x1000", "0x2000", "0x3000"],
          "quarantined_rvas": {"0x3000": "crash_test"}
        }
        """
        try Data(fakeCacheJSON.utf8).write(to: cacheURL)

        let service = CommunityAOTProfileService(paths: paths)
        let exportedURL = tmp.appendingPathComponent("spider.licourprofile.json")
        let exported = try service.exportProfile(forModuleOrSHA: "Spider-Man.exe", to: exportedURL)
        let exportedText = try String(contentsOf: exportedURL, encoding: .utf8)

        #expect(!exportedText.contains("secretuser"))
        #expect(!exportedText.contains("pe_path"))
        #expect(exported.peSHA256 == sha)
        #expect(exported.hotRVAs == ["0x1000", "0x2000"])
        #expect(exported.quarantinedRVAs == ["0x3000"])

        // Import first profile, then merge a second profile quarantining 0x2000 and adding 0x4000
        _ = try service.importProfile(from: exportedURL)
        let secondURL = tmp.appendingPathComponent("spider2.licourprofile.json")
        let second = CommunityAOTProfile(
            peSHA256: sha,
            moduleName: "Spider-Man.exe",
            hotRVAs: ["0x2000", "0x4000"],
            quarantinedRVAs: ["0x2000"]
        )
        try JSONEncoder().encode(second).write(to: secondURL)
        let merged = try service.importProfile(from: secondURL)
        #expect(merged.hotRVAs == ["0x1000", "0x4000"])
        #expect(merged.quarantinedRVAs == ["0x2000", "0x3000"])

        let listed = service.listLocalProfiles()
        #expect(listed.count == 1)
        #expect(listed[0].hotRVAs == ["0x1000", "0x4000"])
    }

    @Test
    func validationRejectsMalformedInputs() {
        let service = CommunityAOTProfileService()
        let badSHA = CommunityAOTProfile(peSHA256: "short", moduleName: "game.exe", hotRVAs: ["0x1000"])
        #expect(throws: CommunityAOTProfileError.self) {
            _ = try service.validate(badSHA)
        }
        let badSchema = CommunityAOTProfile(schema: 99, peSHA256: String(repeating: "c", count: 64), moduleName: "game.exe", hotRVAs: ["0x1000"])
        #expect(throws: CommunityAOTProfileError.self) {
            _ = try service.validate(badSchema)
        }
        let badRVA = CommunityAOTProfile(peSHA256: String(repeating: "c", count: 64), moduleName: "game.exe", hotRVAs: ["not_hex"])
        #expect(throws: CommunityAOTProfileError.self) {
            _ = try service.validate(badRVA)
        }
    }
}
