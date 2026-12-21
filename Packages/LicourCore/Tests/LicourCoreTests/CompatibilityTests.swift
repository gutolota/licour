import Foundation
import Testing
@testable import LicourCore

struct CompatibilityTests {
    @Test func decisions() {
        #expect(Compatibility.next(.missingRuntime, tried: []) == .importRuntime)
        #expect(Compatibility.next(.graphics, tried: []) == .tryDXMT)
        #expect(Compatibility.next(.graphics, tried: [.tryDXMT]) == .ask)
        #expect(Compatibility.next(.sync, tried: [.tryDXMT]) == .disableSync)
        #expect(Compatibility.next(.sync, tried: [.tryDXMT, .disableSync]) == .ask)
        #expect(Compatibility.next(.unknown, tried: []) == .ask)
        #expect(Compatibility.next(.confirmed, tried: []) == .save)
    }

    @Test func retries() {
        var cycle = Compatibility.Cycle()
        func attempt(_ signal: Compatibility.Signal, ended: Bool = true, consent: Bool = true,
                     dxmt: Compatibility.DXMT = .available, sync: Bool = true) -> Compatibility.Action? {
            cycle.retry(signal, previousEnded: ended, consent: consent, dxmt: dxmt, syncEnabled: sync)
        }
        for state in [Compatibility.DXMT.active, .missing, .incompatible] {
            #expect(attempt(.graphics, dxmt: state) == nil)
        }
        #expect(attempt(.sync, sync: false) == nil)
        #expect(attempt(.graphics, ended: false) == nil)
        #expect(attempt(.graphics, consent: false) == nil)
        #expect(attempt(.missingRuntime) == nil)
        #expect(cycle.tried.isEmpty)
        #expect(attempt(.graphics) == .tryDXMT)
        #expect(attempt(.graphics) == nil)
        #expect(attempt(.sync) == .disableSync)
        #expect(attempt(.sync) == nil)
        #expect(cycle.tried.count == 2)
        var cancelled = Compatibility.Cycle()
        cancelled.cancel()
        let action = cancelled.retry(.graphics, previousEnded: true, consent: true, dxmt: .available, syncEnabled: true)
        #expect(action == nil)
    }

    @Test func scopedDiagnosisAndDeadline() {
        let process = ManagedProcessInfo(bottleID: UUID(), executableName: "launcher", pid: 42)
        func line(_ text: String, bottle: UUID? = nil, pid: Int32 = 42, age: Double = 0) -> ProcessLogEntry {
            ProcessLogEntry(timestamp: process.startedAt.addingTimeInterval(age), bottleID: bottle ?? process.bottleID,
                            pid: pid, executableName: "launcher", stream: .stderr, message: text)
        }
        var observation = LaunchObservation(process: process)
        observation.ingest([line("EGL_BAD_ALLOC", bottle: UUID()), line("EGL_BAD_ALLOC", pid: 43),
                            line("EGL_BAD_ALLOC", age: -1), line("fixme:msync: enabled"),
                            line("Library not loaded: other"), line("libinotify"), line("msync: unrelated error")])
        #expect(observation.signal == .unknown)
        #expect(observation.status(running: [process], exitCode: nil, now: process.startedAt) == .waiting)
        #expect(observation.status(running: [process], exitCode: nil, now: process.startedAt.addingTimeInterval(30)) == .ask)
        #expect(observation.status(running: [], exitCode: 0) == .ask)
        #expect(observation.status(running: [], exitCode: nil) == .ask)
        observation.ingest([line("msync: initialization failed")])
        #expect(observation.signal == .sync)
        observation.ingest([line("Could not create additional swap chains")])
        #expect(observation.status(running: [], exitCode: 1) == .failed(.graphics))
        observation.ingest([line("Library not loaded: @rpath/libinotify.dylib"), line("EGL_BAD_ALLOC")])
        #expect(observation.signal == .missingRuntime)
        var second = LaunchObservation(process: process)
        second.ingest([line("EGL_BAD_ALLOC")])
        #expect(second.signal == .graphics)
    }

    @Test func confirmedRecordsOnly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = LicourPaths(environment: ["LICOUR_HOME": root.path])
        let store = CompatibilityStore(paths: paths)
        let exe = root.appendingPathComponent("private.exe")
        let bottle = UUID()
        try Data(repeating: 1, count: 1_048_576).write(to: exe)
        func key(_ version: String = "v1", id: UUID? = nil) throws -> CompatibilityStore.Key {
            try CompatibilityStore.key(executable: exe, engineVersion: version, bottleID: id ?? bottle)
        }
        let original = try key()
        try store.save(.tryDXMT, for: original, confirmed: false)
        try store.save(.ask, for: original, confirmed: true)
        #expect(try store.load(original) == nil)
        try store.save(.tryDXMT, for: original, confirmed: true)
        #expect(try store.load(original) == .tryDXMT)
        #expect(try store.load(key("v2")) == nil)
        #expect(try store.load(key(id: UUID())) == nil)
        try Data(repeating: 1, count: 1_048_577).write(to: exe)
        #expect(try store.load(key()) == nil)
        let file = store.file(for: original)
        let json = try String(contentsOf: file, encoding: .utf8)
        #expect(!json.contains(root.path))
        #expect(!json.contains("private.exe"))
        let interrupted = CompatibilityStore(paths: paths, write: { _, _ in throw CocoaError(.fileWriteUnknown) })
        #expect(throws: CocoaError.self) { try interrupted.save(.disableSync, for: original, confirmed: true) }
        #expect(try store.load(original) == .tryDXMT)
        try Data("{".utf8).write(to: file)
        #expect(try store.load(original) == nil)
        try store.save(.disableSync, for: original, confirmed: true)
        try store.forget(original)
        #expect(try store.load(original) == nil)
    }
}
