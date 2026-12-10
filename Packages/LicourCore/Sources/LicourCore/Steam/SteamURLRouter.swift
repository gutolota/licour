import Foundation

/// Parsed action from an incoming `steam://` URL on macOS.
public enum SteamURLAction: Sendable, Equatable {
    case joinLobby(appID: Int, lobbyID: String, steamID: String?)
    case runGame(appID: Int)
    case connect(address: String)
    case openFriends
    case raw(url: URL)
}

/// Errors emitted while parsing incoming URLs for Steam routing.
public enum SteamURLRouterError: Error, LocalizedError, Sendable, Equatable {
    case unsupportedScheme(String?)
    case invalidSteamURL(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedScheme(let scheme):
            return "Esquema de URL não suportado: \(scheme ?? "<nulo>"). Esperado 'steam://'."
        case .invalidSteamURL(let raw):
            return "URL Steam inválida ou incompleta: \(raw)"
        }
    }
}

/// Parses `steam://` URLs and prepares arguments to forward into a Wine Steam bottle.
public struct SteamURLRouter: Sendable {
    public init() {}

    public static func parse(_ url: URL) throws -> SteamURLAction {
        guard url.scheme?.lowercased() == "steam" else {
            throw SteamURLRouterError.unsupportedScheme(url.scheme)
        }
        guard let host = url.host?.lowercased(), !host.isEmpty else {
            throw SteamURLRouterError.invalidSteamURL(url.absoluteString)
        }

        let pathParts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }

        switch host {
        case "joinlobby":
            guard pathParts.count >= 2, let appID = Int(pathParts[0]) else {
                throw SteamURLRouterError.invalidSteamURL(url.absoluteString)
            }
            let lobbyID = pathParts[1]
            let steamID = pathParts.count >= 3 ? pathParts[2] : nil
            return .joinLobby(appID: appID, lobbyID: lobbyID, steamID: steamID)

        case "rungameid", "run":
            guard let first = pathParts.first, let appID = Int(first) else {
                throw SteamURLRouterError.invalidSteamURL(url.absoluteString)
            }
            return .runGame(appID: appID)

        case "connect":
            guard let address = pathParts.first, !address.isEmpty else {
                throw SteamURLRouterError.invalidSteamURL(url.absoluteString)
            }
            return .connect(address: address)

        case "friends":
            return .openFriends

        default:
            return .raw(url: url)
        }
    }

    /// Builds arguments to pass to `steam.exe` inside Wine.
    public static func steamLaunchArguments(for action: SteamURLAction, originalURL: URL) -> [String] {
        switch action {
        case .joinLobby:
            // Forwarding the full steam://joinlobby/... URI directly lets Steam handle lobby handoff
            // without relying on the in-game Steam Overlay.
            return [originalURL.absoluteString]
        case .runGame(let appID):
            return ["-applaunch", String(appID)]
        case .connect(let address):
            return ["+connect", address]
        case .openFriends, .raw:
            return [originalURL.absoluteString]
        }
    }
}
