import Foundation
import AppKit

/// Errors thrown by `SteamIntegrationService`.
public enum SteamIntegrationError: Error, LocalizedError, Sendable {
    case steamNotInstalled(Bottle)
    case noSteamBottleAvailable
    case noEngineAvailable(Bottle)
    case gameNotFound(appID: Int)
    case invalidSteamLibrary(URL)
    case incompleteD3DMetalLayer
    case engineCannotSignIn(bottleName: String, engineVersion: String)

    public var errorDescription: String? {
        switch self {
        case .engineCannotSignIn(let bottleName, let version):
            return "Licour Wine \(version) cannot sign in to Steam. Install Licour Wine 26.3.0-2 or later in Engines, then select it for bottle '\(bottleName)'."
        case .steamNotInstalled(let bottle):
            return "Steam (steam.exe) not found in bottle '\(bottle.name)' at \(bottle.defaultSteamDirectoryURL.path)."
        case .noSteamBottleAvailable:
            return "No accessible bottle with Steam installed was found."
        case .noEngineAvailable(let bottle):
            return "No Wine engine available to run bottle '\(bottle.name)'."
        case .gameNotFound(let appID):
            return "Steam game AppID \(appID) not found in any accessible bottle."
        case .invalidSteamLibrary(let url):
            return "Directory does not look like a Steam library (missing 'steamapps' folder): \(url.path)"
        case .incompleteD3DMetalLayer:
            return "This Steam game recipe requires D3DMetal. The installed layer must contain the D3DMetal framework and the matching Wine DXGI and D3D12 modules; the framework alone is not enough."
        }
    }
}

/// Outcome of routing an incoming `steam://` URL into a Wine Steam bottle.
public struct SteamURLDispatchResult: Sendable {
    public let bottle: Bottle
    public let action: SteamURLAction
    public let launchedArguments: [String]
    public let processInfo: ManagedProcessInfo

    public init(
        bottle: Bottle,
        action: SteamURLAction,
        launchedArguments: [String],
        processInfo: ManagedProcessInfo
    ) {
        self.bottle = bottle
        self.action = action
        self.launchedArguments = launchedArguments
        self.processInfo = processInfo
    }
}

