import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import LicourCore

struct GameLauncherTests {
    let bottle = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!

    @Test(arguments: ["icon.jpg", "library_600x900.jpg", "library_header.jpg"])
    func embedsLocalSteamArtworkWithEmptyLicourCache(filename: String) async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let steam = root.appendingPathComponent("Steam")
        let directory = steam.appendingPathComponent("appcache/librarycache/1/0792bd657a88c95b72c337de40de3f80151557a1")
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let jpg = directory.appendingPathComponent(filename)
        let context = try #require(CGContext(data: nil, width: 100, height: 150, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 150))
        let encoder = try #require(CGImageDestinationCreateWithURL(jpg as CFURL, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(encoder, try #require(context.makeImage()), nil)
        try #require(CGImageDestinationFinalize(encoder))
        let builder = GameLauncherBuilder(destination: root)
        let paths = LicourPaths(baseDirectory: root.appendingPathComponent("Licour"))
        let service = GameArtworkService(paths: paths) { _ in
            Issue.record("Shortcut artwork should not use the network")
            throw URLError(.notConnectedToInternet)
        }
        let artwork = await service.shortcutArtwork(appID: 1, steamDirectory: steam)
        #expect(artwork.map { $0.resolvingSymlinksInPath() } == [jpg.resolvingSymlinksInPath()])
        let custom = try builder.build(name: "Custom", bottleID: bottle, appID: 1, artwork: artwork)
        let fallback = try builder.build(name: "Fallback", bottleID: bottle, appID: 2, artwork: [root.appendingPathComponent("missing.jpg")])
        let icon = "Contents/Resources/AppIcon.icns"
        let customData = try Data(contentsOf: custom.appendingPathComponent(icon))
        let fallbackData = try Data(contentsOf: fallback.appendingPathComponent(icon))
        #expect(customData.starts(with: "icns".utf8))
        #expect(fallbackData.starts(with: "icns".utf8))
        #expect(customData != fallbackData)
        #expect(!fm.fileExists(atPath: paths.cacheDirectory.path))
    }

    @Test func publishesSignedBundleForExactIdentityWithoutClobbering() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        let foreign = root.appendingPathComponent("Example.app")
        try Data("unrelated".utf8).write(to: foreign)
        let builder = GameLauncherBuilder(destination: root)
        let app = try builder.build(name: "Example", bottleID: bottle, appID: 42)
        let other = try builder.build(name: "Example", bottleID: UUID(), appID: 42)
        #expect(app != other)
        #expect(try builder.build(name: "Renamed", bottleID: bottle, appID: 42) == app)
        let exe = app.appendingPathComponent("Contents/MacOS/launcher")
        #expect(fm.isExecutableFile(atPath: exe.path))
        #expect(try String(contentsOf: exe, encoding: .utf8).contains("/usr/bin/open 'licour://play?bottle=\(bottle)&app=42'"))
        let sign = Process()
        sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        sign.arguments = ["--verify", "--strict", "--verbose=2", app.path]
        try sign.run()
        sign.waitUntilExit()
        #expect(sign.terminationStatus == 0)
        #expect(try fm.contentsOfDirectory(atPath: root.path).count == 3)
        #expect(try String(contentsOf: foreign, encoding: .utf8) == "unrelated")
    }

    @Test func strictPlayURLRoundTrip() throws {
        let url = try #require(LicourURL.play(bottleID: bottle, appID: 42))
        #expect(LicourURL.parsePlay(url) == .init(bottleID: bottle, appID: 42))
        #expect(LicourURL.play(bottleID: bottle, appID: 0) == nil)
        let q = "bottle=\(bottle)&app=42"
        for text in ["steam://play?\(q)", "licour://play/?\(q)", "licour://play:80?\(q)",
                     "licour://u:p@play?\(q)", "licour://play?\(q)#", "licour://play?\(q)&app=42",
                     "licour://play?\(q)&x=1", "licour://play?\(q)&", "licour://play?app=42",
                     "licour://play?bottle=\(bottle)&app=%34%32", "licour://play?bottle=\(bottle)&app=+42",
                     "licour://play?bottle=\(bottle)&app=4294967296"] {
            #expect(LicourURL.parsePlay(try #require(URL(string: text))) == nil, Comment(rawValue: text))
        }
    }

    @Test func routesColdEventsAndSuppressesOnlyDuplicatePlayRequests() throws {
        var router = IncomingURLRouter()
        let start = ContinuousClock.now
        let play = try #require(LicourURL.play(bottleID: bottle, appID: 42))
        let key = LicourURL.Play(bottleID: bottle, appID: 42)
        let otherID = UUID()
        let other = try #require(LicourURL.play(bottleID: otherID, appID: 42))
        let steam = try #require(URL(string: "steam://joinlobby/42/123/456"))
        let invalid = try #require(URL(string: "licour://play?app=42"))
        #expect(router.receive(play, now: start) == .play(key))
        #expect(router.receive(play, now: start + .seconds(5)) == .duplicate)
        #expect(router.receive(other, now: start) == .play(.init(bottleID: otherID, appID: 42)))
        #expect(router.receive(steam, now: start) == .steam(steam))
        #expect(router.receive(steam, now: start) == .steam(steam))
        #expect(router.receive(invalid, now: start) == .invalidShortcut)
        router.finished(key, now: start + .seconds(5))
        #expect(router.receive(play, now: start + .seconds(5)) == .duplicate)
        #expect(router.receive(play, now: start + .seconds(7)) == .play(key))
    }

    @Test func removesOnlyAnOwnedShortcut() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let builder = GameLauncherBuilder(destination: root)
        let owned = try builder.build(name: "Game", bottleID: bottle, appID: 42)
        let otherID = UUID()
        let other = try builder.build(name: "Game", bottleID: otherID, appID: 42)
        let link = root.appendingPathComponent("Link.app")
        try fm.createSymbolicLink(at: link, withDestinationURL: other)
        #expect(try builder.remove(bottleID: bottle, appID: 42))
        #expect(!fm.fileExists(atPath: owned.path))
        #expect(!(try builder.remove(bottleID: bottle, appID: 42)))
        #expect(fm.fileExists(atPath: other.path))
        #expect(try fm.destinationOfSymbolicLink(atPath: link.path) == other.path)
    }
}
