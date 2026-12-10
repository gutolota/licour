import Foundation

/// Tracks native shortcut deliveries without changing Steam link dispatch semantics.
public struct IncomingURLRouter: Sendable {
    public enum Route: Equatable, Sendable {
        case play(LicourURL.Play), steam(URL), invalidShortcut, duplicate, ignored
    }

    private var active = Set<LicourURL.Play>()
    private var recent: [LicourURL.Play: ContinuousClock.Instant] = [:]

    public init() {}

    public mutating func receive(_ url: URL, now: ContinuousClock.Instant = .now) -> Route {
        switch url.scheme?.lowercased() {
        case "licour":
            guard let play = LicourURL.parsePlay(url) else { return .invalidShortcut }
            recent = recent.filter { $0.value > now }
            guard recent[play] == nil, active.insert(play).inserted else { return .duplicate }
            return .play(play)
        case "steam": return .steam(url)
        default: return .ignored
        }
    }

    public mutating func finished(_ play: LicourURL.Play, now: ContinuousClock.Instant = .now) {
        active.remove(play)
        recent[play] = now + .seconds(1)
    }
}
