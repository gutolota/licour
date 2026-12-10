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
        case .msync: return "MSync (Recomendado)"
        case .esync: return "ESync"
        case .none: return "Desativado"
        }
    }
}

/// Origin of an engine installed on disk.
public enum EngineSource: String, Codable, Sendable, Equatable {
    case catalogDownload
    case localImport
    case detectedLocal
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
        self.installedAt = installedAt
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
