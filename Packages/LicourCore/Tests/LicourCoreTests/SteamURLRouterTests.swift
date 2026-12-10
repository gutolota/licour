import Foundation
import Testing
@testable import LicourCore

@Suite
struct SteamURLRouterTests {
    @Test
    func parsesJoinLobbyURL() throws {
        let url = try #require(URL(string: "steam://joinlobby/3241660/109775241000000000/76561198000000000"))
        let action = try SteamURLRouter.parse(url)
        #expect(
            action == .joinLobby(appID: 3241660, lobbyID: "109775241000000000", steamID: "76561198000000000")
        )
        #expect(SteamURLRouter.steamLaunchArguments(for: action, originalURL: url) == [url.absoluteString])
    }

    @Test
    func parsesRunGameConnectAndFriends() throws {
        let runURL = try #require(URL(string: "steam://rungameid/3241660"))
        let runAction = try SteamURLRouter.parse(runURL)
        #expect(runAction == .runGame(appID: 3241660))
        #expect(SteamURLRouter.steamLaunchArguments(for: runAction, originalURL: runURL) == ["-applaunch", "3241660"])

        let connectURL = try #require(URL(string: "steam://connect/127.0.0.1:27015"))
        let connectAction = try SteamURLRouter.parse(connectURL)
        #expect(connectAction == .connect(address: "127.0.0.1:27015"))
        #expect(
            SteamURLRouter.steamLaunchArguments(for: connectAction, originalURL: connectURL)
                == ["+connect", "127.0.0.1:27015"]
        )

        let friendsURL = try #require(URL(string: "steam://friends"))
        #expect(try SteamURLRouter.parse(friendsURL) == .openFriends)
    }

    @Test
    func rejectsNonSteamScheme() throws {
        let httpsURL = try #require(URL(string: "https://store.steampowered.com/app/3241660"))
        #expect(throws: SteamURLRouterError.unsupportedScheme("https")) {
            _ = try SteamURLRouter.parse(httpsURL)
        }
    }
}
