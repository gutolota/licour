import Foundation

struct RetinaRegistry {
    private static let desktopKey = "HKCU\\Control Panel\\Desktop"
    let bottle: Bottle
    let engine: InstalledEngine
    let supervisor: WineProcessSupervisor
    let useRosetta: Bool

    private func request(_ arguments: [String]) -> LaunchRequest {
        LaunchRequest(bottle: bottle, engine: engine, executable: "reg", arguments: arguments,
                      useRosetta: useRosetta, extraEnvironment: ["WINEPREFIX": bottle.path.path])
    }

    func readDPI() async throws -> RetinaDPIReading {
        // Query the entire key: a successful enumeration can prove absence without guessing
        // from a localized error or treating a failed query as 'not found'.
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("licour-reg-\(UUID().uuidString)")
        try Data().write(to: output, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: output) }
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        let code = try await run(engine.wineBinaryURL, arguments: ["reg", "query", Self.desktopKey],
                                 seconds: 15, output: handle)
        guard code == 0 else { return .inconclusive }
        let lines = try String(contentsOf: output, encoding: .utf8).split(whereSeparator: \.isNewline)
        guard lines.first?.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("HKEY_CURRENT_USER\\Control Panel\\Desktop") == .orderedSame else {
            return .inconclusive
        }
        for line in lines.dropFirst() {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.first?.caseInsensitiveCompare("LogPixels") == .orderedSame else { continue }
            guard fields.count == 3, fields[1] == "REG_DWORD", fields[2].lowercased().hasPrefix("0x"),
                  let value = UInt32(fields[2].dropFirst(2), radix: 16) else { return .inconclusive }
            return .dword(value)
        }
        return .absent
    }

    func applyDPI(_ action: RetinaDPIAction) async throws {
        switch action {
        case .unchanged: break
        case .write(let value):
            try await write(["add", Self.desktopKey, "/v", "LogPixels", "/t", "REG_DWORD", "/d", String(value), "/f"])
        case .deleteValue:
            try await write(["delete", Self.desktopKey, "/v", "LogPixels", "/f"])
        }
    }

    func write(_ arguments: [String]) async throws {
        let result = try await supervisor.launchAndWait(request(arguments), timeoutSeconds: 15)
        guard result.exitCode == 0 else { throw RetinaScaleError.registryUnavailable }
    }

    func waitForIdle(seconds: TimeInterval) async throws -> Bool {
        // -w waits on Wine's prefix-specific server lock without starting or stopping a session.
        guard let server = engine.wineserverBinaryURL else { throw RetinaScaleError.registryUnavailable }
        let code = try await run(server, arguments: ["-w"], seconds: seconds)
        if code == nil { return false }
        guard code == 0 else { throw RetinaScaleError.registryUnavailable }
        return true
    }

    private func run(_ binary: URL, arguments: [String], seconds: TimeInterval, output: FileHandle = .nullDevice) async throws -> Int32? {
        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        process.currentDirectoryURL = bottle.path
        process.environment = supervisor.buildEnvironment(for: request([]))
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let deadline = ContinuousClock.now.advanced(by: .seconds(seconds))
        defer {
            // Only terminate this short-lived helper, never the running wineserver or Steam.
            if process.isRunning { process.terminate() }
        }
        while process.isRunning {
            if ContinuousClock.now >= deadline { return nil }
            try await Task.sleep(for: .milliseconds(20))
        }
        guard process.terminationReason == .exit else { throw RetinaScaleError.registryUnavailable }
        return process.terminationStatus
    }
}
