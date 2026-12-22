import Foundation

public enum CommunityAOTProfileError: Error, LocalizedError, Sendable {
    case invalidSchema(Int)
    case invalidPESHA256(String)
    case missingModuleName
    case invalidRVA(String)
    case cacheEntryNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .invalidSchema(let v):
            return "Unsupported community AOT profile schema version: \(v)."
        case .invalidPESHA256(let s):
            return "Invalid PE SHA-256 in community AOT profile: '\(s)'."
        case .missingModuleName:
            return "Community AOT profile is missing module_name."
        case .invalidRVA(let r):
            return "Invalid or out-of-range RVA in community AOT profile: '\(r)'."
        case .cacheEntryNotFound(let q):
            return "No cached Live AOT module found matching '\(q)'."
        }
    }
}

/// Strictly anonymous, zero-code community AOT hot-function profile (`.licourprofile.json`).
///
/// Contains only integer RVA offsets and the PE SHA-256 — never game binary bytes, compiled
/// machine code, local file paths, SteamIDs, or machine identifiers.
public struct CommunityAOTProfile: Codable, Sendable, Equatable, Identifiable {
    public static let currentSchema = 1
    public static let currentLifterVersion = "0.4.0"

    public var id: String { peSHA256 }
    public let schema: Int
    public let peSHA256: String
    public let moduleName: String
    public let lifterVersion: String
    public let createdAt: String
    public let hotRVAs: [String]
    public let quarantinedRVAs: [String]

    enum CodingKeys: String, CodingKey {
        case schema
        case peSHA256 = "pe_sha256"
        case moduleName = "module_name"
        case lifterVersion = "lifter_version"
        case createdAt = "created_at"
        case hotRVAs = "hot_rvas"
        case quarantinedRVAs = "quarantined_rvas"
    }

    public init(
        schema: Int = CommunityAOTProfile.currentSchema,
        peSHA256: String,
        moduleName: String,
        lifterVersion: String = CommunityAOTProfile.currentLifterVersion,
        createdAt: String = ISO8601DateFormatter().string(from: Date()),
        hotRVAs: [String],
        quarantinedRVAs: [String] = []
    ) {
        self.schema = schema
        self.peSHA256 = peSHA256
        self.moduleName = moduleName
        self.lifterVersion = lifterVersion
        self.createdAt = createdAt
        self.hotRVAs = hotRVAs
        self.quarantinedRVAs = quarantinedRVAs
    }

    public var peSHA16: String { String(peSHA256.prefix(16)) }
}

/// Privacy-first configuration for optional community AOT profiles.
///
/// Read-only downloads from the public GitHub repository (`gutolota/licour-aot-profiles`) are enabled
/// by default so new players get instant warm-start profiles. Automatic background uploads remain
/// strictly disabled by default (`uploadEnabled == false`, `endpointURL == nil`); users can share
/// anonymized profiles manually via GitHub Issues/PRs.
public struct CommunityTelemetryConfiguration: Codable, Sendable, Equatable {
    public static let defaultProfilesBaseURL = URL(string: "https://raw.githubusercontent.com/gutolota/licour-aot-profiles/main")!
    public static let defaultContributeURL = URL(string: "https://github.com/gutolota/licour-aot-profiles/issues/new?template=submit-profile.yml")!

    public var downloadEnabled: Bool
    public var profilesBaseURL: URL
    public var uploadEnabled: Bool
    public var endpointURL: URL?

    public init(
        downloadEnabled: Bool = true,
        profilesBaseURL: URL = CommunityTelemetryConfiguration.defaultProfilesBaseURL,
        uploadEnabled: Bool = false,
        endpointURL: URL? = nil
    ) {
        self.downloadEnabled = downloadEnabled
        self.profilesBaseURL = profilesBaseURL
        self.uploadEnabled = uploadEnabled
        self.endpointURL = endpointURL
    }

    public var isRemoteActive: Bool {
        uploadEnabled && endpointURL != nil
    }
}

public enum CommunityTelemetrySubmissionResult: Sendable, Equatable {
    case skippedDisabled
    case uploaded(endpoint: URL)
}

public protocol CommunityAOTProfileTransport: Sendable {
    func upload(_ profile: CommunityAOTProfile, to endpoint: URL) async throws
}

/// Default no-op transport guaranteeing zero network activity while community uploads are disabled.
public struct DisabledCommunityAOTProfileTransport: CommunityAOTProfileTransport {
    public init() {}
    public func upload(_ profile: CommunityAOTProfile, to endpoint: URL) async throws {}
}

/// Manages local export, validation, merging, and optional future submission of `.licourprofile.json` files.
public struct CommunityAOTProfileService: Sendable {
    public let paths: LicourPaths
    public let configuration: CommunityTelemetryConfiguration
    private let transport: any CommunityAOTProfileTransport

