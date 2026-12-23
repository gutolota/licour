import Darwin
import Foundation

/// Live status of one active game process attached by `licour-aotd`.
public struct LiveAOTSessionStatus: Codable, Sendable, Equatable, Identifiable {
    public var id: Int32 { macPID }
    public let macPID: Int32
    public let exe: String
    public let module: String
    public let state: String
    public let activeFunctions: Int
    public let patchedEntries: Int
    public let loadedShards: Int
    public let sessionCompiledShards: Int
    public let quarantinedCount: Int
    public let skipReason: String?

    enum CodingKeys: String, CodingKey {
        case macPID = "mac_pid"
        case exe
        case module
        case state
        case activeFunctions = "active_functions"
        case patchedEntries = "patched_entries"
        case loadedShards = "loaded_shards"
        case sessionCompiledShards = "session_compiled_shards"
        case quarantinedCount = "quarantined_count"
        case skipReason = "skip_reason"
    }
}

/// Top-level JSON snapshot published by `licour-aotd` to `--status-file`.
public struct LiveAOTDaemonStatus: Codable, Sendable, Equatable {
    public let schema: Int
    public let daemonPID: Int32
    public let state: String
    public let prefix: String
    public let cacheDir: String
    public let updatedAt: String
    public let sessions: [LiveAOTSessionStatus]

    enum CodingKeys: String, CodingKey {
        case schema
        case daemonPID = "daemon_pid"
        case state
        case prefix
        case cacheDir = "cache_dir"
        case updatedAt = "updated_at"
        case sessions
    }
}

/// Persisted `.licourcache.json` summary for one game binary.
public struct LiveAOTCacheEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String { cacheFile }
    public let cacheFile: String
    public let moduleName: String
    public let peSHA16: String
    public let compiledFunctions: Int
    public let quarantinedFunctions: Int
    public let baseDLLExists: Bool

    public init(
        cacheFile: String,
        moduleName: String,
        peSHA16: String,
        compiledFunctions: Int,
        quarantinedFunctions: Int,
        baseDLLExists: Bool
    ) {
        self.cacheFile = cacheFile
        self.moduleName = moduleName
        self.peSHA16 = peSHA16
        self.compiledFunctions = compiledFunctions
        self.quarantinedFunctions = quarantinedFunctions
        self.baseDLLExists = baseDLLExists
    }
}

/// Resolved executable paths for running `licour-aotd`.
public struct LiveAOTToolchain: Sendable, Equatable {
    public let pythonURL: URL
    public let daemonScriptURL: URL

    public init(pythonURL: URL, daemonScriptURL: URL) {
        self.pythonURL = pythonURL
        self.daemonScriptURL = daemonScriptURL
    }

    /// Resolves the Live AOT daemon script & Python runtime from env vars, app bundle, or dev layout.
    public static func resolve(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        bundleResourceURL: URL? = Bundle.main.resourceURL
    ) -> LiveAOTToolchain? {
        let fm = FileManager.default
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)

        var scriptCandidates: [URL] = []
        if let override = environment["LICOUR_AOT_DAEMON"], !override.isEmpty {
            scriptCandidates.append(URL(fileURLWithPath: (override as NSString).expandingTildeInPath))
        }
        if let res = bundleResourceURL {
            scriptCandidates.append(res.appendingPathComponent("AOT/tools/licour_aotd.py"))
            scriptCandidates.append(res.appendingPathComponent("AOT/licour_aotd.py"))
        }
        scriptCandidates.append(home.appendingPathComponent("dev/licour-recompiler-wholeaot/tools/licour_aotd.py"))
        scriptCandidates.append(home.appendingPathComponent("dev/licour-recompiler/tools/licour_aotd.py"))

        guard let scriptURL = scriptCandidates.first(where: { fm.fileExists(atPath: $0.path) }) else {
            return nil
        }

