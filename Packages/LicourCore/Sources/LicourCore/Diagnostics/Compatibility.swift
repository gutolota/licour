public enum Compatibility {
    public enum Signal: Sendable, Equatable { case missingRuntime, graphics, sync, unknown, confirmed }
    public enum Action: String, Codable, Hashable, Sendable {
        case importRuntime, tryDXMT, disableSync, ask, save

        var isOverride: Bool { self == .tryDXMT || self == .disableSync }
    }

    public static func next(_ signal: Signal, tried: Set<Action>) -> Action {
        switch signal {
        case .confirmed: return .save
        case .missingRuntime: return .importRuntime
        case .graphics: return tried.count < 2 && !tried.contains(.tryDXMT) ? .tryDXMT : .ask
        case .sync: return tried.count < 2 && !tried.contains(.disableSync) ? .disableSync : .ask
        case .unknown: return .ask
        }
    }

    public enum DXMT: Sendable, Equatable { case available, active, missing, incompatible }

    /// Keep one cycle per UI session. Reserve an attempt only at dispatch time,
    /// after checking that the previous launch (including any child) ended.
    public struct Cycle: Sendable {
        public private(set) var tried: Set<Action> = []
        public private(set) var cancelled = false

        public init() {}
        public mutating func cancel() { cancelled = true }

        public mutating func retry(_ signal: Signal, previousEnded: Bool, consent: Bool,
                                   dxmt: DXMT, syncEnabled: Bool) -> Action? {
            guard !cancelled, consent, previousEnded else { return nil }
            let action = Compatibility.next(signal, tried: tried)
            switch action {
            case .tryDXMT where dxmt == .available, .disableSync where syncEnabled:
                tried.insert(action)
                return action
            default: return nil
            }
        }
    }
}
