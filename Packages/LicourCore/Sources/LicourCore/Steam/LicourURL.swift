import Foundation

public enum LicourURL {
    public struct Play: Hashable, Sendable {
        public let bottleID: UUID
        public let appID: Int

        public init(bottleID: UUID, appID: Int) {
            self.bottleID = bottleID
            self.appID = appID
        }
    }

    public static func play(bottleID: UUID, appID: Int) -> URL? {
        guard UInt32(exactly: appID) != nil, appID > 0 else { return nil }
        return URL(string: "licour://play?bottle=\(bottleID)&app=\(appID)")
    }

    public static func parsePlay(_ url: URL) -> Play? {
        let prefix = "licour://play?"
        let raw = url.absoluteString
        guard raw.hasPrefix(prefix) else { return nil }
        let pairs = raw.dropFirst(prefix.count).split(separator: "&", omittingEmptySubsequences: false)
        guard pairs.count == 2,
              let bottle = pairs.first(where: { $0.hasPrefix("bottle=") })?.dropFirst(7),
              let uuid = UUID(uuidString: String(bottle)), uuid.uuidString.lowercased() == bottle.lowercased(),
              let app = pairs.first(where: { $0.hasPrefix("app=") })?.dropFirst(4),
              let number = UInt32(app), number > 0, String(number) == app else { return nil }
        return Play(bottleID: uuid, appID: Int(number))
    }
}
