import Foundation

/// Installer definition for Level 1 bottle recipes (e.g., SteamSetup.exe).
public struct BottleInstallerSpec: Codable, Sendable, Equatable {
    public let downloadURL: URL
    public let filename: String
    public let arguments: [String]
    public let executableAfterInstall: String?

    public init(
        downloadURL: URL,
        filename: String,
        arguments: [String] = [],
        executableAfterInstall: String? = nil
    ) {
        self.downloadURL = downloadURL
        self.filename = filename
        self.arguments = arguments
        self.executableAfterInstall = executableAfterInstall
    }
}

/// Level 1 declarative recipe used to provision and tune a bottle/launcher.
public struct BottleRecipe: Codable, Sendable, Equatable, Identifiable {
    public let schemaVersion: Int
    public let id: String
    public let name: String
    public let windowsVersion: WindowsVersion
    public var graphicsBackend: GraphicsBackend
    public let syncMode: SyncMode
    public let installer: BottleInstallerSpec?
    public let steamOptions: SteamBottleOptions?
    public let environmentVariables: [String: String]
    public let dllOverrides: [String: DLLOverrideMode]
    public let notes: String?
    public let retinaMode: Bool?

    public init(
        schemaVersion: Int = 1,
        id: String,
        name: String,
        windowsVersion: WindowsVersion = .win10,
        graphicsBackend: GraphicsBackend = .dxmt,
        syncMode: SyncMode = .msync,
        installer: BottleInstallerSpec? = nil,
        steamOptions: SteamBottleOptions? = nil,
        environmentVariables: [String: String] = [:],
        dllOverrides: [String: DLLOverrideMode] = [:],
        notes: String? = nil,
        retinaMode: Bool? = nil
    ) {
        self.retinaMode = retinaMode
        self.schemaVersion = schemaVersion
        self.id = id
        self.name = name
        self.windowsVersion = windowsVersion
        self.graphicsBackend = graphicsBackend
        self.syncMode = syncMode
        self.installer = installer
        self.steamOptions = steamOptions
        self.environmentVariables = environmentVariables
        self.dllOverrides = dllOverrides
        self.notes = notes
    }

    /// Converts this recipe into an initial `BottleConfiguration`.
    public func makeConfiguration(engineID: String? = nil) -> BottleConfiguration {
        BottleConfiguration(
            windowsVersion: windowsVersion,
            engineID: engineID,
            graphicsBackend: graphicsBackend,
            syncMode: syncMode,
            metalHUDEnabled: false,
            environmentVariables: environmentVariables,
            dllOverrides: dllOverrides,
            steamOptions: steamOptions,
            retinaMode: retinaMode ?? false
        )
    }
}

/// Level 2 declarative recipe applied automatically to a detected game (e.g., by Steam AppID).
public struct GameRecipe: Codable, Sendable, Equatable, Identifiable {
    public let schemaVersion: Int
    public let id: String
    public let steamAppID: Int?
    public let name: String
    public let graphicsBackend: GraphicsBackend?
    public let syncMode: SyncMode?
    public let disableSteamOverlay: Bool
    public let dllOverrides: [String: DLLOverrideMode]
    public let environmentVariables: [String: String]
    public let launchArguments: [String]
    public let executableRelativePath: String?
    public let notes: String?

    public init(
        schemaVersion: Int = 1,
        id: String,
        steamAppID: Int? = nil,
        name: String,
        graphicsBackend: GraphicsBackend? = nil,
        syncMode: SyncMode? = nil,
        disableSteamOverlay: Bool = false,
        dllOverrides: [String: DLLOverrideMode] = [:],
        environmentVariables: [String: String] = [:],
        launchArguments: [String] = [],
        executableRelativePath: String? = nil,
        notes: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.id = id
        self.steamAppID = steamAppID
        self.name = name
        self.graphicsBackend = graphicsBackend
        self.syncMode = syncMode
        self.disableSteamOverlay = disableSteamOverlay
        self.dllOverrides = dllOverrides
        self.environmentVariables = environmentVariables
        self.launchArguments = launchArguments
        self.executableRelativePath = executableRelativePath
        self.notes = notes
    }
}
