import Foundation

/// Target Windows version reported by the Wine prefix.
public enum WindowsVersion: String, Codable, Sendable, CaseIterable, Identifiable {
    case win11
    case win10
    case win81
    case win7

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .win11: return "Windows 11"
        case .win10: return "Windows 10"
        case .win81: return "Windows 8.1"
        case .win7: return "Windows 7"
        }
    }
}

/// Wine DLL override loading mode (`WINEDLLOVERRIDES`).
public enum DLLOverrideMode: String, Codable, Sendable, CaseIterable {
    case native
    case builtin
    case nativeThenBuiltin
    case builtinThenNative
    case disabled

    /// Token expected by Wine's `WINEDLLOVERRIDES` variable.
    public var wineToken: String {
        switch self {
        case .native: return "n"
        case .builtin: return "b"
        case .nativeThenBuiltin: return "n,b"
        case .builtinThenNative: return "b,n"
        case .disabled: return "d"
        }
    }
}

/// Steam-specific tuning options stored in a bottle or recipe.
public struct SteamBottleOptions: Codable, Sendable, Equatable {
    public var registerURLScheme: Bool
    public var disableOverlayByDefault: Bool
    public var disableCEFGPUAcceleration: Bool
    public var extraLaunchArguments: [String]

    public init(
        registerURLScheme: Bool = true,
        disableOverlayByDefault: Bool = false,
        disableCEFGPUAcceleration: Bool = false,
        extraLaunchArguments: [String] = []
    ) {
        self.registerURLScheme = registerURLScheme
        self.disableOverlayByDefault = disableOverlayByDefault
        self.disableCEFGPUAcceleration = disableCEFGPUAcceleration
        self.extraLaunchArguments = extraLaunchArguments
    }

    /// Full argument list passed when launching `steam.exe`.
    public var effectiveLaunchArguments: [String] {
        var args = extraLaunchArguments
        if disableCEFGPUAcceleration && !args.contains("-cef-disable-gpu") {
            args.append("-cef-disable-gpu")
        }
        return args
    }
}

/// Runtime configuration for a Wine bottle.
public struct BottleConfiguration: Codable, Sendable, Equatable {
    public var windowsVersion: WindowsVersion
    public var engineID: String?
    public var graphicsBackend: GraphicsBackend
    public var syncMode: SyncMode
    public var metalHUDEnabled: Bool
    public var environmentVariables: [String: String]
    public var dllOverrides: [String: DLLOverrideMode]
    public var steamOptions: SteamBottleOptions?
    /// Wine Mac driver Retina mode (full native resolution).
    public var retinaMode: Bool
    public var retinaDPICompensation: Bool
    /// Architecture of the engine the prefix was created with (its system32). `nil` for bottles
    /// saved before 0.3.0 or created without an engine.
    public var engineArchitecture: EngineArchitecture?
    /// Enables the Live Tiered AOT recompiler daemon (`licour-aotd`) on ARM64 bottles.
    public var liveAOTEnabled: Bool

    /// Bottles saved before 0.3.0 have no architecture and are x86_64.
    public var effectiveEngineArchitecture: EngineArchitecture { engineArchitecture ?? .x86_64 }

    public init(
        windowsVersion: WindowsVersion = .win10,
        engineID: String? = nil,
        graphicsBackend: GraphicsBackend = .dxmt,
        syncMode: SyncMode = .msync,
        metalHUDEnabled: Bool = false,
        environmentVariables: [String: String] = [:],
        dllOverrides: [String: DLLOverrideMode] = [:],
        steamOptions: SteamBottleOptions? = nil,
        retinaMode: Bool = false,
        retinaDPICompensation: Bool = true,
        engineArchitecture: EngineArchitecture? = nil,
        liveAOTEnabled: Bool = false
    ) {
        self.engineArchitecture = engineArchitecture
        self.liveAOTEnabled = liveAOTEnabled
        self.retinaMode = retinaMode
        self.retinaDPICompensation = retinaDPICompensation
        self.windowsVersion = windowsVersion
        self.engineID = engineID
        self.graphicsBackend = graphicsBackend
        self.syncMode = syncMode
        self.metalHUDEnabled = metalHUDEnabled
        self.environmentVariables = environmentVariables
        self.dllOverrides = dllOverrides
        self.steamOptions = steamOptions
    }