        var pythonCandidates: [URL] = []
        if let overridePy = environment["LICOUR_AOT_PYTHON"], !overridePy.isEmpty {
            pythonCandidates.append(URL(fileURLWithPath: (overridePy as NSString).expandingTildeInPath))
        }
        if let res = bundleResourceURL {
            pythonCandidates.append(res.appendingPathComponent("AOT/venv/bin/python"))
        }
        pythonCandidates.append(home.appendingPathComponent("dev/licour-recompiler/.venv/bin/python"))
        pythonCandidates.append(scriptURL.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent(".venv/bin/python"))
        pythonCandidates.append(URL(fileURLWithPath: "/usr/bin/python3"))

        guard let pythonURL = pythonCandidates.first(where: { fm.isExecutableFile(atPath: $0.path) }) else {
            return nil
        }
        return LiveAOTToolchain(pythonURL: pythonURL, daemonScriptURL: scriptURL)
    }
}

/// Supervises per-bottle `licour-aotd` background compiler daemons and `.licourcache` inspection.
public actor LiveAOTSupervisor {
    public let paths: LicourPaths
    private let toolchainOverride: LiveAOTToolchain?
    private var activeDaemons: [UUID: Process] = [:]

    public init(paths: LicourPaths = LicourPaths(), toolchain: LiveAOTToolchain? = nil) {
        self.paths = paths
        self.toolchainOverride = toolchain
    }

    public nonisolated func resolvedToolchain() -> LiveAOTToolchain? {
        toolchainOverride ?? LiveAOTToolchain.resolve()
    }

    public nonisolated func statusFileURL(for bottleID: UUID) -> URL {
        paths.aotCacheDirectory
            .appendingPathComponent("status", isDirectory: true)
            .appendingPathComponent("\(bottleID.uuidString).json", isDirectory: false)
    }

    /// Pure helper constructing exact CLI arguments for `licour_aotd.py run`.
    public nonisolated func buildDaemonArguments(
        bottle: Bottle,
        engine: InstalledEngine,
        toolchain: LiveAOTToolchain
    ) -> [String] {
        [
            "-B",
            toolchain.daemonScriptURL.path,
            "run",
            "--prefix", bottle.path.path,
            "--wine", engine.wineBinaryURL.path,
            "--cache-dir", paths.aotCacheDirectory.path,
            "--status-file", statusFileURL(for: bottle.id).path,
            "--batch-size", "48",
            "--poll-s", "0.5"
        ]
    }

    /// Starts `licour-aotd` for an ARM64 bottle with Live AOT enabled, if not already running.
    @discardableResult
    public func ensureRunning(for bottle: Bottle, engine: InstalledEngine) -> Bool {
        guard bottle.configuration.liveAOTEnabled,
              engine.effectiveArchitecture == .arm64 else {
            return false
        }
        if let existing = activeDaemons[bottle.id], existing.isRunning {
            return true
        }
        guard let toolchain = resolvedToolchain() else {
            return false
        }

        let fm = FileManager.default
        try? fm.createDirectory(at: paths.aotCacheDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: statusFileURL(for: bottle.id).deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.createDirectory(at: paths.logsDirectory, withIntermediateDirectories: true)

        let logURL = paths.logsDirectory.appendingPathComponent("live-aot-\(bottle.id.uuidString).log", isDirectory: false)
        if !fm.fileExists(atPath: logURL.path) {
            fm.createFile(atPath: logURL.path, contents: nil)
        }
        let logHandle = try? FileHandle(forWritingTo: logURL)
        _ = try? logHandle?.seekToEnd()

        let proc = Process()
        proc.executableURL = toolchain.pythonURL
        proc.arguments = buildDaemonArguments(bottle: bottle, engine: engine, toolchain: toolchain)
        proc.currentDirectoryURL = toolchain.daemonScriptURL.deletingLastPathComponent().deletingLastPathComponent()
        proc.standardOutput = logHandle ?? FileHandle.nullDevice
        proc.standardError = logHandle ?? FileHandle.nullDevice

        let bottleID = bottle.id
        proc.terminationHandler = { [weak self] _ in
            Task {
                await self?.clearDaemon(for: bottleID)
            }
        }

        do {
            try proc.run()
            activeDaemons[bottle.id] = proc
            return true
        } catch {
            return false
        }
    }

    /// Sends SIGTERM to the bottle's daemon so it finishes any pending post-exit compaction and exits cleanly.
    public func stopIfIdle(bottleID: UUID) {
        guard let proc = activeDaemons.removeValue(forKey: bottleID) else { return }
        if proc.isRunning {
            proc.terminate()
        }
    }

    public func stopAll() {
        let all = activeDaemons
        activeDaemons.removeAll()
        for (_, proc) in all where proc.isRunning {
            proc.terminate()
        }
    }

    public func isRunning(for bottleID: UUID) -> Bool {
        activeDaemons[bottleID]?.isRunning ?? false
    }

    private func clearDaemon(for bottleID: UUID) {
        if let proc = activeDaemons[bottleID], !proc.isRunning {
            activeDaemons.removeValue(forKey: bottleID)
        }
    }

    /// Reads the latest `LiveAOTDaemonStatus` snapshot written by `licour-aotd` for `bottleID`.
    public nonisolated func status(for bottleID: UUID) -> LiveAOTDaemonStatus? {
        let url = statusFileURL(for: bottleID)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(LiveAOTDaemonStatus.self, from: data)
    }

    /// Reads all persisted `.licourcache.json` files directly from `paths.aotCacheDirectory`.
    public nonisolated func listCacheEntries() -> [LiveAOTCacheEntry] {
        let fm = FileManager.default
        let dir = paths.aotCacheDirectory
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return []
        }

        struct RawCache: Decodable {
            let module_name: String?
            let pe_sha256: String?
            let compiled_rvas: [String]?
            let quarantined_rvas: [String: String]?
            let base_dll: String?
        }

        var entries: [LiveAOTCacheEntry] = []
        for url in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where url.lastPathComponent.hasSuffix(".licourcache.json") {
            guard let data = try? Data(contentsOf: url),
                  let raw = try? JSONDecoder().decode(RawCache.self, from: data) else {
                continue
            }
            let baseExists = raw.base_dll.map { fm.fileExists(atPath: $0) } ?? false
            entries.append(LiveAOTCacheEntry(
                cacheFile: url.lastPathComponent,
                moduleName: raw.module_name ?? url.lastPathComponent,
                peSHA16: String((raw.pe_sha256 ?? "").prefix(16)),
                compiledFunctions: raw.compiled_rvas?.count ?? 0,
                quarantinedFunctions: raw.quarantined_rvas?.count ?? 0,
                baseDLLExists: baseExists
            ))
        }
        return entries
    }

    /// Clears persisted `.licourcache` artifacts (either for one module name or the entire cache).
    @discardableResult
    public nonisolated func clearCache(module: String? = nil) throws -> Int {
        let fm = FileManager.default
        let dir = paths.aotCacheDirectory
        guard fm.fileExists(atPath: dir.path) else { return 0 }

        var removed = 0
        if let module, !module.isEmpty {
            let want = module.lowercased()
            let items = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            struct MinCache: Decodable {
                let module_name: String?
                let base_dll: String?
            }
            for url in items where url.lastPathComponent.hasSuffix(".licourcache.json") {
                guard let data = try? Data(contentsOf: url),
                      let raw = try? JSONDecoder().decode(MinCache.self, from: data),
                      raw.module_name?.lowercased() == want else {
                    continue
                }
                if let basePath = raw.base_dll, fm.fileExists(atPath: basePath) {
                    try? fm.removeItem(atPath: basePath)
                }
                try fm.removeItem(at: url)
                removed += 1
            }
        } else {
            for sub in ["base", "shards", "obj_cache", "live", "status"] {
                let subURL = dir.appendingPathComponent(sub, isDirectory: true)
                if fm.fileExists(atPath: subURL.path) {
                    try fm.removeItem(at: subURL)
                    removed += 1
                }
            }
            let items = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            for url in items where url.lastPathComponent.hasSuffix(".licourcache.json") {
                try fm.removeItem(at: url)
                removed += 1
            }
        }
        return removed
    }
}
