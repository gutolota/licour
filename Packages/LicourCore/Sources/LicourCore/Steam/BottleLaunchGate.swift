import Foundation
import Observation

/// Reserves a bottle synchronously at the app action boundary, before scheduling work.
@MainActor @Observable
public final class BottleLaunchGate {
    private var pending: Set<UUID> = []

    public init() {}
    public func contains(_ bottle: UUID) -> Bool { pending.contains(bottle) }

    @discardableResult
    public func start(_ bottle: UUID, operation: @escaping @MainActor () async -> Void) -> Task<Void, Never>? {
        guard pending.insert(bottle).inserted else { return nil }
        return Task {
            defer { pending.remove(bottle) }
            await operation()
        }
    }
}
