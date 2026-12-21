import Foundation

/// Source stream of a captured Wine/game log line.
public enum LogStreamKind: String, Codable, Sendable, Equatable {
    case stdout
    case stderr
    case system
}

/// Single log line emitted by a managed process.
public struct ProcessLogEntry: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let timestamp: Date
    public let bottleID: UUID
    public let pid: Int32
    public let executableName: String
    public let stream: LogStreamKind
    public let message: String

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        bottleID: UUID,
        pid: Int32,
        executableName: String,
        stream: LogStreamKind,
        message: String
    ) {
        self.id = id
        self.timestamp = timestamp
        self.bottleID = bottleID
        self.pid = pid
        self.executableName = executableName
        self.stream = stream
        self.message = message
    }
}

/// Metadata for an active process managed by `WineProcessSupervisor`.
public struct ManagedProcessInfo: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let bottleID: UUID
    public let executableName: String
    public let pid: Int32
    public let startedAt: Date
    public let isSteamClient: Bool

    public init(
        id: UUID = UUID(),
        bottleID: UUID,
        executableName: String,
        pid: Int32,
        startedAt: Date = Date(),
        isSteamClient: Bool = false
    ) {
        self.id = id
        self.bottleID = bottleID
        self.executableName = executableName
        self.pid = pid
        self.startedAt = startedAt
        self.isSteamClient = isSteamClient
    }
}

/// Launch specification passed to `WineProcessSupervisor.launch(_:)`.
public struct LaunchRequest: Sendable {
    public let bottle: Bottle
    public let engine: InstalledEngine
    public let executable: String
    public let arguments: [String]
    public let gameRecipe: GameRecipe?
    public let workingDirectory: URL?
    public let useRosetta: Bool
    public let isSteamClient: Bool
    public let extraEnvironment: [String: String]
    public let d3dmetalLayerURL: URL?
    public private(set) var adjustment: Compatibility.Action? = nil

    /// Returns a single-attempt copy. UI actions never become runtime settings.
    public func applying(_ action: Compatibility.Action) -> LaunchRequest? {
        guard action.isOverride else { return nil }
        var copy = self
        copy.adjustment = action
        return copy
    }

    var configuredBackend: GraphicsBackend {
        gameRecipe?.graphicsBackend ?? bottle.configuration.graphicsBackend
    }

    public init(
        bottle: Bottle,
        engine: InstalledEngine,
        executable: String,
        arguments: [String] = [],
        gameRecipe: GameRecipe? = nil,
        workingDirectory: URL? = nil,
        useRosetta: Bool = true,
        isSteamClient: Bool = false,
        extraEnvironment: [String: String] = [:],
        d3dmetalLayerURL: URL? = nil
    ) {
        self.bottle = bottle
        self.engine = engine
        self.executable = executable
        self.arguments = arguments
        self.gameRecipe = gameRecipe
        self.workingDirectory = workingDirectory
        self.useRosetta = useRosetta
        self.isSteamClient = isSteamClient
        self.extraEnvironment = extraEnvironment
        self.d3dmetalLayerURL = d3dmetalLayerURL
    }
}

/// Result returned when awaiting a launched process synchronously.
public struct LaunchResult: Sendable, Equatable {
    public let processInfo: ManagedProcessInfo
    public let exitCode: Int32?

    public init(processInfo: ManagedProcessInfo, exitCode: Int32?) {
        self.processInfo = processInfo
        self.exitCode = exitCode
    }
}
