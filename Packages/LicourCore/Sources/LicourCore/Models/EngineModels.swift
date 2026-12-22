import Foundation

/// Kind of Wine compatibility engine.
public enum EngineKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case wineCX
    case wineUpstream
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .wineCX: return "WineCX (CrossOver Base)"
        case .wineUpstream: return "Wine (Upstream)"
        case .custom: return "Custom Engine"
        }
    }
}

/// Direct3D translation backend for macOS Metal/Vulkan.
public enum GraphicsBackend: String, Codable, Sendable, CaseIterable, Identifiable {
    case dxmt
    case d3dmetal
    case dxvk
    case wined3d

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .dxmt: return "DXMT (D3D10/11 → Metal)"
        case .d3dmetal: return "D3DMetal (Apple GPTK)"
        case .dxvk: return "DXVK (Vulkan/MoltenVK)"
        case .wined3d: return "WineD3D (Legacy)"
        }
    }

    public var isOpenSource: Bool {
        switch self {
        case .dxmt, .dxvk, .wined3d: return true
        case .d3dmetal: return false
        }
    }
}

/// Wine synchronization primitive mode.
public enum SyncMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case msync
    case esync
    case none

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .msync: return "MSync (Recommended)"
        case .esync: return "ESync"
        case .none: return "Disabled"
        }
    }
}

/// Origin of an engine installed on disk.
public enum EngineSource: String, Codable, Sendable, Equatable {
    case catalogDownload
    case localImport
    case detectedLocal
}

/// CPU architecture of the engine's `wine` binary.
public enum EngineArchitecture: String, Codable, Sendable, CaseIterable {
    case x86_64
    case arm64

    public var displayName: String {
        switch self {
        case .x86_64: return "x86_64 (Rosetta 2)"
        case .arm64: return "arm64 + FEX (experimental)"
        }
    }
}

/// Metadata describing an installed Wine engine on the user's Mac.
public struct InstalledEngine: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let version: String
    public let kind: EngineKind
    public let source: EngineSource
    public let rootURL: URL
    public let wineBinaryURL: URL
    public var supportsDXMT: Bool
    public var supportsD3DMetal: Bool
    public var dxmtVersion: String?
    public var d3dmetalPath: URL?
    /// Detected from the Mach-O header at import time; `nil` for engines saved before 0.3.0.
    public var architecture: EngineArchitecture?
    public let catalogID: String?
    public let installedAt: Date

    public init(
        id: String,
        name: String,
        version: String,
        kind: EngineKind,
        source: EngineSource,
        rootURL: URL,
        wineBinaryURL: URL,
        supportsDXMT: Bool = true,
        supportsD3DMetal: Bool = false,
        dxmtVersion: String? = nil,
        d3dmetalPath: URL? = nil,
        architecture: EngineArchitecture? = nil,
        catalogID: String? = nil,
        installedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.kind = kind
        self.source = source
        self.rootURL = rootURL
        self.wineBinaryURL = wineBinaryURL
        self.supportsDXMT = supportsDXMT
        self.supportsD3DMetal = supportsD3DMetal
        self.dxmtVersion = dxmtVersion
        self.d3dmetalPath = d3dmetalPath
        self.architecture = architecture
        self.catalogID = catalogID
        self.installedAt = installedAt
    }

    /// Engines saved before 0.3.0 have no architecture and are x86_64.
    public var effectiveArchitecture: EngineArchitecture { architecture ?? .x86_64 }

    public static let licourWineID = "licour-wine-x86_64-cx26"
    var isLicourWine: Bool { catalogID == Self.licourWineID && effectiveArchitecture == .x86_64 }

    /// Licour Wine 26.3.0-1 passes garbage upper bits in BOOLEAN syscall arguments, so
    /// GetLogicalDrives never returns and Steam sign-in loads forever. Fixed in 26.3.0-2.
    public var isKnownBrokenLicourWine: Bool { isLicourWine && version == "26.3.0-1" }

    /// New bottles prefer the catalog build. Existing bottles retain their original lookup order.
    public static func preferredForNewBottle(in engines: [InstalledEngine]) -> InstalledEngine? {
        let usable = engines.filter { !$0.isKnownBrokenLicourWine }
        return usable.first { $0.isLicourWine } ?? implicitDefault(in: usable)
    }

    /// Steam one-click downloads the catalog build when nothing usable is installed, or when the
    /// user's only Licour Wine is the build that cannot sign in to Steam.
    public static func shouldDownloadLicourWineForSteam(in engines: [InstalledEngine]) -> Bool {
        guard preferredForNewBottle(in: engines) != nil else { return true }
        return engines.contains { $0.isKnownBrokenLicourWine }
            && !engines.contains { $0.isLicourWine && !$0.isKnownBrokenLicourWine }
    }

    /// Fallback for existing bottles with no binding. Don't let a new install displace a legacy engine.
    public static func implicitDefault(
        in engines: [InstalledEngine],
        architecture: EngineArchitecture = .x86_64
    ) -> InstalledEngine? {
        let candidates = engines.filter { $0.effectiveArchitecture == architecture }
        return candidates.first { $0.version.contains("11") }
            ?? candidates.first { !$0.isLicourWine } ?? candidates.first
    }

    /// Directory containing `wine` / `wineserver` binaries.
    public var binDirectoryURL: URL {
        wineBinaryURL.deletingLastPathComponent()
    }

    /// Engine `lib/` directory.
    public var libDirectoryURL: URL {
        rootURL.appendingPathComponent("lib", isDirectory: true)
    }

    /// Path to `wineserver` if present in the same `bin` directory as `wine`.
    public var wineserverBinaryURL: URL? {
        let candidate = binDirectoryURL.appendingPathComponent("wineserver", isDirectory: false)
        return FileManager.default.isExecutableFile(atPath: candidate.path) ? candidate : nil
    }
}