    private enum CodingKeys: String, CodingKey {
        case windowsVersion, engineID, graphicsBackend, syncMode, metalHUDEnabled,
             environmentVariables, dllOverrides, steamOptions, retinaMode, retinaDPICompensation,
             engineArchitecture, liveAOTEnabled
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        windowsVersion = try c.decode(WindowsVersion.self, forKey: .windowsVersion)
        engineID = try c.decodeIfPresent(String.self, forKey: .engineID)
        graphicsBackend = try c.decode(GraphicsBackend.self, forKey: .graphicsBackend)
        syncMode = try c.decode(SyncMode.self, forKey: .syncMode)
        metalHUDEnabled = try c.decodeIfPresent(Bool.self, forKey: .metalHUDEnabled) ?? false
        environmentVariables = try c.decodeIfPresent([String: String].self, forKey: .environmentVariables) ?? [:]
        dllOverrides = try c.decodeIfPresent([String: DLLOverrideMode].self, forKey: .dllOverrides) ?? [:]
        steamOptions = try c.decodeIfPresent(SteamBottleOptions.self, forKey: .steamOptions)
        retinaMode = try c.decodeIfPresent(Bool.self, forKey: .retinaMode) ?? false
        retinaDPICompensation = try c.decodeIfPresent(Bool.self, forKey: .retinaDPICompensation) ?? retinaMode
        engineArchitecture = try c.decodeIfPresent(EngineArchitecture.self, forKey: .engineArchitecture)
        liveAOTEnabled = try c.decodeIfPresent(Bool.self, forKey: .liveAOTEnabled) ?? false
    }

    /// Computes final Wine launch environment variables, optionally applying a game recipe on top.
    public func resolvedEnvironment(gameRecipe: GameRecipe? = nil) -> [String: String] {
        var env = environmentVariables
        if let gameEnv = gameRecipe?.environmentVariables {
            for (key, value) in gameEnv {
                env[key] = value
            }
        }

        let effectiveSync = gameRecipe?.syncMode ?? syncMode
        switch effectiveSync {
        case .msync:
            env["WINEMSYNC"] = "1"
            env.removeValue(forKey: "WINEESYNC")
        case .esync:
            env["WINEESYNC"] = "1"
            env.removeValue(forKey: "WINEMSYNC")
        case .none:
            env.removeValue(forKey: "WINEMSYNC")
            env.removeValue(forKey: "WINEESYNC")
        }

        if metalHUDEnabled {
            env["MTL_HUD_ENABLED"] = "1"
        }

        var mergedOverrides = dllOverrides
        let shouldDisableOverlay = (steamOptions?.disableOverlayByDefault == true) || (gameRecipe?.disableSteamOverlay == true)
        if shouldDisableOverlay {
            mergedOverrides["gameoverlayrenderer"] = .disabled
            mergedOverrides["gameoverlayrenderer64"] = .disabled
        }
        if let gameOverrides = gameRecipe?.dllOverrides {
            for (dll, mode) in gameOverrides {
                mergedOverrides[dll] = mode
            }
        }

        if !mergedOverrides.isEmpty {
            let formatted = mergedOverrides
                .keys
                .sorted()
                .compactMap { key -> String? in
                    guard let mode = mergedOverrides[key] else { return nil }
                    return "\(key)=\(mode.wineToken)"
                }
                .joined(separator: ";")
            env["WINEDLLOVERRIDES"] = formatted
        }

        return env
    }
}

/// Represents a Wine bottle (`WINEPREFIX`) managed by Licour.
public struct Bottle: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public var name: String
    public var path: URL
    public var isExternalLocation: Bool
    public var recipeID: String?
    public var configuration: BottleConfiguration
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        path: URL,
        isExternalLocation: Bool = false,
        recipeID: String? = nil,
        configuration: BottleConfiguration = BottleConfiguration(),
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.isExternalLocation = isExternalLocation
        self.recipeID = recipeID
        self.configuration = configuration
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// Path to `drive_c` inside this bottle.
    public var driveCURL: URL {
        path.appendingPathComponent("drive_c", isDirectory: true)
    }

    /// Standard Steam installation folder inside `drive_c`.
    public var defaultSteamDirectoryURL: URL {
        driveCURL
            .appendingPathComponent("Program Files (x86)", isDirectory: true)
            .appendingPathComponent("Steam", isDirectory: true)
    }
}
