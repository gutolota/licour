import Foundation

enum RetinaDPIAction: Equatable {
    case unchanged
    case write(UInt32)
    case deleteValue
}

func retinaDPIRestore(previous: UInt32?, applied: UInt32, current: UInt32?) -> RetinaDPIAction {
    guard current == applied else { return .unchanged }
    if let previous { return .write(previous) }
    return .deleteValue
}

enum RetinaDPIReading: Equatable {
    case absent
    case dword(UInt32)
    case inconclusive

    func value() throws -> UInt32? {
        switch self {
        case .absent: nil
        case .dword(let value): value
        case .inconclusive: throw RetinaScaleError.registryUnavailable
        }
    }
}

enum RetinaScaleError: LocalizedError {
    case registryUnavailable
    case restartSession

    var errorDescription: String? {
        switch self {
        case .registryUnavailable: "Could not read or verify the bottle’s Retina registry settings."
        case .restartSession: "Use Steam → Exit and close all games and Wine apps in this bottle, then try again."
        }
    }
}

struct RetinaScale {
    private struct Snapshot: Codable {
        // Encode absence explicitly, so a malformed marker cannot be mistaken for absence.
        let previous: RetinaDPIReadingSnapshot
        let verified: Bool
    }

    private enum RetinaDPIReadingSnapshot: Codable {
        case absent
        case dword(UInt32)

        var value: UInt32? {
            if case .dword(let value) = self { return value }
            return nil
        }
    }

    static let dpi: UInt32 = 192
    let snapshotURL: URL

    func prepare(
        enabled: Bool,
        read: () async throws -> RetinaDPIReading,
        apply: (RetinaDPIAction) async throws -> Void
    ) async throws {
        let snapshot: Snapshot?
        do {
            snapshot = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: snapshotURL))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            snapshot = nil
        }
        if enabled {
            if let snapshot {
                // Never reapply over a user edit after a successful application. When the
                // previous attempt was interrupted, confirm its result instead of retrying.
                if !snapshot.verified {
                    guard try await read() == .dword(Self.dpi) else { throw RetinaScaleError.registryUnavailable }
                    try store(Snapshot(previous: snapshot.previous, verified: true))
                }
                return
            }
            let previous = try await read().value()
            guard previous != Self.dpi else { return }
            let prior = previous.map(RetinaDPIReadingSnapshot.dword) ?? .absent
            try store(Snapshot(previous: prior, verified: false))
            try await apply(.write(Self.dpi))
            guard try await read() == .dword(Self.dpi) else { throw RetinaScaleError.registryUnavailable }
            try store(Snapshot(previous: prior, verified: true))
        } else if let snapshot {
            let previous = snapshot.previous.value
            let current = try await read().value()
            let action = retinaDPIRestore(previous: previous, applied: Self.dpi, current: current)
            if action != .unchanged {
                try await apply(action)
                guard try await read().value() == previous else { throw RetinaScaleError.registryUnavailable }
            }
            try FileManager.default.removeItem(at: snapshotURL)
        }
    }

    private func store(_ snapshot: Snapshot) throws {
        try JSONEncoder().encode(snapshot).write(to: snapshotURL, options: .atomic)
    }
}
