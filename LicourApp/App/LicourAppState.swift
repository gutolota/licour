import AppKit
import Foundation
import LicourCore
import Observation
import UniformTypeIdentifiers

private extension WineProcessSupervisor {
    // Keep the final managed-process check and launch in one actor turn.
    func launchIfIdle(_ request: LaunchRequest) throws -> ManagedProcessInfo {
        guard runningProcesses(forBottle: request.bottle.id).isEmpty else {
            throw BottleManagerError.bottleBusy(request.bottle.path)
        }
        return try launch(request)
    }
}

public enum SidebarSection: String, CaseIterable, Identifiable, Sendable {
    case library = "Library"
    case bottles = "Bottles"
    case storage = "Storage"
    case engines = "Engines"
    case diagnostics = "Diagnostics"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .library: return "square.grid.2x2"
        case .bottles: return "cylinder.split.1x2"
        case .storage: return "internaldrive"
        case .engines: return "cpu"
        case .diagnostics: return "stethoscope"
        }
    }
}

@MainActor
@Observable
public final class LicourAppState {
    struct HelpSession {
        let id = UUID()
        let name: String
        let game: Bool
        var request: LaunchRequest?
        var key: CompatibilityStore.Key?
        var cycle = Compatibility.Cycle()
        var saved: Compatibility.Action?
        var applied: Compatibility.Action?
        var suggestion: Compatibility.Action?
        var signal: Compatibility.Signal = .unknown
        var waiting = true
        var checking = false
        var confirmed = false
        var observed = false
        var message = String(localized: "Preparing launch…")
    }

    private(set) var helpSession: HelpSession?
    @ObservationIgnored private var observationTask: Task<Void, Never>?

    private func beginHelp(_ name: String, game: Bool) -> UUID {
        observationTask?.cancel()
        let session = HelpSession(name: name, game: game)
        helpSession = session
        return session.id
    }

    func cancelHelp(_ id: UUID) {
        guard helpSession?.id == id else { return }
        observationTask?.cancel()
        helpSession?.cycle.cancel()
        helpSession = nil
    }

    private func helpFailed(_ error: Error, id: UUID) {
        guard helpSession?.id == id else { return }
        lastError = error.localizedDescription.forDisplay
        helpSession?.message = error.localizedDescription.forDisplay
        helpSession?.waiting = false
        helpSession?.checking = false
        helpSession?.suggestion = nil
        helpSession?.applied = nil
        helpSession?.observed = false
    }

    // Resolve without the Steam-specific binary patch.
    private func standaloneEngine(_ bottle: Bottle) async throws -> InstalledEngine {
        try await engineManager.launchEngine(for: bottle)
    }

    private func executableKey(_ request: LaunchRequest) async throws -> CompatibilityStore.Key {
        try await Task.detached(priority: .utility) {
            try CompatibilityStore.key(executable: URL(fileURLWithPath: request.executable),
                engineVersion: request.engine.version, bottleID: request.bottle.id)
        }.value
    }

    private func reserve(_ signal: Compatibility.Signal, in session: inout HelpSession) -> Compatibility.Action? {
        guard let request = session.request else { return nil }
        let environment = supervisor.buildEnvironment(for: request)
        return session.cycle.retry(signal, previousEnded: true, consent: true,
            dxmt: supervisor.dxmtAvailability(for: request),
            syncEnabled: environment["WINEMSYNC"] == "1" || environment["WINEESYNC"] == "1")
    }

    private func observeLaunch(_ process: ManagedProcessInfo, id: UUID) {
        helpSession?.message = String(localized: "Watching the launch for up to 30 seconds…")
        observationTask = Task { [weak self, supervisor] in
            var observation = LaunchObservation(process: process)
            while !Task.isCancelled {
                let result = await supervisor.observe(observation)
                guard !Task.isCancelled, var session = self?.helpSession, session.id == id else { return }
                observation = result.observation
                if result.status == .waiting {
                    try? await Task.sleep(for: .milliseconds(500))
                    continue
                }
                session.waiting = false
                session.observed = true
                session.signal = observation.signal
                session.message = result.status == .ask ? String(localized: "Did it work?")
                    : String(localized: "The observed process exited with an error.")
                // Preview on a copy. Only the user's retry reserves a real attempt.
                var preview = session
                session.suggestion = self?.reserve(session.signal, in: &preview)
                self?.helpSession = session
                return
            }
        }
    }

    func rejectHelp(_ id: UUID) {
        guard helpSession?.id == id else { return }
        helpSession?.observed = false
        helpSession?.message = String(localized: "No safe retry available. Review the logs below. No changes saved.")
    }

    func confirmHelp(_ id: UUID) {
        guard let session = helpSession, session.id == id, !session.waiting, !session.checking,
              session.observed, !session.confirmed else { return }
        do {
            if let action = session.applied, let key = session.key {
                try CompatibilityStore(paths: paths).save(action, for: key, confirmed: true)
                helpSession?.saved = action
            }
            helpSession?.confirmed = true
            helpSession?.suggestion = nil
            helpSession?.message = String(localized: "Confirmed by you.")
        } catch { lastError = error.localizedDescription.forDisplay }
    }

    func forgetHelp(_ id: UUID) {
        guard let session = helpSession, session.id == id, !session.checking, let key = session.key else { return }
        do {
            try CompatibilityStore(paths: paths).forget(key)
            helpSession?.saved = nil
        } catch { lastError = error.localizedDescription.forDisplay }
    }

    // A launcher may have left untracked children. Wait only on the prefix lock;
    // terminate only our own waiter on timeout, never the server or the app.
    private func prefixIdle(_ request: LaunchRequest, id: UUID) async throws -> Bool {
        guard let server = request.engine.wineserverBinaryURL,
              await supervisor.runningProcesses(forBottle: request.bottle.id).isEmpty,
              helpSession?.id == id else { return false }
        let waiter = Process()
        waiter.executableURL = server
        waiter.arguments = ["-w"]
        let environment = supervisor.buildEnvironment(for: request)
        guard environment["WINEPREFIX"] == request.bottle.path.path else { return false }
        waiter.environment = environment
        waiter.currentDirectoryURL = request.bottle.path
        waiter.standardOutput = FileHandle.nullDevice
        waiter.standardError = FileHandle.nullDevice
        try waiter.run()
        defer { if waiter.isRunning { waiter.terminate() } }
        let deadline = ContinuousClock.now.advanced(by: .seconds(5))
        while waiter.isRunning {
            guard helpSession?.id == id, ContinuousClock.now < deadline else { return false }
            try await Task.sleep(for: .milliseconds(100))
        }
        return waiter.terminationStatus == 0
    }