/// Orchestrates Steam client launches, per-AppID game launches, and `steam://` URL dispatch.
public actor SteamIntegrationService {
    public let paths: LicourPaths
    public let engineManager: EngineManager
    public let bottleManager: BottleManager
    public let supervisor: WineProcessSupervisor
    public let libraryScanner: SteamLibraryScanner
    private var preparedDisplays: [String: DisplaySettings] = [:]

    private let backingScale: @MainActor @Sendable () -> Double

    struct DisplaySettings: Equatable {
        let retina: Bool
        let compensate: Bool

        init(_ configuration: BottleConfiguration, backingScale: Double) {
            retina = configuration.retinaMode
            // macOS backing is 1x or 2x, including scaled HiDPI modes. At 1x
            // release only our own override and restore the bottle's prior DPI.
            compensate = retina && configuration.retinaDPICompensation && backingScale == 2
        }
    }

    public init(
        paths: LicourPaths = LicourPaths(),
        engineManager: EngineManager? = nil,
        bottleManager: BottleManager? = nil,
        supervisor: WineProcessSupervisor? = nil,
        libraryScanner: SteamLibraryScanner = SteamLibraryScanner(),
        backingScale: @escaping @MainActor @Sendable () -> Double = {
            Double((NSScreen.main ?? NSScreen.screens.first)?.backingScaleFactor ?? 1)
        }
    ) {
        self.backingScale = backingScale
        self.paths = paths
        self.engineManager = engineManager ?? EngineManager(paths: paths)
        self.bottleManager = bottleManager ?? BottleManager(paths: paths)
        self.supervisor = supervisor ?? WineProcessSupervisor(paths: paths)
        self.libraryScanner = libraryScanner
    }

    public nonisolated func steamExecutableURL(in bottle: Bottle) -> URL {
        bottle.defaultSteamDirectoryURL.appendingPathComponent("steam.exe", isDirectory: false)
    }

    public nonisolated func isSteamInstalled(in bottle: Bottle) -> Bool {
        FileManager.default.fileExists(atPath: steamExecutableURL(in: bottle).path)
    }

    public nonisolated func hasRememberedSteamLogin(in bottle: Bottle) -> Bool {
        let loginUsersURL = bottle.defaultSteamDirectoryURL
            .appendingPathComponent("config/loginusers.vdf", isDirectory: false)
        guard FileManager.default.fileExists(atPath: loginUsersURL.path),
              let content = try? String(contentsOf: loginUsersURL, encoding: .utf8) else {
            return false
        }
        if let parsed = try? VDFParser().parse(content) {
            let usersNode = parsed[caseInsensitive: "users"] ?? parsed
            if let dict = usersNode.dictionaryValue {
                for (_, node) in dict {
                    let remember = node[caseInsensitive: "RememberPassword"]?.stringValue == "1"
                    let recent = node[caseInsensitive: "MostRecent"]?.stringValue == "1"
                    if remember || recent {
                        return true
                    }
                }
            }
        }
        return content.contains("\"RememberPassword\"\t\t\"1\"") || content.contains("\"MostRecent\"\t\t\"1\"")
    }

    public nonisolated func hasActiveSteamRegistryUser(in bottle: Bottle) -> Bool {
        let userRegURL = bottle.path.appendingPathComponent("user.reg", isDirectory: false)
        let data: Data
        do {
            data = try Data(contentsOf: userRegURL)
        } catch {
            return false
        }
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        var inActiveProcessSection = false
        for rawLine in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.hasPrefix("[") {
                if inActiveProcessSection {
                    break
                }
                let lowered = line.lowercased()
                if lowered.hasPrefix("[software\\\\valve\\\\steam\\\\activeprocess]")
                    || lowered.hasPrefix("[software\\valve\\steam\\activeprocess]") {
                    inActiveProcessSection = true
                }
                continue
            }
            if inActiveProcessSection && line.lowercased().hasPrefix("\"activeuser\"=dword:") {
                let hexPart = line.split(separator: ":", maxSplits: 1).last.map(String.init) ?? ""
                let normalized = hexPart.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return !normalized.isEmpty && normalized != "00000000" && normalized != "0"
            }
        }
        return false
    }

    private nonisolated func ensureSteamAppIDFile(appID: Int, in directory: URL) {
        let fileURL = directory.appendingPathComponent("steam_appid.txt", isDirectory: false)
        guard !FileManager.default.fileExists(atPath: fileURL.path) else { return }
        try? "\(appID)\n".write(to: fileURL, atomically: true, encoding: .utf8)
    }

    public func resolveEngine(for bottle: Bottle) async throws -> InstalledEngine {
        let engine = try await engineManager.launchEngine(for: bottle)
        // Steam's CEF helper needs --in-process-gpu for the overlay to render (CrossOver parity).
        _ = try? SteamWebHelperPatch.apply(wineBinaryURL: engine.wineBinaryURL)
        return engine
    }

    /// Every Steam launch path ends in `launchPreparedSteam`; refuse an engine known to hang sign-in.
    private static func requireSteamSignIn(_ engine: InstalledEngine, bottle: Bottle) throws {
        guard !engine.isKnownBrokenLicourWine else {
            throw SteamIntegrationError.engineCannotSignIn(bottleName: bottle.name, engineVersion: engine.version)
        }
    }

    /// Launches `steam.exe` inside `bottle` with configured Steam stability flags and optional recipe overrides.
    @discardableResult
    public func launchSteam(
        in bottle: Bottle,
        engine: InstalledEngine? = nil,
        extraArguments: [String] = [],
        gameRecipe: GameRecipe? = nil,
        useRosetta: Bool = true
    ) async throws -> ManagedProcessInfo {
        guard isSteamInstalled(in: bottle) else {
            throw SteamIntegrationError.steamNotInstalled(bottle)
        }
        if let engine { try Self.requireSteamSignIn(engine, bottle: bottle) }
        _ = try await launchLayer(for: gameRecipe)
        let resolvedEngine: InstalledEngine
        if let engine {
            try bottle.validateEngineArchitecture(engine.effectiveArchitecture)
            resolvedEngine = engine
        } else {
            resolvedEngine = try await resolveEngine(for: bottle)
        }

        let prefix = WineProcessSupervisor.prefixKey(bottle.path)
        return try await supervisor.withIdlePrefixes([bottle]) {
            try await prepareDisplay(bottle: bottle, engine: resolvedEngine, prefix: prefix, useRosetta: useRosetta)
            return try await launchPreparedSteam(in: bottle, engine: resolvedEngine, extraArguments: extraArguments,
                                                 gameRecipe: gameRecipe, useRosetta: useRosetta)
        }
    }

    private func launchPreparedSteam(
        in bottle: Bottle, engine: InstalledEngine, extraArguments: [String],
        gameRecipe: GameRecipe?, useRosetta: Bool
    ) async throws -> ManagedProcessInfo {
        guard isSteamInstalled(in: bottle) else { throw SteamIntegrationError.steamNotInstalled(bottle) }
        try Self.requireSteamSignIn(engine, bottle: bottle)
        let d3dmetalURL = try await launchLayer(for: gameRecipe)
        let steamExe = steamExecutableURL(in: bottle)
        let launchArgs = Self.effectiveSteamLaunchArguments(
            for: bottle,
            engine: engine,
            gameRecipe: gameRecipe,
            extraArguments: extraArguments
        )
        let request = LaunchRequest(
            bottle: bottle,
            engine: engine,
            executable: steamExe.path,
            arguments: launchArgs,
            gameRecipe: gameRecipe,
            workingDirectory: steamExe.deletingLastPathComponent(),
            useRosetta: useRosetta,
            isSteamClient: true,
            d3dmetalLayerURL: d3dmetalURL
        )
        return try await supervisor.withInternalMaintenance(bottle: bottle) {
            try await supervisor.launch(request)
        }
    }

    /// Computes effective Steam launch arguments.
    ///
    /// On ARM64 (MetalSharp-Wine 16.0), `ntdll.so` already injects `chromium_software_drawing`
    /// (`--no-sandbox --in-process-gpu --disable-gpu --use-angle=swiftshader-webgl`) into
    /// `steamwebhelper.exe`. Passing `-cef-disable-gpu` causes Steam to pre-append
    /// `--disable-gpu-compositing --disable-gpu`, which bypasses MetalSharp's `--no-sandbox`
    /// injection and puts `StorageService` into a `0x80000003` / `winedbg` crash loop.
    public static func effectiveSteamLaunchArguments(
        for bottle: Bottle,
        engine: InstalledEngine,
        gameRecipe: GameRecipe? = nil,
        extraArguments: [String] = []
    ) -> [String] {
        var args = (bottle.configuration.steamOptions?.effectiveLaunchArguments ?? []) + extraArguments
        if engine.effectiveArchitecture == .arm64 {
            args.removeAll { $0 == "-cef-disable-gpu" }
        }
        return args
    }

    /// Opens Steam's uninstall confirmation in the game's own bottle. Licour leaves files untouched.
    @discardableResult
    public func uninstallGame(_ game: InstalledGame, useRosetta: Bool = true) async throws -> ManagedProcessInfo {
        guard let bottle = try await bottleManager.bottle(idOrName: game.bottleID.uuidString),
              bottle.path.path == game.bottlePath.path else {
            throw BottleManagerError.bottleNotFound(game.bottleID.uuidString)
        }
        return try await launchSteam(in: bottle, extraArguments: ["steam://uninstall/\(game.manifest.appID)"], useRosetta: useRosetta)
    }

    /// Launches a discovered Steam game, automatically applying its `GameRecipe` and SteamAppId env vars.
    @discardableResult
    public func launchGame(
        _ game: InstalledGame,
        mode: GameLaunchMode = .smartSteamFirst,
        recipeStore: RecipeStore? = nil,
        extraArguments: [String] = [],
        useRosetta: Bool = true
    ) async throws -> ManagedProcessInfo {
        guard let bottle = try await bottleManager.bottle(idOrName: game.bottleID.uuidString) else {
            throw BottleManagerError.bottleNotFound(game.bottleID.uuidString)
        }

        let effectiveRecipe = game.appliedRecipe ?? (try? recipeStore?.gameRecipe(forSteamAppID: game.manifest.appID))
        let d3dmetalURL = try await launchLayer(for: effectiveRecipe)
        let engine = try await resolveEngine(for: bottle)
        let prefix = WineProcessSupervisor.prefixKey(bottle.path)
        return try await supervisor.withIdlePrefixes([bottle]) {
        try await prepareDisplay(bottle: bottle, engine: engine, prefix: prefix, useRosetta: useRosetta) {
            if let effectiveRecipe {
                // A game started by Steam IPC cannot inherit per-launch WINEDLLOVERRIDES.
                // Only persist AppDefaults while preparing a cold prefix.
                await self.persistAppDefaultsOverrides(recipe: effectiveRecipe, game: game, bottle: bottle, engine: engine, useRosetta: useRosetta)
            }
        }
        let steamEnv: [String: String] = [
            "SteamAppId": "\(game.manifest.appID)",
            "SteamGameId": "\(game.manifest.appID)"
        ]
        switch mode {
        case .smartSteamFirst:
            let running = await supervisor.runningProcesses(forBottle: bottle.id)
            let steamWarm = running.contains {
                $0.isSteamClient && Date().timeIntervalSince($0.startedAt) >= 8
            }
            let steamReady = steamWarm
                && hasRememberedSteamLogin(in: bottle)
                && hasActiveSteamRegistryUser(in: bottle)

            if steamReady, let exeURL = GameLibraryService().resolvePrimaryExecutable(for: game) {
                ensureSteamAppIDFile(appID: game.manifest.appID, in: exeURL.deletingLastPathComponent())
                return try await launchDirectGameExecutable(
                    exeURL, bottle: bottle, engine: engine, effectiveRecipe: effectiveRecipe,
                    extraArguments: extraArguments, useRosetta: useRosetta, steamEnv: steamEnv,
                    d3dmetalURL: d3dmetalURL
                )
            }

            let steamArgs = ["-applaunch", "\(game.manifest.appID)"]
                + (effectiveRecipe?.launchArguments ?? [])
                + extraArguments
            return try await launchPreparedSteam(
                in: bottle,
                engine: engine,
                extraArguments: steamArgs,
                gameRecipe: effectiveRecipe,
                useRosetta: useRosetta
            )

        case .directExecutablePreferred:
            if let exeURL = GameLibraryService().resolvePrimaryExecutable(for: game) {
                ensureSteamAppIDFile(appID: game.manifest.appID, in: exeURL.deletingLastPathComponent())
                let running = await supervisor.runningProcesses(forBottle: bottle.id)
                if !running.contains(where: { $0.isSteamClient }) && isSteamInstalled(in: bottle) {
                    _ = try? await launchPreparedSteam(
                        in: bottle,
                        engine: engine,
                        extraArguments: ["-silent"],
                        gameRecipe: effectiveRecipe,
                        useRosetta: useRosetta
                    )
                }

                return try await launchDirectGameExecutable(
                    exeURL, bottle: bottle, engine: engine, effectiveRecipe: effectiveRecipe,
                    extraArguments: extraArguments, useRosetta: useRosetta, steamEnv: steamEnv,
                    d3dmetalURL: d3dmetalURL
                )
            }

            let steamArgs = ["-applaunch", "\(game.manifest.appID)"]
                + (effectiveRecipe?.launchArguments ?? [])
                + extraArguments
            return try await launchPreparedSteam(
                in: bottle,
                engine: engine,
                extraArguments: steamArgs,
                gameRecipe: effectiveRecipe,
                useRosetta: useRosetta
            )

        case .viaSteamClient:
            let steamArgs = ["-applaunch", "\(game.manifest.appID)"]
                + (effectiveRecipe?.launchArguments ?? [])
                + extraArguments
            return try await launchPreparedSteam(
                in: bottle,
                engine: engine,
                extraArguments: steamArgs,
                gameRecipe: effectiveRecipe,
                useRosetta: useRosetta
            )
        }
        }
    }

    private func launchDirectGameExecutable(
        _ exeURL: URL,
        bottle: Bottle,
        engine: InstalledEngine,
        effectiveRecipe: GameRecipe?,
        extraArguments: [String],
        useRosetta: Bool,
        steamEnv: [String: String],
        d3dmetalURL: URL?
    ) async throws -> ManagedProcessInfo {
        let request = LaunchRequest(
            bottle: bottle,
            engine: engine,
            executable: exeURL.path,
            arguments: (effectiveRecipe?.launchArguments ?? []) + extraArguments,
            gameRecipe: effectiveRecipe,
            workingDirectory: exeURL.deletingLastPathComponent(),
            useRosetta: useRosetta,
            isSteamClient: false,
            extraEnvironment: steamEnv,
            d3dmetalLayerURL: d3dmetalURL
        )
        return try await supervisor.withInternalMaintenance(bottle: bottle) {
            try await supervisor.launch(request)
        }
    }

    public func withIdleBottles<T: Sendable>(
        _ source: Bottle, _ target: Bottle, requireSteam: Bool = true,
        operation: @Sendable () async throws -> T
    ) async throws -> T {
        // Reserve before the first suspension; unwind the source even if the target is busy.
        return try await supervisor.withIdlePrefixes([source, target]) {
            try await ensureIdle([source, target], requireSteam: requireSteam)
            try Task.checkCancellation()
            return try await operation()
        }
    }

    /// Single-bottle variant of `withIdleBottles`: fails closed while Steam or a game may be running.
    public func withIdleBottle<T: Sendable>(
        _ bottle: Bottle, operation: @Sendable () async throws -> T
    ) async throws -> T {
        return try await supervisor.withIdlePrefixes([bottle]) {
            try await ensureIdle([bottle])
            try Task.checkCancellation()
            return try await operation()
        }
    }

    /// Steam library shared by all bottles in `.shared` mode.
    public nonisolated var sharedSteamLibraryURL: URL { paths.sharedSteamLibraryDirectory }

    /// Registers (`.shared`) or unregisters (`.isolated`) the Licour shared Steam library in `bottle`.
    /// Never moves or deletes game files; idempotent; refuses while the bottle is in use.
    public func applyGameStorage(_ mode: GameStorageMode, to bottle: Bottle) async throws {
        let shared = sharedSteamLibraryURL
        let vdf = bottle.defaultSteamDirectoryURL
            .appendingPathComponent("steamapps", isDirectory: true)
            .appendingPathComponent("libraryfolders.vdf", isDirectory: false)
        try await withIdleBottle(bottle) {
            let fm = FileManager.default
            let current = fm.fileExists(atPath: vdf.path) ? try String(contentsOf: vdf, encoding: .utf8) : nil
            let updated: String?
            switch mode {
            case .shared:
                try fm.createDirectory(at: shared.appendingPathComponent("steamapps", isDirectory: true),
                                       withIntermediateDirectories: true)
                updated = try LibraryFoldersEditor.adding(shared, label: "Licour Shared", to: current, bottleURL: bottle.path)
            case .isolated:
                updated = try current.flatMap { try LibraryFoldersEditor.removing(shared, from: $0, bottleURL: bottle.path) }
            }
            if let updated { try LibraryFoldersEditor.write(updated, to: vdf) }
        }
    }

    private func ensureIdle(_ bottles: [Bottle], requireSteam: Bool = true) async throws {
        let statuses = try await bottleManager.listBottleStatuses()
        for bottle in bottles {
            guard let status = statuses.first(where: { $0.bottle.id == bottle.id }),
                  status.isAccessibleOnDisk, status.bottle.path == bottle.path,
                  status.bottle.configuration == bottle.configuration else {
                throw BottleManagerError.bottleNotFound(bottle.id.uuidString)
            }
            if requireSteam {
                guard isSteamInstalled(in: bottle) else { throw SteamIntegrationError.steamNotInstalled(bottle) }
            }
            // Do not patch the engine or silently substitute a missing pinned engine.
            let engine = try await engineManager.launchEngine(for: bottle)
            guard engine.effectiveArchitecture == bottle.configuration.effectiveEngineArchitecture,
                  FileManager.default.isExecutableFile(atPath: engine.wineBinaryURL.path) else {
                throw SteamIntegrationError.noEngineAvailable(bottle)
            }
            let registry = RetinaRegistry(bottle: bottle, engine: engine, supervisor: supervisor, useRosetta: false)
            guard await supervisor.runningProcesses(forBottle: bottle.id).isEmpty,
                  try await supervisor.withInternalMaintenance(bottle: bottle, operation: { try await registry.waitForIdle(seconds: 6) }) else {
                throw BottleManagerError.bottleBusy(bottle.path)
            }
        }
    }

    private func prepareDisplay(
        bottle: Bottle, engine: InstalledEngine, prefix: String, useRosetta: Bool,
        coldRegistryWork: () async -> Void = {}
    ) async throws {
        let display = DisplaySettings(bottle.configuration, backingScale: await backingScale())
        let registry = RetinaRegistry(bottle: bottle, engine: engine, supervisor: supervisor, useRosetta: useRosetta)
        let managed = await supervisor.runningProcesses(forBottle: bottle.id)
        // Wine normally keeps an idle server alive for three seconds (e.g. after provisioning).
        let idle = managed.isEmpty
            ? try await supervisor.withInternalMaintenance(bottle: bottle, operation: { try await registry.waitForIdle(seconds: 4) }) : false
        if !idle {
            guard preparedDisplays[prefix] == display else { throw RetinaScaleError.restartSession }
            return
        }
        preparedDisplays.removeValue(forKey: prefix)
        let scale = RetinaScale(snapshotURL: bottle.path.appendingPathComponent(".licour-retina-dpi-\(bottle.id.uuidString).json"))
        try await supervisor.withInternalMaintenance(bottle: bottle) { () async throws -> Void in
            try await scale.prepare(enabled: display.compensate, read: registry.readDPI, apply: registry.applyDPI)
        }
        await coldRegistryWork()
        try await supervisor.withInternalMaintenance(bottle: bottle) { () async throws -> Void in
            try await registry.write(RetinaMode.regArguments(enabled: display.retina))
        }
        // The helpers briefly start Wine. Let that session exit naturally before launching Steam.
        guard try await registry.waitForIdle(seconds: 8) else { throw RetinaScaleError.restartSession }
        preparedDisplays[prefix] = display
    }

    private func launchLayer(for recipe: GameRecipe?) async throws -> URL? {
        let layer = await engineManager.installedD3DMetalURL()
        guard recipe?.graphicsBackend == .d3dmetal else { return layer }

        // Reject known-incomplete imports. File presence does not prove module loading or engine compatibility.
        guard let layer, EngineManager.hasD3DMetalPayload(at: layer) else {
            throw SteamIntegrationError.incompleteD3DMetalLayer
        }
        return layer
    }

    /// Writes a game recipe's DLL overrides to `HKCU\Software\Wine\AppDefaults\<exe>\DllOverrides`.
    ///
    /// Best effort: failures are ignored so a registry problem never blocks a launch.
    private func persistAppDefaultsOverrides(
        recipe: GameRecipe,
        game: InstalledGame,
        bottle: Bottle,
        engine: InstalledEngine,
        useRosetta: Bool
    ) async {
        guard !recipe.dllOverrides.isEmpty else { return }
        let exeName: String
        if let relative = recipe.executableRelativePath, !relative.isEmpty {
            exeName = (relative.replacingOccurrences(of: "\\", with: "/") as NSString).lastPathComponent
        } else if let exeURL = GameLibraryService().resolvePrimaryExecutable(for: game) {
            exeName = exeURL.lastPathComponent
        } else {
            return
        }
        let key = "HKCU\\Software\\Wine\\AppDefaults\\\(exeName)\\DllOverrides"
        for (dll, mode) in recipe.dllOverrides.sorted(by: { $0.key < $1.key }) {
            // In the registry, an empty string means "disabled".
            let value = mode == .disabled ? "" : mode.wineToken
            _ = try? await supervisor.launchAndWait(
                LaunchRequest(
                    bottle: bottle,
                    engine: engine,
                    executable: "reg",
                    arguments: ["add", key, "/v", dll, "/t", "REG_SZ", "/d", value, "/f"],
                    useRosetta: useRosetta
                ),
                timeoutSeconds: 60
            )
        }
    }

    /// Parses and dispatches an incoming `steam://` URL to the best-matching Steam bottle.
    @discardableResult
    public func dispatchSteamURL(
        _ url: URL,
        preferredBottleID: UUID? = nil,
        recipeStore: RecipeStore? = nil,
        useRosetta: Bool = true
    ) async throws -> SteamURLDispatchResult {
        let action = try SteamURLRouter.parse(url)
        let steamArgs = SteamURLRouter.steamLaunchArguments(for: action, originalURL: url)

        let targetAppID: Int?
        switch action {
        case .joinLobby(let appID, _, _), .runGame(let appID):
            targetAppID = appID
        case .connect, .openFriends, .raw:
            targetAppID = nil
        }

        let statuses = try await bottleManager.listBottleStatuses()
        let accessibleSteamBottles = statuses
            .filter { $0.isAccessibleOnDisk && isSteamInstalled(in: $0.bottle) }
            .map(\.bottle)

        let selectedBottle: Bottle?
        if let preferredBottleID {
            selectedBottle = accessibleSteamBottles.first { $0.id == preferredBottleID }
        } else if let targetAppID {
            var matched: Bottle?
            for candidate in accessibleSteamBottles {
                let manifests = (try? libraryScanner.scanInstalledGames(inBottle: candidate.path)) ?? []
                if manifests.contains(where: { $0.appID == targetAppID }) {
                    matched = candidate
                    break
                }
            }
            selectedBottle = matched ?? accessibleSteamBottles.first
        } else {
            selectedBottle = accessibleSteamBottles.first
        }

        guard let targetBottle = selectedBottle else {
            throw SteamIntegrationError.noSteamBottleAvailable
        }

        let gameRecipe = targetAppID.flatMap { try? recipeStore?.gameRecipe(forSteamAppID: $0) }
        let processInfo = try await launchSteam(
            in: targetBottle,
            extraArguments: steamArgs,
            gameRecipe: gameRecipe,
            useRosetta: useRosetta
        )

        return SteamURLDispatchResult(
            bottle: targetBottle,
            action: action,
            launchedArguments: steamArgs,
            processInfo: processInfo
        )
    }

    /// Non-destructively registers an external Windows Steam library (e.g., Sikarugir or external SSD)
    /// into `libraryfolders.vdf` of `bottle` using a `Z:` Windows path.
    public nonisolated func linkExternalSteamLibrary(_ externalSteamRootURL: URL, in bottle: Bottle) throws {
        let fm = FileManager.default
        let resolvedExternal = externalSteamRootURL.standardizedFileURL
        let externalSteamapps = resolvedExternal.appendingPathComponent("steamapps", isDirectory: true)
        guard fm.fileExists(atPath: externalSteamapps.path) else {
            throw SteamIntegrationError.invalidSteamLibrary(resolvedExternal)
        }

        let libraryVDF = bottle.defaultSteamDirectoryURL
            .appendingPathComponent("steamapps", isDirectory: true)
            .appendingPathComponent("libraryfolders.vdf", isDirectory: false)
        let current = fm.fileExists(atPath: libraryVDF.path) ? try String(contentsOf: libraryVDF, encoding: .utf8) : nil
        if let updated = try LibraryFoldersEditor.adding(resolvedExternal, label: "Licour Linked", to: current, bottleURL: bottle.path) {
            try LibraryFoldersEditor.write(updated, to: libraryVDF)
        }
    }
}