    public init(
        paths: LicourPaths = LicourPaths(),
        configuration: CommunityTelemetryConfiguration = CommunityTelemetryConfiguration(),
        transport: any CommunityAOTProfileTransport = DisabledCommunityAOTProfileTransport()
    ) {
        self.paths = paths
        self.configuration = configuration
        self.transport = transport
    }

    /// Validates and canonicalizes a community profile; quarantined RVAs always win over hot RVAs.
    public func validate(_ profile: CommunityAOTProfile) throws -> CommunityAOTProfile {
        guard profile.schema == CommunityAOTProfile.currentSchema else {
            throw CommunityAOTProfileError.invalidSchema(profile.schema)
        }
        let sha = profile.peSHA256.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard sha.count == 64, sha.allSatisfy({ $0.isHexDigit }) else {
            throw CommunityAOTProfileError.invalidPESHA256(profile.peSHA256)
        }
        let cleanModule = URL(fileURLWithPath: profile.moduleName.trimmingCharacters(in: .whitespacesAndNewlines))
            .lastPathComponent
        guard !cleanModule.isEmpty, cleanModule != "/" else {
            throw CommunityAOTProfileError.missingModuleName
        }

        func normalizeRVAs(_ raw: [String]) throws -> [String] {
            var seen: Set<String> = []
            var out: [String] = []
            for item in raw {
                let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let hexStr = trimmed.hasPrefix("0x") ? String(trimmed.dropFirst(2)) : trimmed
                guard !hexStr.isEmpty, let value = UInt64(hexStr, radix: 16), value > 0, value < 0x8000_0000 else {
                    throw CommunityAOTProfileError.invalidRVA(item)
                }
                let canonical = "0x" + String(value, radix: 16)
                if seen.insert(canonical).inserted {
                    out.append(canonical)
                }
            }
            return out
        }

        let quarantined = try normalizeRVAs(profile.quarantinedRVAs).sorted()
        let qSet = Set(quarantined)
        let hot = try normalizeRVAs(profile.hotRVAs).filter { !qSet.contains($0) }

        return CommunityAOTProfile(
            schema: CommunityAOTProfile.currentSchema,
            peSHA256: sha,
            moduleName: cleanModule,
            lifterVersion: profile.lifterVersion.isEmpty ? CommunityAOTProfile.currentLifterVersion : profile.lifterVersion,
            createdAt: profile.createdAt,
            hotRVAs: hot,
            quarantinedRVAs: quarantined
        )
    }

    private struct RawLocalCacheFile: Decodable {
        let peSHA256: String
        let moduleName: String
        let compiledRVAs: [String]?
        let quarantinedRVAs: [String: String]?

        enum CodingKeys: String, CodingKey {
            case peSHA256 = "pe_sha256"
            case moduleName = "module_name"
            case compiledRVAs = "compiled_rvas"
            case quarantinedRVAs = "quarantined_rvas"
        }
    }

    /// Exports a sanitized, anonymous `.licourprofile.json` from a local `.licourcache.json` file.
    @discardableResult
    public func exportProfile(
        fromCacheFile cacheURL: URL,
        to destinationURL: URL,
        lifterVersion: String = CommunityAOTProfile.currentLifterVersion
    ) throws -> CommunityAOTProfile {
        let data = try Data(contentsOf: cacheURL)
        let raw = try JSONDecoder().decode(RawLocalCacheFile.self, from: data)
        let quarantined = Array((raw.quarantinedRVAs ?? [:]).keys)
        let profile = try validate(CommunityAOTProfile(
            peSHA256: raw.peSHA256,
            moduleName: raw.moduleName,
            lifterVersion: lifterVersion,
            hotRVAs: raw.compiledRVAs ?? [],
            quarantinedRVAs: quarantined
        ))
        try writeProfile(profile, to: destinationURL)
        return profile
    }