    func retryHelp(_ id: UUID) async {
        guard var session = helpSession, session.id == id, !session.waiting, !session.checking,
              let base = session.request, let suggestion = session.suggestion else { return }
        helpSession?.checking = true
        defer { if helpSession?.id == id { helpSession?.checking = false } }
        do {
            guard try await executableKey(base) == session.key,
                  try await bottleManager.bottle(idOrName: base.bottle.id.uuidString) == base.bottle,
                  try await standaloneEngine(base.bottle) == base.engine else {
                if helpSession?.id == id { cancelHelp(id); lastError = String(localized: "Launch settings changed. Select the file again.") }
                return
            }
            let idle = try await prefixIdle(base, id: id)
            guard helpSession?.id == id, !Task.isCancelled else { return }
            guard idle else {
                helpSession?.message = String(localized: "Cannot verify that the bottle is idle. Close its apps before retrying.")
                return
            }
            let signal = session.signal
            guard let action = reserve(signal, in: &session), action == suggestion,
                  let request = base.applying(action) else {
                helpSession?.suggestion = nil
                return
            }
            session.waiting = true
            session.suggestion = nil
            session.applied = action
            session.signal = .unknown
            helpSession = session
            let process = try await supervisor.launchIfIdle(request)
            guard helpSession?.id == id else { return }
            lastError = nil
            observeLaunch(process, id: id)
        } catch { helpFailed(error, id: id) }
    }

    // Navigation & feedback
    public var selectedSection: SidebarSection = .library
    public var statusMessage: String?
    public var lastError: String?
    public var busyMessage: String?

    public var isBusy: Bool { busyMessage != nil }

    // Core data
    public var doctorReport: DoctorReport?
    public var bottleRecipes: [BottleRecipe] = []
    public var gameRecipes: [GameRecipe] = []
    public var catalogEntries: [EngineCatalogEntry] = []
    public var installedEngines: [InstalledEngine] = []
    public var detectedEngines: [InstalledEngine] = []
    public var d3dmetalPath: URL?
    /// Licour's own x86_64 Wine runtime (scripts/build-runtime.sh), if imported.
    public var wineRuntime: InstalledRuntime?
    public var bottleStatuses: [BottleStatus] = []
    public var installedGames: [InstalledGame] = []
    public var runningProcesses: [ManagedProcessInfo] = []
    public var recentLogs: [ProcessLogEntry] = []
    public var incomingSteamURLs: [String] = []
    public var recipesDirectoryPath: String?
    public var liveAOTStatusByBottle: [UUID: LiveAOTDaemonStatus] = [:]
    public var liveAOTCacheEntries: [LiveAOTCacheEntry] = []
    public var liveAOTToolchainAvailable: Bool = false
    public var staticV3ToolchainPath: String?
    public var staticV3StatusMessage: String?
    public var isStaticV3Busy: Bool = false
    public var localCommunityProfiles: [CommunityAOTProfile] = []
    /// Community AOT telemetry defaults to strictly disabled (no network traffic).
    public let communityTelemetryConfig = CommunityTelemetryConfiguration(uploadEnabled: false, endpointURL: nil)

    // Library state
    let gameLaunchGate = BottleLaunchGate()
    public var librarySearchQuery: String = ""
    public var manualSteamURLText: String = ""
    /// Where Steam games are installed. Switching never moves or deletes installed games.
    var gameStorageMode: GameStorageMode = GameStorageMode(
        rawValue: UserDefaults.standard.string(forKey: "gameStorageMode") ?? ""
    ) ?? .shared {
        didSet {
            guard gameStorageMode != oldValue else { return }
            UserDefaults.standard.set(gameStorageMode.rawValue, forKey: "gameStorageMode")
            applyGameStorageToSteamBottles()
        }
    }
    /// Per-bottle status for bottles that could not be updated yet (Steam or a game running).
    var gameStoragePending: [UUID: String] = [:]
    var gameStorageTask: Task<Void, Never>?

    /// Applies the current mode to every accessible bottle with Steam (or just `only`).
    @discardableResult
    func applyGameStorageToSteamBottles(only: [Bottle]? = nil) -> Task<Void, Never> {
        let mode = gameStorageMode
        let bottles = only ?? bottleStatuses.filter(\.isAccessibleOnDisk).map(\.bottle)
            .filter { steamService.isSteamInstalled(in: $0) }
        let previous = gameStorageTask
        let task = Task {
            await previous?.value
            for bottle in bottles {
                do {
                    try await steamService.applyGameStorage(mode, to: bottle)
                    gameStoragePending[bottle.id] = nil
                } catch BottleManagerError.bottleBusy {
                    gameStoragePending[bottle.id] = "Quit Steam in \(bottle.name) to apply."
                } catch {
                    gameStoragePending[bottle.id] = "\(bottle.name): \(error.localizedDescription)"
                }
            }
            await refreshRuntimeState()
        }
        gameStorageTask = task
        return task
    }
    var preparationGameID: String?
    var preparationTarget: UUID?
    var preparationStatus: String?
    var preparationTask: Task<Void, Never>?

    var preparationSources: [InstalledGame] {
        installedGames.filter { game in
            game.manifest.stateFlags == 4 && bottleStatuses.contains { status in
                status.isAccessibleOnDisk && status.bottle.id == game.bottleID &&
                game.manifest.libraryPath.standardizedFileURL.path == status.bottle.defaultSteamDirectoryURL.standardizedFileURL.path
            }
        }
    }

    var preparationTargets: [Bottle] {
        guard let game = preparationSources.first(where: { $0.id == preparationGameID }) else { return [] }
        return bottleStatuses.filter { status in
            status.isAccessibleOnDisk && status.bottle.id != game.bottleID &&
            steamService.isSteamInstalled(in: status.bottle) &&
            !installedGames.contains { $0.bottleID == status.bottle.id && $0.manifest.appID == game.manifest.appID }
        }.map(\.bottle)
    }

    func startPreparation() {
        guard preparationTask == nil, !isBusy, !isProvisioningSteam,
              let game = preparationSources.first(where: { $0.id == preparationGameID }),
              let id = UInt32(exactly: game.manifest.appID), id > 0,
              let source = bottleStatuses.first(where: { $0.bottle.id == game.bottleID })?.bottle,
              let target = preparationTargets.first(where: { $0.id == preparationTarget }) else {
            preparationStatus = "Choose a complete game and a different, available Steam bottle."
            return
        }
        let job = GamePreparation(appID: id, apps: source.defaultSteamDirectoryURL.appending(path: "steamapps"), drive: target.driveCURL)
        preparationStatus = "Checking both bottles and preparing files…"
        preparationTask = Task {
            defer { preparationTask = nil }
            do {
                try Task.checkCancellation()
                _ = try await steamService.withIdleBottles(source, target) {
                    try await job.seedInstalledGame()
                }
                preparationStatus = "Files prepared. Open Steam in \(target.name), choose Install for \(game.manifest.name) and verify the existing files. Refresh Library when finished."
            } catch is CancellationError {
                preparationStatus = "Preparation stopped. Check the destination before retrying."
            } catch GamePreparation.Failure.clone {
                preparationStatus = "\(GamePreparation.Failure.clone.localizedDescription) Otherwise open Steam in \(target.name) and install \(game.manifest.name) normally."
            } catch { preparationStatus = error.localizedDescription }
        }
    }
    public var isProvisioningSteam: Bool = false
    public var steamProvisioningStatus: String?
    public private(set) var pendingAppShortcuts: Set<String> = []
    @ObservationIgnored private var incomingURLRouter = IncomingURLRouter()

