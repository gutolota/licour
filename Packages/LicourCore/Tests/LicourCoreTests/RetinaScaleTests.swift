import Foundation
import Testing
@testable import LicourCore

struct RetinaScaleTests {
    @Test func restoresPriorLogPixels() {
        #expect(retinaDPIRestore(previous: nil, applied: 192, current: 192) == .deleteValue)
        #expect(retinaDPIRestore(previous: 120, applied: 192, current: 192) == .write(120))
    }

    @Test func doesNotWriteWhenSnapshotCannotBeStored() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = root.appendingPathComponent("missing-parent/scale.json")
        var writes: [RetinaDPIAction] = []
        await #expect(throws: (any Error).self) {
            try await RetinaScale(snapshotURL: snapshot).prepare(enabled: true, read: { .dword(120) }, apply: { writes.append($0) })
        }
        #expect(writes.isEmpty)
    }

    @Test(arguments: [nil, UInt32(120)] as [UInt32?])
    func snapshotsOnceAndRestores(previous: UInt32?) async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let snapshot = root.appendingPathComponent("scale.json")
        var current = previous
        var writes: [RetinaDPIAction] = []
        let read = { current.map(RetinaDPIReading.dword) ?? .absent }
        let apply: (RetinaDPIAction) async throws -> Void = { action in
            writes.append(action)
            #expect(FileManager.default.fileExists(atPath: snapshot.path))
            switch action {
            case .write(let value): current = value
            case .deleteValue: current = nil
            case .unchanged: break
            }
        }
        try await RetinaScale(snapshotURL: snapshot).prepare(enabled: false, read: { Issue.record("Unmanaged DPI queried"); return .inconclusive }, apply: apply)
        try await RetinaScale(snapshotURL: snapshot).prepare(enabled: true, read: read, apply: apply)
        try await RetinaScale(snapshotURL: snapshot).prepare(enabled: true, read: read, apply: apply)
        try await RetinaScale(snapshotURL: snapshot).prepare(enabled: false, read: read, apply: apply)
        #expect(writes == [.write(192), previous.map(RetinaDPIAction.write) ?? .deleteValue])
        #expect(current == previous)
        #expect(!FileManager.default.fileExists(atPath: snapshot.path))
    }

    @Test func inconclusiveQueryCannotBecomeAnAbsentSnapshot() async throws {
        let snapshot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: snapshot) }
        await #expect(throws: (any Error).self) {
            try await RetinaScale(snapshotURL: snapshot).prepare(enabled: true, read: { .inconclusive }, apply: { _ in Issue.record("Unexpected registry write") })
        }
        #expect(!FileManager.default.fileExists(atPath: snapshot.path))
    }

    @Test func preservesManualChanges() {
        #expect(retinaDPIRestore(previous: 120, applied: 192, current: 144) == .unchanged)
        #expect(retinaDPIRestore(previous: 120, applied: 192, current: nil) == .unchanged)
    }

    @Test func failedApplicationDoesNotSilentlyBecomeSuccessOnNextLaunch() async throws {
        let snapshot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: snapshot) }
        let scale = RetinaScale(snapshotURL: snapshot)
        for _ in 0..<2 {
            await #expect(throws: RetinaScaleError.registryUnavailable) {
                try await scale.prepare(enabled: true, read: { .dword(120) }, apply: { _ in })
            }
            #expect(FileManager.default.fileExists(atPath: snapshot.path))
        }
        try await scale.prepare(enabled: false, read: { .dword(120) }, apply: { _ in Issue.record("Unexpected registry write") })
        #expect(!FileManager.default.fileExists(atPath: snapshot.path))
    }
}