    /// Finds a `.licourcache.json` by module name or PE SHA prefix and exports its anonymous profile.
    @discardableResult
    public func exportProfile(
        forModuleOrSHA query: String,
        to destinationURL: URL
    ) throws -> CommunityAOTProfile {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(
            at: paths.aotCacheDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for url in files where url.lastPathComponent.hasSuffix(".licourcache.json") {
            guard let data = try? Data(contentsOf: url),
                  let raw = try? JSONDecoder().decode(RawLocalCacheFile.self, from: data) else {
                continue
            }
            if raw.moduleName.lowercased() == q || raw.peSHA256.lowercased().hasPrefix(q) {
                return try exportProfile(fromCacheFile: url, to: destinationURL)
            }
        }
        throw CommunityAOTProfileError.cacheEntryNotFound(query)
    }

    /// Imports and merges a `.licourprofile.json` into `paths.aotProfilesDirectory` (local only).
    @discardableResult
    public func importProfile(from sourceURL: URL) throws -> CommunityAOTProfile {
        let incomingData = try Data(contentsOf: sourceURL)
        let incomingRaw = try JSONDecoder().decode(CommunityAOTProfile.self, from: incomingData)
        var merged = try validate(incomingRaw)

        let fm = FileManager.default
        try fm.createDirectory(at: paths.aotProfilesDirectory, withIntermediateDirectories: true)
        let dest = paths.aotProfilesDirectory.appendingPathComponent("\(merged.peSHA16).licourprofile.json", isDirectory: false)

        if fm.fileExists(atPath: dest.path),
           let existingData = try? Data(contentsOf: dest),
           let existingRaw = try? JSONDecoder().decode(CommunityAOTProfile.self, from: existingData),
           let existing = try? validate(existingRaw),
           existing.peSHA256 == merged.peSHA256 {
            let allQuarantined = Array(Set(existing.quarantinedRVAs).union(merged.quarantinedRVAs)).sorted()
            let qSet = Set(allQuarantined)
            var seen: Set<String> = []
            var allHot: [String] = []
            for r in existing.hotRVAs + merged.hotRVAs where !qSet.contains(r) {
                if seen.insert(r).inserted {
                    allHot.append(r)
                }
            }
            merged = CommunityAOTProfile(
                schema: CommunityAOTProfile.currentSchema,
                peSHA256: merged.peSHA256,
                moduleName: merged.moduleName,
                lifterVersion: merged.lifterVersion,
                createdAt: merged.createdAt,
                hotRVAs: allHot,
                quarantinedRVAs: allQuarantined
            )
        }

        try writeProfile(merged, to: dest)
        return merged
    }

    /// Lists all validated local/imported `.licourprofile.json` profiles stored in `paths.aotProfilesDirectory`.
    public func listLocalProfiles() -> [CommunityAOTProfile] {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(
            at: paths.aotProfilesDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        )) ?? []
        return files
            .filter { $0.lastPathComponent.hasSuffix(".licourprofile.json") }
            .compactMap { url -> CommunityAOTProfile? in
                guard let data = try? Data(contentsOf: url),
                      let decoded = try? JSONDecoder().decode(CommunityAOTProfile.self, from: data) else {
                    return nil
                }
                return try? validate(decoded)
            }
            .sorted { $0.moduleName.localizedCaseInsensitiveCompare($1.moduleName) == .orderedAscending }
    }

    private struct RemoteProfileIndex: Decodable {
        struct Entry: Decodable {
            let peSHA256: String
            let path: String
            enum CodingKeys: String, CodingKey {
                case peSHA256 = "pe_sha256"
                case path
            }
        }
        let schema: Int
        let profiles: [Entry]
    }

    /// Downloads validated `.licourprofile.json` files from the public GitHub repository (read-only).
    @discardableResult
    public func syncCommunityProfiles(session: URLSession = .shared) async throws -> [CommunityAOTProfile] {
        guard configuration.downloadEnabled else { return [] }
        let indexURL = configuration.profilesBaseURL.appendingPathComponent("index.json")
        let (idxData, idxResp) = try await session.data(from: indexURL)
        if let http = idxResp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        let index = try JSONDecoder().decode(RemoteProfileIndex.self, from: idxData)
        var synced: [CommunityAOTProfile] = []
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("licour-sync-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        for entry in index.profiles {
            let fileURL = configuration.profilesBaseURL.appendingPathComponent(entry.path)
            let (profData, profResp) = try await session.data(from: fileURL)
            if let http = profResp as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                continue
            }
            let tmpFile = tmpDir.appendingPathComponent("\(entry.peSHA256.prefix(16)).licourprofile.json")
            try profData.write(to: tmpFile)
            if let imported = try? importProfile(from: tmpFile) {
                synced.append(imported)
            }
        }
        return synced
    }

    /// Builds a GitHub Issue submission URL for manual, user-reviewed sharing (zero tokens, zero VPS).
    public func githubShareURL(for profile: CommunityAOTProfile) -> URL {
        var comps = URLComponents(url: CommunityTelemetryConfiguration.defaultContributeURL, resolvingAgainstBaseURL: false)!
        var items = comps.queryItems ?? []
        items.append(URLQueryItem(name: "title", value: "[Profile] \(profile.moduleName) (\(profile.peSHA16))"))
        items.append(URLQueryItem(name: "game", value: profile.moduleName))
        comps.queryItems = items
        return comps.url ?? CommunityTelemetryConfiguration.defaultContributeURL
    }

    /// Submits an anonymous profile only when remote telemetry is explicitly enabled and configured.
    /// Returns `.skippedDisabled` by default without performing any network activity.
    public func submitIfEnabled(_ profile: CommunityAOTProfile) async throws -> CommunityTelemetrySubmissionResult {
        guard configuration.uploadEnabled, let endpoint = configuration.endpointURL else {
            return .skippedDisabled
        }
        let clean = try validate(profile)
        try await transport.upload(clean, to: endpoint)
        return .uploaded(endpoint: endpoint)
    }

    private func writeProfile(_ profile: CommunityAOTProfile, to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let encoded = try encoder.encode(profile) + Data([0x0A])
        try encoded.write(to: url, options: .atomic)
    }
}