    // Bottles creation & inspector state
    var steamImportFolder: URL?
    var steamImportName = ""
    var steamImportEngineID = ""
    var steamImportSuggestion: String?

    func chooseSteamBottle() {
        guard let folder = pickDirectory(prompt: "Select Wine Prefix") else { return }
        let engine = SteamBottleEngineDetection.suggestedEngine(at: folder, among: installedEngines)
        steamImportFolder = folder
        steamImportName = folder.lastPathComponent
        steamImportEngineID = engine?.id ?? ""
        steamImportSuggestion = engine?.id
    }

    func confirmSteamImport() async {
        guard !isBusy, let folder = steamImportFolder,
              let engine = installedEngines.first(where: { $0.id == steamImportEngineID }) else { return }
        busyMessage = "Importing Steam bottle…"
        defer { busyMessage = nil }
        do {
            let imported = try await bottleManager.importSteamBottle(at: folder,
                name: steamImportName.trimmingCharacters(in: .whitespacesAndNewlines), engine: engine)
            steamImportFolder = nil
            selectedBottleID = imported.id
            lastError = nil
            await refreshRuntimeState()
            librarySearchQuery = ""
            selectedSection = .library
        } catch { lastError = error.localizedDescription.forDisplay }
    }

    public var newBottleName: String = ""
    public var selectedRecipeID: String = "steam"
    public var selectedCreateEngineID: String = ""
    public var selectedSeedBottleID: UUID?
    public var customBottleDirectory: URL?
    public var initializePrefixOnCreate: Bool = true
    public var selectedBottleID: UUID?
    var bottlePendingTrash: Bottle?
    var showTrashConfirmation = false

    // Storage state
    var bottleSizes: [UUID: Int64] = [:]
    var cacheSizes: [CleanupCache: Int64] = [:]
    var cacheScanErrors: [CleanupCache: String] = [:]
    var isScanningStorage = false

    // Engines state
    public var selectedDXMTTargetEngineID: String = ""
    public var importEngineName: String = "WineCX Custom"
    public var importEngineVersion: String = "custom"
    public var importEngineKind: EngineKind = .wineCX

    // Diagnostics state
    public var logFilterBottleID: UUID?
    public var logFilterStream: LogStreamKind?
    public var logSearchQuery: String = ""

    public let paths: LicourPaths
    public let engineManager: EngineManager
    public let bottleManager: BottleManager
    public let supervisor: WineProcessSupervisor
    public let recipeEngine: RecipeEngine
    public let gameLibraryService: GameLibraryService
    public let steamService: SteamIntegrationService

    public init(paths: LicourPaths = LicourPaths()) {
        self.paths = paths
        let engineMgr = EngineManager(paths: paths)
        let bottleMgr = BottleManager(paths: paths)
        let procSupervisor = WineProcessSupervisor(paths: paths)
        self.engineManager = engineMgr
        self.bottleManager = bottleMgr
        self.supervisor = procSupervisor
        self.recipeEngine = RecipeEngine(paths: paths, bottleManager: bottleMgr, supervisor: procSupervisor)
        self.gameLibraryService = GameLibraryService()
        self.steamService = SteamIntegrationService(
            paths: paths,
            engineManager: engineMgr,
            bottleManager: bottleMgr,
            supervisor: procSupervisor
        )

        refreshDiagnostics()
        loadRecipes()
        Task { [weak self] in
            await self?.refreshRuntimeState()
            await self?.startLogStreaming()
        }
    }

    // MARK: - Computed Filters

    public var filteredGames: [InstalledGame] {
        let query = librarySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let games = GameLibraryService.uniqueByInstallation(installedGames)
        guard !query.isEmpty else { return games }
        return games.filter {
            $0.manifest.name.localizedCaseInsensitiveContains(query)
                || String($0.manifest.appID).contains(query)
                || $0.bottleName.localizedCaseInsensitiveContains(query)
        }
    }

