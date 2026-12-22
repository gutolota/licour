import Darwin
import Foundation

/// Errors raised by `WineProcessSupervisor`.
public enum WineProcessSupervisorError: Error, LocalizedError, Sendable {
    case wineBinaryMissing(URL)
    case bottleDirectoryMissing(URL)
    case rosettaUnavailable
    case dxmtUnavailable
    case launchFailed(String)
    case unsupportedBackend(GraphicsBackend, EngineArchitecture)

    public var errorDescription: String? {
        switch self {
        case .wineBinaryMissing(let url):
            return "Wine binary not found or not executable: \(url.path)"
        case .bottleDirectoryMissing(let url):
            return "Bottle directory not found: \(url.path)"
        case .rosettaUnavailable:
            return "Rosetta 2 (/usr/bin/arch) is unavailable on this Mac."
        case .dxmtUnavailable:
            return "A compatible DXMT layer is required for this retry."
        case .launchFailed(let details):
            return "Failed to start Wine process: \(details)"
        case .unsupportedBackend(let backend, let arch):
            return "\(backend.displayName) is not available on \(arch.displayName) engines. Use DXMT."
        }
    }
}

/// Supervises Wine/Steam/game processes per bottle with live log capture and selective kill.
public actor WineProcessSupervisor {
    public let paths: LicourPaths
    public let maxBufferedLogs: Int
    public nonisolated let liveAOTSupervisor: LiveAOTSupervisor

    private struct ActiveProcessRecord {
        let info: ManagedProcessInfo
        let process: Process
        let stdoutHandle: FileHandle
        let stderrHandle: FileHandle
        let logFileHandle: FileHandle?
        var waiters: [UUID: CheckedContinuation<Int32?, Never>]
    }

    private var activeProcesses: [UUID: ActiveProcessRecord] = [:]
    private var trashingBottles: Set<UUID> = []
    private var launchingPrefixes: Set<String> = []
    /// Internal helper calls inherit the maintenance scope; an unrelated task never does.
    @TaskLocal private static var maintenancePrefixes: Set<String> = []
    private var completedExitCodes: [UUID: Int32] = [:]
    private var logBuffer: [ProcessLogEntry] = []
    private var streamSubscribers: [UUID: AsyncStream<ProcessLogEntry>.Continuation] = [:]

    /// Reservations follow the actual prefix directory, including aliases, not a bottle index.
    nonisolated static func prefixKey(_ path: URL) -> String {
        path.resolvingSymlinksInPath().standardizedFileURL.path
    }

    public init(paths: LicourPaths = LicourPaths(), maxBufferedLogs: Int = 2000) {
        self.paths = paths
        self.maxBufferedLogs = max(100, maxBufferedLogs)
        self.liveAOTSupervisor = LiveAOTSupervisor(paths: paths)
    }

    // MARK: - Environment & Launch

    /// Variables inherited from Licour's own process that never reach an arm64 engine. Keeps the
    /// arm64 environment identical to the Gate 25 lab mirror (`licour-recompiler/tools/arm64_env.py`).
    static let arm64DroppedInheritedPrefixes = ["FEX_", "WINE", "DYLD_", "SikarugirApp", "LICOUR_"]

    /// Builds the full process environment for a `LaunchRequest` (pure helper).
    public nonisolated func buildEnvironment(
        for request: LaunchRequest,
        inheriting inherited: [String: String] = ProcessInfo.processInfo.environment
    ) -> [String: String] {
        let isARM64 = request.engine.effectiveArchitecture == .arm64
        // FEX settings are left at the engine's defaults; never leak the caller's FEX_* overrides.
        let dropped = isARM64 ? Self.arm64DroppedInheritedPrefixes : ["FEX_"]
        var env = inherited.filter { key, _ in !dropped.contains { key.hasPrefix($0) } }
        env["WINEPREFIX"] = request.bottle.path.path
        // Preserve the CX profile (drive_c/users/crossover) across launches from different shells.
        if request.engine.isLicourWine { env["CX_REPORT_REAL_USERNAME"] = nil }

        let existingPath = env["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = "\(request.engine.binDirectoryURL.path):\(existingPath)"

        var fallbackLibs: [String] = []
        let fm = FileManager.default
        let effectiveBackend = request.adjustment == .tryDXMT ? GraphicsBackend.dxmt : request.configuredBackend
        if effectiveBackend == .d3dmetal, !isARM64, let d3dmetalURL = request.d3dmetalLayerURL {
            let externalSubdir = d3dmetalURL.appendingPathComponent("external", isDirectory: true)
            if fm.fileExists(atPath: externalSubdir.path) {
                fallbackLibs.append(externalSubdir.path)
            }
            if fm.fileExists(atPath: d3dmetalURL.path) {
                fallbackLibs.append(d3dmetalURL.path)
            }

            let wineRoot = d3dmetalURL.appendingPathComponent("wine", isDirectory: true)
            if fm.fileExists(atPath: wineRoot.appendingPathComponent("x86_64-windows").path) {
                // Wine's renderer dispatch expects the parent of the architecture dirs.
                env["WINEDLLPATH_PREPEND"] = wineRoot.path
                env["WINEDLLPATH_D3DMETAL"] = wineRoot.path
            }
            let candidateDLLDirs = [
                d3dmetalURL.appendingPathComponent("wine/x86_64-unix", isDirectory: true),
                d3dmetalURL.appendingPathComponent("wine/x86_64-windows", isDirectory: true),
                d3dmetalURL.appendingPathComponent("x86_64-unix", isDirectory: true),
                d3dmetalURL.appendingPathComponent("x86_64-windows", isDirectory: true)
            ].filter { fm.fileExists(atPath: $0.path) }.map(\.path)

            if !candidateDLLDirs.isEmpty {
                var dllPaths = candidateDLLDirs
                if let existingWineDLLPath = env["WINEDLLPATH"], !existingWineDLLPath.isEmpty {
                    dllPaths.append(existingWineDLLPath)
                }
                env["WINEDLLPATH"] = dllPaths.joined(separator: ":")
            }
        }

        // Engine libraries, then Licour's own runtime (libinotify, FreeType, GnuTLS, SDL2 built by
        // scripts/build-runtime.sh), then the Sikarugir Template copy an older Licour may have left.
        let candidateLibDirs: [URL] = [
            request.engine.rootURL.appendingPathComponent("lib64", isDirectory: true),
            request.engine.libDirectoryURL,
            request.engine.rootURL.appendingPathComponent("Frameworks", isDirectory: true),
            request.engine.rootURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Frameworks", isDirectory: true),
            paths.runtimeDirectory
        ] + paths.legacySikarugirTemplateApps().map { $0.appendingPathComponent("Contents/Frameworks", isDirectory: true) }
        for dir in candidateLibDirs where fm.fileExists(atPath: dir.path) {
            if !fallbackLibs.contains(dir.path) {
                fallbackLibs.append(dir.path)
            }
        }

        if let existingDyld = env["DYLD_FALLBACK_LIBRARY_PATH"], !existingDyld.isEmpty {
            fallbackLibs.append(existingDyld)
        }
        // The arm64 engine resolves its own libraries (rpaths); the x86_64 runtime dirs above must not reach it.
        if !fallbackLibs.isEmpty, !isARM64 {
            env["DYLD_FALLBACK_LIBRARY_PATH"] = fallbackLibs.joined(separator: ":")
        }

        // Sikarugir Wine 11 builds refuse to spawn processes (run_wineboot failed to start
        // wineboot 1) unless the wrapper marker `SikarugirAppWine11=1` is present.
        let isSikarugirEngine = Self.isSikarugir(request.engine)
        if isSikarugirEngine, !isARM64 {
            env["SikarugirAppWine11"] = "1"
        }

        if isARM64 {
            switch effectiveBackend {
            case .dxmt: env["GRAPHICS_BACKEND"] = "dxmt"
            case .d3dmetal: env["GRAPHICS_BACKEND"] = "d3dmetal"
            case .dxvk: env["GRAPHICS_BACKEND"] = "dxvk"
            case .wined3d: break
            }
            // Same as the lab mirror; a bottle's own WINEDEBUG (environmentVariables) still wins below.
            env["WINEDEBUG"] = "-all"
        } else if request.adjustment != .tryDXMT, effectiveBackend == .dxmt,
                  let dxmtDir = resolveDXMTDirectory(for: request.engine, isSikarugirEngine: isSikarugirEngine) {
            // DXMT is injected per launch as a separate layer, never copied over the engine.
            env["WINEDLLPATH_DXMT"] = dxmtDir.path
            // Lets a swapchain target a window owned by another process (Steam's CEF GPU process).
            env["DXMT_ALLOW_CROSS_PROCESS_SWAPCHAIN"] = "1"
        }

        let resolved = request.bottle.configuration.resolvedEnvironment(gameRecipe: request.gameRecipe)
        for (key, value) in resolved {
            env[key] = value
        }

        for (key, value) in request.extraEnvironment {
            // Extra DLL overrides extend the bottle's overrides instead of replacing them.
            if key == "WINEDLLOVERRIDES", let existing = env[key], !existing.isEmpty {
                env[key] = existing + ";" + value
            } else {
                env[key] = value
            }
        }

        // Explicit one-shot adjustments win over inherited, recipe and extra values.
        if request.adjustment == .disableSync {
            env["WINEMSYNC"] = nil
            env["WINEESYNC"] = nil
        } else if request.adjustment == .tryDXMT, !isARM64 {
            env["WINEDLLPATH_PREPEND"] = nil
            env["WINEDLLPATH_D3DMETAL"] = nil
            env["WINEDLLPATH_DXMT"] = resolveDXMTDirectory(for: request.engine, isSikarugirEngine: isSikarugirEngine)?.path
            env["DXMT_ALLOW_CROSS_PROCESS_SWAPCHAIN"] = "1"
        }
        // x86_64 engines without Vulkan can overflow wine_dbg_output on dyld's long library search
        // error and then crash (e.g. D3DMetal on Sikarugir Wine 11). Silence only that channel.
        if !isARM64 {
            let debug = env["WINEDEBUG"] ?? ""
            if !debug.hasSuffix("-vulkan") {
                env["WINEDEBUG"] = debug.isEmpty ? "-vulkan" : debug + ",-vulkan"
            }
        }
        return env
    }

    /// Checks whether an ARM64 engine (e.g. MetalSharp-Wine 16.0) bundles the requested backend runtime.
    public static func arm64SupportsBackend(_ backend: GraphicsBackend, engine: InstalledEngine) -> Bool {
        if backend == .dxmt { return true }
        let fm = FileManager.default
        let contentsRoot = engine.wineBinaryURL.deletingLastPathComponent().deletingLastPathComponent()
        let roots = [contentsRoot, engine.rootURL, engine.rootURL.appendingPathComponent("Contents", isDirectory: true)]
        switch backend {
        case .d3dmetal:
            return roots.contains {
                fm.fileExists(atPath: $0.appendingPathComponent("share/metalsharp/runtime/d3dmetal-gptk4-beta4/external/D3DMetal.framework").path) ||
                fm.fileExists(atPath: $0.appendingPathComponent("share/metalsharp/runtime/d3dmetal-gptk4-beta4/wine/aarch64-windows/d3d12.dll").path)
            }
        case .dxvk:
            return roots.contains {
                fm.fileExists(atPath: $0.appendingPathComponent("lib/dxvk/x86_64-windows/d3d9.dll").path)
            }
        case .dxmt:
            return true
        case .wined3d:
            return false
        }
    }

    private static func isSikarugir(_ engine: InstalledEngine) -> Bool {
        let versionFile = engine.wineBinaryURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("version", isDirectory: false)
        return ((try? String(contentsOf: versionFile, encoding: .utf8)) ?? "").lowercased().contains("sikarugir")
    }

    public nonisolated func dxmtAvailability(for request: LaunchRequest) -> Compatibility.DXMT {
        let active = request.configuredBackend == .dxmt
        if request.engine.effectiveArchitecture == .arm64 { return active ? .active : .incompatible }
        guard resolveDXMTDirectory(for: request.engine, isSikarugirEngine: Self.isSikarugir(request.engine)) != nil
        else { return .missing }
        return active || request.adjustment == .tryDXMT ? .active : .available
    }

    /// Picks the DXMT build to inject.
    ///
    /// Sikarugir engines ship a `winemetal.dll` that must match the DXMT build, so for them the
    /// DXMT inside the Template copy left by Licour 0.2.1/0.2.2 wins when it exists (read only, never
    /// downloaded again). Otherwise the DXMT layer installed by `licour engine install-dxmt` is used.
    public nonisolated func resolveDXMTDirectory(for engine: InstalledEngine, isSikarugirEngine: Bool) -> URL? {
        let fm = FileManager.default
        func valid(_ url: URL) -> Bool {
            fm.fileExists(atPath: url.appendingPathComponent("x86_64-windows/d3d11.dll").path)
        }
        if isSikarugirEngine {
            for template in paths.legacySikarugirTemplateApps() {
                let candidate = template.appendingPathComponent("Contents/SharedSupport/renderer/dxmt/wine", isDirectory: true)
                if valid(candidate) { return candidate }
            }
        }
        if let version = engine.dxmtVersion {
            let layer = paths.layersDirectory
                .appendingPathComponent("dxmt", isDirectory: true)
                .appendingPathComponent(version, isDirectory: true)
                .appendingPathComponent("wine", isDirectory: true)
            if valid(layer) { return layer }
        }
        return engine.isLicourWine ? EngineManager.licourDXMTDirectory(in: engine.rootURL) : nil
    }

    /// Launches a process inside the requested bottle and engine without blocking on exit.
    public func launch(_ request: LaunchRequest) throws -> ManagedProcessInfo {
        guard !trashingBottles.contains(request.bottle.id) else {
            throw BottleManagerError.bottleBusy(request.bottle.path)
        }
        let prefix = Self.prefixKey(request.bottle.path)
        let isMaintenance = Self.maintenancePrefixes.contains(prefix)
        guard isMaintenance || launchingPrefixes.insert(prefix).inserted else {
            throw BottleManagerError.bottleBusy(request.bottle.path)
        }
        defer { if !isMaintenance { launchingPrefixes.remove(prefix) } }
        try request.bottle.validateEngineArchitecture(request.engine.effectiveArchitecture)
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: request.engine.wineBinaryURL.path) else {
            throw WineProcessSupervisorError.wineBinaryMissing(request.engine.wineBinaryURL)
        }
        guard fm.fileExists(atPath: request.bottle.path.path) else {
            throw WineProcessSupervisorError.bottleDirectoryMissing(request.bottle.path)
        }
        let backend = request.configuredBackend
        if request.engine.effectiveArchitecture == .arm64,
           !Self.arm64SupportsBackend(backend, engine: request.engine) {
            throw WineProcessSupervisorError.unsupportedBackend(backend, .arm64)
        }

        let process = Process()
        if request.useRosetta {
            let archPath = "/usr/bin/arch"
            guard fm.isExecutableFile(atPath: archPath) else {
                throw WineProcessSupervisorError.rosettaUnavailable
            }
        }
        // Launch x86_64 Wine directly instead of via `/usr/bin/arch`: SIP strips all `DYLD_*`
        // environment variables from `/usr/bin/arch`, breaking `DYLD_FALLBACK_LIBRARY_PATH`.
        // macOS runs pure x86_64 Mach-O binaries under Rosetta 2 automatically.
        process.executableURL = request.engine.wineBinaryURL
        process.arguments = [request.executable] + request.arguments

        let environment = buildEnvironment(for: request)
        if request.adjustment == .tryDXMT,
           request.engine.effectiveArchitecture == .arm64 || environment["WINEDLLPATH_DXMT"] == nil {
            throw WineProcessSupervisorError.dxmtUnavailable
        }
        process.environment = environment
        process.currentDirectoryURL = request.workingDirectory ?? request.bottle.path

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let processID = UUID()
        let execName = URL(fileURLWithPath: request.executable).lastPathComponent
        let logFileHandle = prepareLogFile(bottleName: request.bottle.name, executableName: execName)

        do {
            try process.run()
        } catch {
            try? logFileHandle?.close()
            throw WineProcessSupervisorError.launchFailed(error.localizedDescription)
        }

        let pid = process.processIdentifier
        let info = ManagedProcessInfo(
            id: processID,
            bottleID: request.bottle.id,
            executableName: execName,
            pid: pid,
            startedAt: Date(),
            isSteamClient: request.isSteamClient
        )

        activeProcesses[processID] = ActiveProcessRecord(
            info: info,
            process: process,
            stdoutHandle: stdoutPipe.fileHandleForReading,
            stderrHandle: stderrPipe.fileHandleForReading,
            logFileHandle: logFileHandle,
            waiters: [:]
        )

        appendLogEntry(
            ProcessLogEntry(
                bottleID: request.bottle.id,
                pid: pid,
                executableName: execName,
                stream: .system,
                message: "Started \(request.executable) (PID \(pid))"
            ),
            fileHandle: logFileHandle
        )

        let bottleID = request.bottle.id
        if request.engine.effectiveArchitecture == .arm64 && request.bottle.configuration.liveAOTEnabled {
            let launchBottle = request.bottle
            let launchEngine = request.engine
            Task { [liveAOTSupervisor] in
                _ = await liveAOTSupervisor.ensureRunning(for: launchBottle, engine: launchEngine)
            }
        }
        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            let text = String(decoding: data, as: UTF8.self)
            Task {
                await self?.ingestOutput(
                    text,
                    stream: .stdout,
                    processID: processID,
                    bottleID: bottleID,
                    pid: pid,
                    executableName: execName
                )
            }
        }

        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            let text = String(decoding: data, as: UTF8.self)
            Task {
                await self?.ingestOutput(
                    text,
                    stream: .stderr,
                    processID: processID,
                    bottleID: bottleID,
                    pid: pid,
                    executableName: execName
                )
            }
        }

        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            Task {
                await self?.handleTermination(processID: processID, exitCode: status)
            }
        }

        return info
    }

    /// Launches a process and waits until it exits (or times out).
    public func launchAndWait(_ request: LaunchRequest, timeoutSeconds: TimeInterval? = nil) async throws -> LaunchResult {
        let info = try launch(request)
        let code = await waitForExit(processID: info.id, timeoutSeconds: timeoutSeconds)
        return LaunchResult(processInfo: info, exitCode: code)
    }

    /// Waits asynchronously for a managed process to finish.
    public func waitForExit(processID: UUID, timeoutSeconds: TimeInterval? = nil) async -> Int32? {
        if let finished = completedExitCodes[processID] {
            return finished
        }
        guard activeProcesses[processID] != nil else {
            return nil
        }

        let waiterID = UUID()
        if let timeoutSeconds {
            Task {
                let ns = UInt64(max(0, timeoutSeconds) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: ns)
                self.timeoutWaiter(processID: processID, waiterID: waiterID)
            }
        }

        return await withCheckedContinuation { continuation in
            if let finished = completedExitCodes[processID] {
                continuation.resume(returning: finished)
                return
            }
            guard var record = activeProcesses[processID] else {
                continuation.resume(returning: nil)
                return
            }
            record.waiters[waiterID] = continuation
            activeProcesses[processID] = record
        }
    }

    // MARK: - Introspection & Control

    public func observe(_ previous: LaunchObservation, now: Date = Date())
        -> (observation: LaunchObservation, status: LaunchObservation.Status) {
        var observation = previous
        let process = observation.process
        observation.ingest(recentLogs(forBottle: process.bottleID, limit: maxBufferedLogs))
        let status = observation.status(running: runningProcesses(forBottle: process.bottleID),
                                        exitCode: completedExitCodes[process.id], now: now)
        return (observation, status)
    }

    public func runningProcesses(forBottle bottleID: UUID? = nil) -> [ManagedProcessInfo] {
        let all = activeProcesses.values.map(\.info)
        let filtered = bottleID.map { id in all.filter { $0.bottleID == id } } ?? all
        return filtered.sorted { $0.startedAt < $1.startedAt }
    }

    public func recentLogs(forBottle bottleID: UUID? = nil, limit: Int = 200) -> [ProcessLogEntry] {
        let filtered = bottleID.map { id in logBuffer.filter { $0.bottleID == id } } ?? logBuffer
        if filtered.count <= limit {
            return filtered
        }
        return Array(filtered.suffix(limit))
    }

    /// Clears buffered logs (for a specific bottle or all bottles).
    public func clearLogs(forBottle bottleID: UUID? = nil) {
        if let bottleID {
            logBuffer.removeAll { $0.bottleID == bottleID }
        } else {
            logBuffer.removeAll()
        }
    }

    /// Subscribes to live log entries as an `AsyncStream`.
    public func logStream() -> AsyncStream<ProcessLogEntry> {
        let subscriberID = UUID()
        return AsyncStream { continuation in
            streamSubscribers[subscriberID] = continuation
            continuation.onTermination = { [weak self] _ in
                Task {
                    await self?.removeSubscriber(id: subscriberID)
                }
            }
        }
    }

    /// Sends SIGTERM (or SIGKILL when `force == true`) to a single managed process without affecting siblings.
    @discardableResult
    public func terminateProcess(id: UUID, force: Bool = false) -> Bool {
        guard let record = activeProcesses[id] else {
            return false
        }
        let signal: Int32 = force ? SIGKILL : SIGTERM
        return Darwin.kill(record.info.pid, signal) == 0
    }

    public func trashBottle(id: UUID, expectedPath: URL, manager: BottleManager) async throws {
        guard runningProcesses(forBottle: id).isEmpty, trashingBottles.insert(id).inserted else {
            throw BottleManagerError.bottleBusy(expectedPath)
        }
        defer { trashingBottles.remove(id) }
        try await manager.trashBottle(id: id, expectedPath: expectedPath)
    }

    /// Runs `wineserver -k` cleanly against a bottle's `WINEPREFIX`.
    public func shutdownBottle(bottle: Bottle, engine: InstalledEngine, useRosetta: Bool = true) async throws {
        try await withInternalMaintenance(bottle: bottle) { () async throws -> Void in
            try await shutdownWineserver(bottle: bottle, engine: engine, useRosetta: useRosetta)
        }
    }

    /// Supervisor-owned helper launches are allowed under the task's reservation, without releasing
    /// the prefix for any other task; the public reservation stays in force for the whole operation.
    func withInternalMaintenance<T: Sendable>(
        bottle: Bottle, operation: @Sendable () async throws -> T
    ) async throws -> T {
        let prefix = Self.prefixKey(bottle.path)
        return try await Self.$maintenancePrefixes.withValue(Self.maintenancePrefixes.union([prefix])) {
            try await operation()
        }
    }

    private func reservePrefixes(_ bottles: [Bottle]) throws -> [String] {
        var keys: [String] = []
        func rollback() { keys.forEach { launchingPrefixes.remove($0) } }
        for bottle in bottles {
            let key = Self.prefixKey(bottle.path)
            guard launchingPrefixes.insert(key).inserted else {
                rollback()
                throw BottleManagerError.bottleBusy(bottle.path)
            }
            keys.append(key)
        }
        return keys
    }

    public func withIdlePrefixes<T: Sendable>(
        _ bottles: [Bottle], operation: @Sendable () async throws -> T
    ) async throws -> T {
        let keys = try reservePrefixes(bottles)
        defer { keys.forEach { launchingPrefixes.remove($0) } }
        return try await operation()
    }

    private func shutdownWineserver(bottle: Bottle, engine: InstalledEngine, useRosetta: Bool) async throws {
        guard let wineserver = engine.wineserverBinaryURL else {
            throw WineProcessSupervisorError.wineBinaryMissing(
                engine.binDirectoryURL.appendingPathComponent("wineserver")
            )
        }
        let process = Process()
        // Run `wineserver` directly so macOS preserves `DYLD_FALLBACK_LIBRARY_PATH` under Rosetta 2.
        process.executableURL = wineserver
        process.arguments = ["-k"]
        process.environment = buildEnvironment(
            for: LaunchRequest(
                bottle: bottle,
                engine: engine,
                executable: "wineserver",
                useRosetta: useRosetta
            )
        )
        // Unread pipes would deadlock once Wine writes more than the pipe buffer.
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        await liveAOTSupervisor.stopIfIdle(bottleID: bottle.id)
    }

    // MARK: - Internal Event Handling

    private func ingestOutput(
        _ text: String,
        stream: LogStreamKind,
        processID: UUID,
        bottleID: UUID,
        pid: Int32,
        executableName: String
    ) {
        let fileHandle = activeProcesses[processID]?.logFileHandle
        let lines = text.split(whereSeparator: \.isNewline)
        for line in lines {
            let entry = ProcessLogEntry(
                bottleID: bottleID,
                pid: pid,
                executableName: executableName,
                stream: stream,
                message: String(line)
            )
            appendLogEntry(entry, fileHandle: fileHandle)
        }
    }

    private func handleTermination(processID: UUID, exitCode: Int32) {
        guard let record = activeProcesses.removeValue(forKey: processID) else {
            completedExitCodes[processID] = exitCode
            return
        }

        record.stdoutHandle.readabilityHandler = nil
        record.stderrHandle.readabilityHandler = nil

        let trailingOut = record.stdoutHandle.readDataToEndOfFile()
        if !trailingOut.isEmpty {
            let text = String(decoding: trailingOut, as: UTF8.self)
            for line in text.split(whereSeparator: \.isNewline) {
                appendLogEntry(
                    ProcessLogEntry(
                        bottleID: record.info.bottleID,
                        pid: record.info.pid,
                        executableName: record.info.executableName,
                        stream: .stdout,
                        message: String(line)
                    ),
                    fileHandle: record.logFileHandle
                )
            }
        }

        let trailingErr = record.stderrHandle.readDataToEndOfFile()
        if !trailingErr.isEmpty {
            let text = String(decoding: trailingErr, as: UTF8.self)
            for line in text.split(whereSeparator: \.isNewline) {
                appendLogEntry(
                    ProcessLogEntry(
                        bottleID: record.info.bottleID,
                        pid: record.info.pid,
                        executableName: record.info.executableName,
                        stream: .stderr,
                        message: String(line)
                    ),
                    fileHandle: record.logFileHandle
                )
            }
        }

        appendLogEntry(
            ProcessLogEntry(
                bottleID: record.info.bottleID,
                pid: record.info.pid,
                executableName: record.info.executableName,
                stream: .system,
                message: "Process exited (code \(exitCode))"
            ),
            fileHandle: record.logFileHandle
        )

        try? record.logFileHandle?.close()
        completedExitCodes[processID] = exitCode

        if runningProcesses(forBottle: record.info.bottleID).isEmpty {
            let finishedBottleID = record.info.bottleID
            Task { [liveAOTSupervisor] in
                await liveAOTSupervisor.stopIfIdle(bottleID: finishedBottleID)
            }
        }

        for (_, continuation) in record.waiters {
            continuation.resume(returning: exitCode)
        }
    }

    private func timeoutWaiter(processID: UUID, waiterID: UUID) {
        guard var record = activeProcesses[processID],
              let continuation = record.waiters.removeValue(forKey: waiterID) else {
            return
        }
        activeProcesses[processID] = record
        continuation.resume(returning: nil)
    }

    private func removeSubscriber(id: UUID) {
        streamSubscribers.removeValue(forKey: id)
    }

    private func appendLogEntry(_ entry: ProcessLogEntry, fileHandle: FileHandle?) {
        logBuffer.append(entry)
        if logBuffer.count > maxBufferedLogs {
            logBuffer.removeFirst(logBuffer.count - maxBufferedLogs)
        }

        if let fileHandle {
            let line = "[\(entry.stream.rawValue.uppercased())] [\(entry.executableName):\(entry.pid)] \(entry.message)\n"
            if let data = line.data(using: .utf8) {
                try? fileHandle.write(contentsOf: data)
            }
        }

        for continuation in streamSubscribers.values {
            continuation.yield(entry)
        }
    }

    private func prepareLogFile(bottleName: String, executableName: String) -> FileHandle? {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: paths.logsDirectory, withIntermediateDirectories: true)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withFullDate, .withTime]
            let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let safeBottle = bottleName.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
            let safeExec = executableName.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
            let filename = "\(String(safeBottle))-\(String(safeExec))-\(stamp).log"
            let fileURL = paths.logsDirectory.appendingPathComponent(filename, isDirectory: false)
            fm.createFile(atPath: fileURL.path, contents: nil)
            return try FileHandle(forWritingTo: fileURL)
        } catch {
            return nil
        }
    }
}
