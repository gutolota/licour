import Foundation

/// Feed snapshots on process events and at the deadline. Retains no log text.
public struct LaunchObservation: Sendable {
    public enum Status: Sendable, Equatable {
        case waiting, ask, failed(Compatibility.Signal)
    }

    public let process: ManagedProcessInfo
    public var deadline: Date { process.startedAt.addingTimeInterval(30) }
    public private(set) var signal: Compatibility.Signal = .unknown

    public init(process: ManagedProcessInfo) { self.process = process }

    public mutating func ingest(_ logs: [ProcessLogEntry]) {
        guard signal != .missingRuntime else { return }
        for entry in logs where entry.bottleID == process.bottleID && entry.pid == process.pid
            && entry.timestamp >= process.startedAt && entry.timestamp <= deadline {
            let text = entry.message.lowercased()
            if text.contains("library not loaded"), text.contains("libinotify") {
                signal = .missingRuntime
                return
            }
            if text.contains("egl_bad_alloc") || text.contains("could not create additional swap chains") {
                signal = .graphics
            } else if signal == .unknown && Self.syncErrors.contains(where: { text.contains($0) }) {
                signal = .sync
            }
        }
    }

    private static let syncErrors = [
        "failed to initialize msync", "could not initialize msync", "msync initialization failed",
        "msync: initialization failed", "msync: failed to initialize", "msync_init failed",
        "msync: failed to init msync", "failed to init msync"
    ]

    /// A launcher exiting is not proof that a game started or stopped.
    public func status(running: [ManagedProcessInfo], exitCode: Int32?, now: Date = Date()) -> Status {
        if let exitCode { return exitCode == 0 ? .ask : .failed(signal) }
        return now < deadline && running.contains(where: { $0.id == process.id }) ? .waiting : .ask
    }
}