    public var filteredGameRecipes: [GameRecipe] {
        let query = librarySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return gameRecipes }
        return gameRecipes.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || ($0.steamAppID.map(String.init)?.contains(query) ?? false)
        }
    }

    public var filteredBottleRecipes: [BottleRecipe] {
        let query = librarySearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return bottleRecipes }
        return bottleRecipes.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    public var selectedBottleStatus: BottleStatus? {
        if let selectedBottleID,
           let found = bottleStatuses.first(where: { $0.bottle.id == selectedBottleID }) {
            return found
        }
        return bottleStatuses.first
    }

    public var filteredLogs: [ProcessLogEntry] {
        let query = logSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return recentLogs.filter { entry in
            if let bottleID = logFilterBottleID, entry.bottleID != bottleID {
                return false
            }
            if let stream = logFilterStream, entry.stream != stream {
                return false
            }
            if !query.isEmpty {
                return entry.message.localizedCaseInsensitiveContains(query)
                    || entry.executableName.localizedCaseInsensitiveContains(query)
            }
            return true
        }
    }

    // MARK: - Refresh & Log Streaming

    public func refreshDiagnostics() {
        doctorReport = SystemDoctor().run(engines: installedEngines, paths: engineManager.paths)
    }

    public func loadRecipes() {
        guard let dir = RecipeStore.defaultRecipesDirectory() else {
            recipesDirectoryPath = nil
            lastError = String(localized: "Couldn’t locate the Recipes/ directory automatically.")
            return
        }
        recipesDirectoryPath = dir.path
        let store = RecipeStore(recipesDirectory: dir)
        do {
            bottleRecipes = try store.loadBottleRecipes()
            gameRecipes = try store.loadGameRecipes()
            let catalog = try EngineCatalogStore(recipesDirectory: dir).loadCatalog()
            catalogEntries = catalog.entries
            lastError = nil
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func refreshRuntimeState() async {
        do {
            wineRuntime = await engineManager.installedRuntime()
            installedEngines = try await engineManager.listEngines()
            detectedEngines = await engineManager.detectLocalEngines()
            d3dmetalPath = await engineManager.installedD3DMetalURL()
            bottleStatuses = try await bottleManager.listBottleStatuses()

            // arm64 engines are opt-in: never preselected.
            if selectedCreateEngineID.isEmpty,
               let preferredEngine = InstalledEngine.preferredForNewBottle(in: installedEngines) {
                selectedCreateEngineID = preferredEngine.id
            }
            if selectedDXMTTargetEngineID.isEmpty,
               let preferredDXMTEngine = InstalledEngine.preferredForNewBottle(in: installedEngines) {
                selectedDXMTTargetEngineID = preferredDXMTEngine.id
            }
            if selectedBottleID == nil || !bottleStatuses.contains(where: { $0.bottle.id == selectedBottleID }) {
                selectedBottleID = bottleStatuses.first?.bottle.id
            }
            if selectedSeedBottleID == nil {
                selectedSeedBottleID = bottleStatuses.first(where: {
                    $0.isAccessibleOnDisk && steamService.isSteamInstalled(in: $0.bottle)
                })?.bottle.id
            }

            let store = currentRecipeStore()
            installedGames = try await gameLibraryService.scanAllGames(bottleManager: bottleManager, recipeStore: store)
            runningProcesses = await supervisor.runningProcesses()
            recentLogs = await supervisor.recentLogs(limit: 500)
            refreshLiveAOTState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func refreshLiveAOTState() {
        let aot = supervisor.liveAOTSupervisor
        liveAOTToolchainAvailable = aot.resolvedToolchain() != nil
        staticV3ToolchainPath = StaticV3Service.shared.findARM64ECClang()?.path
        liveAOTCacheEntries = aot.listCacheEntries()
        localCommunityProfiles = CommunityAOTProfileService(
            paths: paths,
            configuration: communityTelemetryConfig
        ).listLocalProfiles()
        var byBottle: [UUID: LiveAOTDaemonStatus] = [:]
        for status in bottleStatuses {
            if let st = aot.status(for: status.bottle.id) {
                byBottle[status.bottle.id] = st
            }
        }
        liveAOTStatusByBottle = byBottle
    }

    public func installStaticV3Toolchain() async {
        guard !isStaticV3Busy else { return }
        isStaticV3Busy = true
        staticV3StatusMessage = "Downloading llvm-mingw ARM64EC toolchain from GitHub…"
        defer { isStaticV3Busy = false }
        do {
            let clang = try await StaticV3Service.shared.installARM64ECToolchain()
            staticV3ToolchainPath = clang.path
            staticV3StatusMessage = "ARM64EC toolchain installed at \(clang.deletingLastPathComponent().path)."
            refreshLiveAOTState()
        } catch {
            staticV3StatusMessage = "Toolchain install failed: \(error.localizedDescription)"
            lastError = staticV3StatusMessage
        }
    }

    public func chooseAndRecompileStaticV3(in bottle: Bottle) async {
        guard !isStaticV3Busy else { return }
        let panel = NSOpenPanel()
        panel.title = "Select Windows .dll or .exe to Recompile (Static v3)"
        panel.message = "Licour creates a .licour_orig backup and hides legacy AOT proxies automatically."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        let steamCommon = bottle.path.appendingPathComponent("drive_c/Program Files (x86)/Steam/steamapps/common")
        if FileManager.default.fileExists(atPath: steamCommon.path) {
            panel.directoryURL = steamCommon
        } else {
            panel.directoryURL = bottle.path.appendingPathComponent("drive_c")
        }
        guard panel.runModal() == .OK, let targetURL = panel.url else { return }

        isStaticV3Busy = true
        staticV3StatusMessage = "Recompiling \(targetURL.lastPathComponent) to native ARM64EC…"
        defer { isStaticV3Busy = false }
        let res = await StaticV3Service.shared.applyStaticV3(to: targetURL, allowFEXFallback: true)
        staticV3StatusMessage = res.summary
        if !res.succeeded {
            lastError = "\(res.summary)\n\(res.rawOutput)"
        }
    }

    public func chooseAndRestoreStaticV3(in bottle: Bottle) async {
        guard !isStaticV3Busy else { return }
        let panel = NSOpenPanel()
        panel.title = "Select Game Folder to Restore Original Binaries"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        let steamCommon = bottle.path.appendingPathComponent("drive_c/Program Files (x86)/Steam/steamapps/common")
        if FileManager.default.fileExists(atPath: steamCommon.path) {
            panel.directoryURL = steamCommon
        } else {
            panel.directoryURL = bottle.path.appendingPathComponent("drive_c")
        }
        guard panel.runModal() == .OK, let dirURL = panel.url else { return }

        isStaticV3Busy = true
        staticV3StatusMessage = "Restoring original files in \(dirURL.lastPathComponent)…"
        defer { isStaticV3Busy = false }
        let res = await StaticV3Service.shared.restoreStaticV3(in: dirURL)
        staticV3StatusMessage = res.summary
        if !res.succeeded {
            lastError = "\(res.summary)\n\(res.rawOutput)"
        }
    }

    public func exportCommunityAOTProfile(for entry: LiveAOTCacheEntry) {
        let panel = NSSavePanel()
        panel.title = "Export Anonymous AOT Profile"
        panel.message = "Exports only PE SHA-256 and hot/quarantined RVA offsets (no game code or personal data)."
        let stem = URL(fileURLWithPath: entry.moduleName).deletingPathExtension().lastPathComponent
        panel.nameFieldStringValue = "\(stem)-\(entry.peSHA16).licourprofile.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let service = CommunityAOTProfileService(paths: paths, configuration: communityTelemetryConfig)
            let prof = try service.exportProfile(forModuleOrSHA: entry.peSHA16, to: url)
            statusMessage = "Exported anonymous profile for \(prof.moduleName) (\(prof.hotRVAs.count) hot RVAs)."
            lastError = nil
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func importCommunityAOTProfile() {
        let panel = NSOpenPanel()
        panel.title = "Import Community AOT Profile (.licourprofile.json)"
        panel.message = "Select an anonymous .licourprofile.json file to seed local AOT compilation."
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let service = CommunityAOTProfileService(paths: paths, configuration: communityTelemetryConfig)
            let prof = try service.importProfile(from: url)
            statusMessage = "Imported profile for \(prof.moduleName) (\(prof.hotRVAs.count) hot RVAs, \(prof.quarantinedRVAs.count) quarantined)."
            lastError = nil
            refreshLiveAOTState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func syncCommunityAOTProfiles() async {
        guard !isBusy else { return }
        busyMessage = "Downloading community AOT profiles from GitHub…"
        defer { busyMessage = nil }
        do {
            let service = CommunityAOTProfileService(paths: paths, configuration: communityTelemetryConfig)
            let synced = try await service.syncCommunityProfiles()
            statusMessage = "Synced \(synced.count) community AOT profile(s) from gutolota/licour-aot-profiles."
            lastError = nil
            refreshLiveAOTState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func shareCommunityAOTProfileOnGitHub(for entry: LiveAOTCacheEntry) {
        do {
            let service = CommunityAOTProfileService(paths: paths, configuration: communityTelemetryConfig)
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("\(entry.peSHA16).licourprofile.json", isDirectory: false)
            let prof = try service.exportProfile(forModuleOrSHA: entry.peSHA16, to: tmp)
            if let text = try? String(contentsOf: tmp, encoding: .utf8) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            let url = service.githubShareURL(for: prof)
            NSWorkspace.shared.open(url)
            statusMessage = "Copied anonymous profile (\(prof.hotRVAs.count) RVAs) to clipboard and opened GitHub submission page."
            lastError = nil
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func clearLiveAOTCache(module: String? = nil) {
        do {
            let removed = try supervisor.liveAOTSupervisor.clearCache(module: module)
            statusMessage = "Cleared \(removed) Live AOT cache item(s)."
            lastError = nil
            refreshLiveAOTState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func reuseBottleAssets(from source: Bottle, to destination: Bottle) async {
        guard !isBusy else { return }
        busyMessage = "Reusing Steam & game data from \(source.name)…"
        defer { busyMessage = nil }
        do {
            let report = try await steamService.withIdleBottles(source, destination, requireSteam: false) {
                try BottleAssetReuseService().reuseAssets(from: source, to: destination)
            }
            var summary: [String] = []
            if report.steamCloned { summary.append("Steam client") }
            if !report.appDataItemsCloned.isEmpty { summary.append("\(report.appDataItemsCloned.count) AppData folder(s)") }
            let method = report.usedAPFSClone ? "APFS instant clone (0 extra bytes)" : "copy"
            statusMessage = summary.isEmpty
                ? "Nothing new to reuse from \(source.name)."
                : "Reused \(summary.joined(separator: " + ")) from \(source.name) via \(method)."
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    private func startLogStreaming() async {
        let stream = await supervisor.logStream()
        for await entry in stream {
            recentLogs.append(entry)
            if recentLogs.count > 500 {
                recentLogs.removeFirst(recentLogs.count - 500)
            }
            if entry.stream == .system {
                runningProcesses = await supervisor.runningProcesses()
            }
        }
    }

    private func currentRecipeStore() -> RecipeStore? {
        recipesDirectoryPath.map { RecipeStore(recipesDirectory: URL(fileURLWithPath: $0, isDirectory: true)) }
    }

    // MARK: - AppKit File / Finder Helpers

    public func pickDirectory(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.prompt = prompt
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    public func pickFileOrDirectory(
        prompt: String,
        allowDirectories: Bool,
        allowedExtensions: [String] = []
    ) -> URL? {
        let panel = NSOpenPanel()
        panel.prompt = prompt
        panel.canChooseFiles = true
        panel.canChooseDirectories = allowDirectories
        panel.allowsMultipleSelection = false
        if !allowedExtensions.isEmpty {
            panel.allowedContentTypes = allowedExtensions.compactMap { UTType(filenameExtension: $0) }
        }
        return panel.runModal() == .OK ? panel.url : nil
    }

    public func revealInFinder(_ url: URL) {
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            lastError = String(localized: "Path not found on disk: \(url.displayPath)")
        }
    }

    public func clearBannerMessages() {
        lastError = nil
        statusMessage = nil
    }

    // MARK: - Library & Steam Actions

    public func installSteamOneClick(customDirectory: URL? = nil, localInstaller: URL? = nil) async {
        guard !isProvisioningSteam else { return }
        guard let steamRecipe = bottleRecipes.first(where: { $0.id == "steam" }) else {
            lastError = String(localized: "Recipe 'steam' not found.")
            return
        }
        // Cover the download as well: a second click must not start another provisioning job.
        isProvisioningSteam = true
        defer {
            isProvisioningSteam = false
            busyMessage = nil
        }
        if InstalledEngine.shouldDownloadLicourWineForSteam(in: installedEngines),
           let entry = catalogEntries.first(where: { $0.id == InstalledEngine.licourWineID }) {
            await downloadCatalogItem(entry)
        }
        guard let engine = InstalledEngine.preferredForNewBottle(in: installedEngines) else {
            lastError = lastError ?? String(localized: "Install or import a WineCX engine first in the Engines tab.")
            selectedSection = .engines
            return
        }
        if engine.effectiveArchitecture == .x86_64, !hasWineRuntime() {
            await installBundledRuntimeIfNeeded()
        }
        if engine.effectiveArchitecture == .x86_64, !hasWineRuntime() {
            lastError = lastError ?? String(localized: "The Wine runtime libraries are missing. Build them with scripts/build-runtime.sh and import them in the Engines tab (Import Wine Runtime…).")
            selectedSection = .engines
            return
        }

        if engine.catalogID == InstalledEngine.licourWineID, engine.effectiveArchitecture == .x86_64,
           await engineManager.installedD3DMetalURL() == nil {
            await offerBundledD3DMetal()
        }
        busyMessage = String(localized: "Provisioning Steam…")
        steamProvisioningStatus = ProvisioningStep.creatingBottle.localizedDescription

        do {
            let created = try await recipeEngine.provisionBottle(
                from: steamRecipe,
                customDirectory: customDirectory,
                engine: engine,
                localInstallerURL: localInstaller,
                onStep: { [weak self] step in
                    Task { @MainActor in
                        self?.steamProvisioningStatus = step.localizedDescription
                        self?.busyMessage = step.localizedDescription
                    }
                }
            )
            selectedBottleID = created.id
            selectedSection = .library
            statusMessage = created.configuration.graphicsBackend == .d3dmetal
                ? String(localized: "Steam is ready. DirectX 12 is ready (D3DMetal).")
                : String(localized: "Steam is ready with DXMT. DirectX 12 is not enabled.")
            lastError = nil
            await refreshRuntimeState()
            // New Steam bottles follow the chosen game storage mode.
            await applyGameStorageToSteamBottles(only: [created]).value
        } catch {
            lastError = error.localizedDescription.forDisplay
            steamProvisioningStatus = nil
        }
    }

    public func installSteamToCustomFolderViaPanel() async {
        guard let folder = pickDirectory(prompt: String(localized: "Choose Folder for Steam Bottle")) else { return }
        await installSteamOneClick(customDirectory: folder)
    }

    public func linkExistingSteamLibraryViaPanel() async {
        guard let targetBottle = selectedBottleStatus?.bottle ?? bottleStatuses.first?.bottle else {
            lastError = String(localized: "Create or select a bottle before linking a Steam library.")
            selectedSection = .bottles
            return
        }
        guard let steamFolder = pickDirectory(prompt: String(localized: "Select Steam Folder (containing steamapps)")) else { return }
        do {
            try steamService.linkExternalSteamLibrary(steamFolder, in: targetBottle)
            statusMessage = String(localized: "Steam library linked to bottle '\(targetBottle.name)'.")
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    // Scope choices to this Licour home. Shortcuts and explicit launch commands
    // remain pinned to the exact bottle they name.
    private var preferredPlayBottles: [Int: UUID] = [:]

    private func playKey(_ game: InstalledGame) -> String {
        "PlayBottle.\(paths.baseDirectory.standardizedFileURL.path).\(game.manifest.appID)"
    }

    func preferredBottle(for game: InstalledGame) -> UUID? {
        preferredPlayBottles[game.manifest.appID] ?? UserDefaults.standard.string(forKey: playKey(game)).flatMap(UUID.init(uuidString:))
    }

    func setPreferredBottle(_ id: UUID?, for game: InstalledGame) {
        preferredPlayBottles[game.manifest.appID] = id
        UserDefaults.standard.set(id?.uuidString, forKey: playKey(game))
    }

    @discardableResult
    public func launchInstalledGame(_ game: InstalledGame, mode: GameLaunchMode = .smartSteamFirst,
                                    usePreference: Bool = true) -> Task<Void, Never>? {
        let preferred = usePreference && mode == .smartSteamFirst ? preferredBottle(for: game) : nil
        guard let target = GameBottleChoice.resolve(game, preferred: preferred, in: installedGames) else {
            lastError = "Installation unavailable or incomplete. Check Steam or choose another bottle under Play Engine."
            return nil
        }
        return gameLaunchGate.start(target.bottleID) { await self.performGameLaunch(target, mode: mode) }
    }

    private func performGameLaunch(_ game: InstalledGame, mode: GameLaunchMode) async {
        let id = beginHelp(game.manifest.name, game: true)
        do {
            let hasLogin = bottleStatuses
                .first(where: { $0.bottle.id == game.bottleID })
                .map { steamService.hasRememberedSteamLogin(in: $0.bottle) } ?? false

            let info = try await steamService.launchGame(game, mode: mode, recipeStore: currentRecipeStore())
            guard helpSession?.id == id else { return }
            observeLaunch(info, id: id)
            if !hasLogin && mode != .directExecutablePreferred {
                statusMessage = String(localized: "Sign in to Steam and check whether '\(game.manifest.name)' opens. See Diagnostics for help.")
            } else {
                statusMessage = String(localized: "Launch requested for '\(game.manifest.name)'. See Diagnostics for help.")
            }
            lastError = nil
            await refreshRuntimeState()
        } catch {
            helpFailed(error, id: id)
        }
    }

    public func uninstallGame(_ game: InstalledGame) async {
        do {
            try await steamService.uninstallGame(game)
            statusMessage = String(localized: "Confirm the uninstall in Steam, then refresh the Library.")
            lastError = nil
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func launchSteamClient(for bottle: Bottle) async {
        do {
            let info = try await steamService.launchSteam(in: bottle)
            statusMessage = String(localized: "Steam launched in bottle '\(bottle.name)' (PID \(String(info.pid))).")
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func submitManualSteamURL() {
        let trimmed = manualSteamURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), !trimmed.isEmpty else {
            lastError = String(localized: "Enter a valid steam:// URL (e.g. steam://joinlobby/3241660/…).")
            return
        }
        manualSteamURLText = ""
        dispatchIncomingSteamURL(url)
    }

    public func handleIncomingURL(_ url: URL) {
        switch incomingURLRouter.receive(url) {
        case .play(let play):
            Task {
                defer { incomingURLRouter.finished(play) }
                do {
                    guard let game = try await gameLibraryService.resolveShortcut(
                        play, bottleManager: bottleManager, recipeStore: currentRecipeStore()
                    ) else {
                        lastError = String(localized: "This game is no longer installed in the shortcut’s bottle.")
                        return
                    }
                    selectedSection = .library
                    await launchInstalledGame(game, usePreference: false)?.value
                } catch {
                    lastError = error.localizedDescription.forDisplay
                }
            }
        case .steam(let steamURL): dispatchIncomingSteamURL(steamURL)
        case .invalidShortcut: lastError = String(localized: "Invalid Licour game shortcut URL.")
        case .duplicate, .ignored: break
        }
    }

    public func hasAppShortcut(_ game: InstalledGame) -> Bool {
        GameLauncherBuilder().existing(bottleID: game.bottleID, appID: game.manifest.appID) != nil
    }

    public func changeAppShortcut(_ game: InstalledGame, remove: Bool) async {
        guard pendingAppShortcuts.insert(game.id).inserted else { return }
        defer { pendingAppShortcuts.remove(game.id) }
        let artworkService = GameArtworkService(paths: paths)
        let steamDirectory = bottleStatuses.first { $0.bottle.id == game.bottleID }
            .map { steamService.steamExecutableURL(in: $0.bottle).deletingLastPathComponent() }
        let fallbackIcon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
        do {
            let item: URL? = try await Task.detached {
                let builder = GameLauncherBuilder()
                if remove {
                    _ = try builder.remove(bottleID: game.bottleID, appID: game.manifest.appID)
                    return nil
                }
                let artwork = await artworkService.shortcutArtwork(appID: game.manifest.appID, steamDirectory: steamDirectory)
                return try builder.build(name: game.manifest.name, bottleID: game.bottleID,
                    appID: game.manifest.appID, artwork: artwork, fallbackIcon: fallbackIcon)
            }.value
            lastError = nil
            if let item {
                NSWorkspace.shared.activateFileViewerSelecting([item])
                statusMessage = String(localized: "Game shortcut available in Applications → Licour Games.")
            } else {
                statusMessage = String(localized: "Game shortcut is no longer in Applications → Licour Games.")
            }
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    private func dispatchIncomingSteamURL(_ url: URL) {
        Task {
            do {
                let result = try await steamService.dispatchSteamURL(url, recipeStore: currentRecipeStore())
                incomingSteamURLs.insert(
                    "\(url.absoluteString) → bottle '\(result.bottle.name)' (PID \(result.processInfo.pid))",
                    at: 0
                )
                statusMessage = String(localized: "Steam link forwarded to '\(result.bottle.name)'.")
                await refreshRuntimeState()
            } catch {
                if let action = try? SteamURLRouter.parse(url) {
                    let args = SteamURLRouter.steamLaunchArguments(for: action, originalURL: url)
                    incomingSteamURLs.insert(
                        String(localized: "\(url.absoluteString) (preview: \(args.joined(separator: " ")) — \(error.localizedDescription))"),
                        at: 0
                    )
                } else {
                    incomingSteamURLs.insert(String(localized: "Couldn’t parse \(url.absoluteString): \(error.localizedDescription)"), at: 0)
                }
            }
            selectedSection = .diagnostics
        }
    }

    // MARK: - Bottle Actions

    public func pickCustomBottleDirectory() {
        if let dir = pickDirectory(prompt: String(localized: "Select Bottle Folder")) {
            customBottleDirectory = dir
        }
    }

    public func createBottleFromForm() async {
        let name = newBottleName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }

        let recipe = bottleRecipes.first { $0.id == selectedRecipeID }
        let engineID = selectedCreateEngineID.isEmpty ? nil : selectedCreateEngineID
        let customDir = customBottleDirectory

        busyMessage = String(localized: "Creating bottle '\(name)'…")
        defer { busyMessage = nil }

        do {
            let engine = try await engineManager.engineForNewBottle(id: engineID)
            var bottle = try await bottleManager.createBottle(
                name: name,
                customDirectory: customDir,
                recipe: recipe,
                engineID: engine?.id
            )

            if initializePrefixOnCreate, let engine {
                busyMessage = String(localized: "Initializing prefix (wineboot -u)…")
                try await recipeEngine.initializePrefix(bottle: bottle, engine: engine)
                if let refreshed = try await bottleManager.bottle(idOrName: bottle.id.uuidString) {
                    bottle = refreshed
                }
            }

            var reuseNote = ""
            if let seedID = selectedSeedBottleID,
               let seedBottle = bottleStatuses.first(where: { $0.bottle.id == seedID && $0.isAccessibleOnDisk })?.bottle,
               seedBottle.id != bottle.id {
                let destinationBottle = bottle
                busyMessage = String(localized: "Cloning Steam & game data from '\(seedBottle.name)' (APFS)…")
                let report = try await steamService.withIdleBottles(seedBottle, destinationBottle, requireSteam: false) {
                    try BottleAssetReuseService().reuseAssets(from: seedBottle, to: destinationBottle)
                }
                if report.steamCloned || !report.appDataItemsCloned.isEmpty {
                    let kind = report.usedAPFSClone ? "APFS CoW, 0 B" : "copy"
                    reuseNote = " Inherited Steam & \(report.appDataItemsCloned.count) AppData item(s) from '\(seedBottle.name)' (\(kind))."
                }
            }

            newBottleName = ""
            customBottleDirectory = nil
            selectedBottleID = bottle.id
            statusMessage = String(localized: "Bottle '\(bottle.name)' created.") + reuseNote
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
            await refreshRuntimeState()
        }
    }

    public func createBottle(name: String, customDirectory: URL? = nil, recipe: BottleRecipe? = nil, engineID: String? = nil) async {
        do {
            let bottle = try await bottleManager.createBottle(
                name: name,
                customDirectory: customDirectory,
                recipe: recipe,
                engineID: engineID
            )
            selectedBottleID = bottle.id
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func saveBottleConfiguration(_ bottle: Bottle) async {
        do {
            _ = try await bottleManager.updateBottle(bottle)
            statusMessage = String(localized: "Settings for '\(bottle.name)' saved.")
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func chooseAndRunExecutable(in bottle: Bottle, showHelp: Bool = false) async {
        guard let exeURL = pickFileOrDirectory(
            prompt: String(localized: "Run in Bottle"),
            allowDirectories: false,
            allowedExtensions: ["exe", "msi", "bat"]
        ) else {
            return
        }

        let id = beginHelp(exeURL.lastPathComponent, game: false)
        if showHelp { selectedSection = .diagnostics }
        do {
            let engine = try await standaloneEngine(bottle)
            let request = LaunchRequest(bottle: bottle, engine: engine, executable: exeURL.path,
                workingDirectory: exeURL.deletingLastPathComponent(),
                d3dmetalLayerURL: await engineManager.installedD3DMetalURL())
            let key = try await executableKey(request)
            guard var session = helpSession, session.id == id else { return }
            session.request = request
            session.key = key
            session.saved = try CompatibilityStore(paths: paths).load(key)
            if let saved = session.saved {
                // A previously confirmed adjustment counts as tried, never stack it.
                let action = reserve(saved == .tryDXMT ? .graphics : .sync, in: &session)
                session.applied = action
            }
            helpSession = session
            let launch = session.applied.flatMap { request.applying($0) } ?? request
            let info = try await supervisor.launch(launch)
            guard helpSession?.id == id else { return }
            observeLaunch(info, id: id)
            statusMessage = String(localized: "Running \(exeURL.lastPathComponent) (PID \(String(info.pid))).")
            lastError = nil
            await refreshRuntimeState()
        } catch { helpFailed(error, id: id) }
    }

    public func repairBottlePrefix(_ bottle: Bottle) async {
        busyMessage = String(localized: "Running wineboot -u in '\(bottle.name)'…")
        defer { busyMessage = nil }

        do {
            let engine = try await steamService.resolveEngine(for: bottle)
            try await recipeEngine.initializePrefix(bottle: bottle, engine: engine)
            statusMessage = String(localized: "Prefix for '\(bottle.name)' updated with wineboot -u.")
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func shutdownBottleWineServer(_ bottle: Bottle) async {
        do {
            let engine = try await steamService.resolveEngine(for: bottle)
            try await supervisor.shutdownBottle(bottle: bottle, engine: engine)
            statusMessage = String(localized: "wineserver stopped for '\(bottle.name)'.")
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func removeBottle(_ bottle: Bottle, moveToTrash: Bool) async {
        do {
            if moveToTrash {
                try await supervisor.trashBottle(id: bottle.id, expectedPath: bottle.path, manager: bottleManager)
                statusMessage = String(localized: "Bottle '\(bottle.name)' moved to Trash.")
            } else {
                try await bottleManager.unregisterBottle(id: bottle.id)
                statusMessage = String(localized: "Bottle '\(bottle.name)' removed.")
            }
            if selectedBottleID == bottle.id { selectedBottleID = nil }
            lastError = nil
            await refreshRuntimeState()
        } catch BottleManagerError.bottleBusy {
            lastError = String(localized: "Quit Steam, games, and other Wine apps before moving this bottle to Trash. Licour won’t move it while a Wine server is running.")
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    // MARK: - Engine Actions

    public func downloadCatalogItem(_ entry: EngineCatalogEntry) async {
        busyMessage = String(localized: "Downloading \(entry.name)…")
        defer { busyMessage = nil }

        let store = currentRecipeStore().map { EngineCatalogStore(recipesDirectory: $0.recipesDirectory) }
        do {
            if entry.category == .dxmt {
                let targetID = selectedDXMTTargetEngineID.isEmpty
                    ? (InstalledEngine.preferredForNewBottle(in: installedEngines)?.id ?? "")
                    : selectedDXMTTargetEngineID
                guard !targetID.isEmpty else {
                    lastError = String(localized: "Install or import a WineCX engine before installing DXMT.")
                    return
                }
                let updated = try await engineManager.downloadAndInstallDXMT(
                    entry: entry,
                    intoEngineID: targetID,
                    catalogStore: store
                )
                statusMessage = String(localized: "DXMT installed in engine '\(updated.name)'.")
            } else {
                let installed = try await engineManager.downloadAndInstall(entry: entry, catalogStore: store)
                statusMessage = String(localized: "Engine '\(installed.name)' downloaded and installed.")
            }
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func importEngineViaPanel() async {
        guard let sourceURL = pickFileOrDirectory(
            prompt: String(localized: "Import Engine (.tar.xz / .tar.gz / Folder)"),
            allowDirectories: true,
            allowedExtensions: ["xz", "gz", "tgz", "tar", "7z"]
        ) else {
            return
        }

        let cleanName = importEngineName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = cleanName.isEmpty ? sourceURL.deletingPathExtension().lastPathComponent : cleanName
        let version = importEngineVersion.trimmingCharacters(in: .whitespacesAndNewlines)

        busyMessage = String(localized: "Importing engine '\(name)'…")
        defer { busyMessage = nil }

        do {
            let engine = try await engineManager.importEngine(
                from: sourceURL,
                name: name,
                version: version.isEmpty ? "custom" : version,
                kind: importEngineKind
            )
            statusMessage = String(localized: "Engine '\(engine.name)' imported successfully.")
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func installLocalDXMTViaPanel(into engine: InstalledEngine) async {
        guard let sourceURL = pickFileOrDirectory(
            prompt: String(localized: "Select DXMT (.tar.gz / Folder)"),
            allowDirectories: true,
            allowedExtensions: ["gz", "xz", "tgz", "tar"]
        ) else {
            return
        }

        busyMessage = String(localized: "Installing DXMT in '\(engine.name)'…")
        defer { busyMessage = nil }

        do {
            let updated = try await engineManager.installDXMT(
                from: sourceURL,
                intoEngineID: engine.id,
                version: sourceURL.deletingPathExtension().lastPathComponent
            )
            statusMessage = String(localized: "DXMT installed in '\(updated.name)'.")
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    /// Licour's own runtime, or the Sikarugir Template copy an older Licour left behind.
    private func hasWineRuntime() -> Bool {
        if wineRuntime != nil { return true }
        return engineManager.paths.legacySikarugirTemplateApps().contains {
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("Contents/Frameworks/libinotify.0.dylib").path)
        }
    }

    public var bundledD3DMetal: URL? {
        guard #available(macOS 27, *), let url = Bundle.main.resourceURL?.appendingPathComponent("D3DMetal"),
              FileManager.default.fileExists(atPath: url.appendingPathComponent("License.rtf").path) else { return nil }
        return url
    }

    /// Read the bundled terms locally. Never accept on behalf of the user.
    public func offerBundledD3DMetal() async {
        guard let url = bundledD3DMetal, d3dmetalPath == nil,
              let license = try? NSAttributedString(url: url.appendingPathComponent("License.rtf"),
                                                    options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                    documentAttributes: nil), license.length > 0 else { return }
        let alert = NSAlert()
        alert.messageText = "Enable DirectX 12 for game evaluation?"
        alert.informativeText = "Apple licenses D3DMetal only for developing, testing or evaluating games on Apple hardware. If you agree, Licour will install it locally and test it for new x86_64 Steam bottles. Otherwise, use DXMT (DirectX 11)."
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 190))
        let text = NSTextView(frame: scroll.bounds)
        text.isEditable = false
        text.textStorage?.setAttributedString(license)
        text.textColor = .textColor
        text.isVerticallyResizable = true
        text.textContainer?.widthTracksTextView = true
        scroll.hasVerticalScroller = true
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Use DXMT")
        alert.addButton(withTitle: "Agree and Enable D3DMetal")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        busyMessage = "Installing D3DMetal…"
        defer { busyMessage = nil }
        do {
            d3dmetalPath = try await engineManager.installBundledD3DMetal(from: url)
        } catch {
            let warning = NSAlert(error: error)
            warning.informativeText = "D3DMetal was not installed. Existing files were preserved. DXMT remains available."
            warning.runModal()
        }
    }

    /// Manual import remains available for other toolkit versions.
    public func openGamePortingToolkitDownload() {
        NSWorkspace.shared.open(URL(string: "https://developer.apple.com/games/game-porting-toolkit/")!)
    }

    /// Licour.app ships its own runtime (built by scripts/build-runtime.sh, LGPL sources alongside it)
    /// so a fresh Mac never needs a manual import.
    public func installBundledRuntimeIfNeeded() async {
        guard !hasWineRuntime(),
              let bundled = Bundle.main.resourceURL?.appendingPathComponent("Runtime/licour-runtime-x86_64-1", isDirectory: true),
              FileManager.default.fileExists(atPath: bundled.path) else { return }
        busyMessage = String(localized: "Installing Wine runtime…")
        defer { busyMessage = nil }
        do {
            _ = try await engineManager.importRuntime(from: bundled)
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func importWineRuntimeViaPanel() async {
        guard let sourceURL = pickDirectory(prompt: String(localized: "Select Extracted Runtime Folder")) else {
            return
        }
        busyMessage = String(localized: "Importing Wine runtime…")
        defer { busyMessage = nil }
        do {
            let runtime = try await engineManager.importRuntime(from: sourceURL)
            statusMessage = String(localized: "Wine runtime \(runtime.manifest.version) installed to \(runtime.directory.displayPath).")
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func importD3DMetalViaPanel() async {
        guard let sourceURL = pickFileOrDirectory(
            prompt: String(localized: "Select the Game Porting Toolkit Disk Image or Folder"),
            allowDirectories: true
        ) else {
            return
        }

        busyMessage = String(localized: "Importing D3DMetal…")
        defer { busyMessage = nil }

        do {
            let dest = try await engineManager.importD3DMetal(from: sourceURL)
            statusMessage = String(localized: "D3DMetal imported to \(dest.displayPath).")
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func importDetectedLocalEngine(_ detected: InstalledEngine) async {
        busyMessage = String(localized: "Importing '\(detected.name)'…")
        defer { busyMessage = nil }

        do {
            let imported = try await engineManager.importEngine(
                from: detected.rootURL,
                name: detected.name,
                version: detected.version,
                kind: detected.kind
            )
            statusMessage = String(localized: "Local engine '\(imported.name)' imported into Licour.")
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    public func deleteEngine(_ engine: InstalledEngine) async {
        do {
            try await engineManager.removeEngine(id: engine.id, deleteFiles: true)
            statusMessage = String(localized: "Engine '\(engine.name)' removed.")
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
    }

    // MARK: - Diagnostics & Process Actions

    public func terminateProcess(id: UUID, force: Bool = false) async {
        _ = await supervisor.terminateProcess(id: id, force: force)
        await refreshRuntimeState()
    }

    public func copyFilteredLogsToPasteboard() {
        let text = filteredLogs
            .map { "[\($0.stream.rawValue.uppercased())] [\($0.executableName):\($0.pid)] \($0.message)" }
            .joined(separator: "\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        statusMessage = String(localized: "Copied \(filteredLogs.count) log lines.")
    }

    public func clearLogs() async {
        await supervisor.clearLogs(forBottle: logFilterBottleID)
        recentLogs = await supervisor.recentLogs(limit: 500)
    }
}
