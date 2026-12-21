import AppKit
import Foundation
import LicourCore
import Observation
import UniformTypeIdentifiers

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
    public var bottleStatuses: [BottleStatus] = []
    public var installedGames: [InstalledGame] = []
    public var runningProcesses: [ManagedProcessInfo] = []
    public var recentLogs: [ProcessLogEntry] = []
    public var incomingSteamURLs: [String] = []
    public var recipesDirectoryPath: String?

    // Library state
    let gameLaunchGate = BottleLaunchGate()
    public var librarySearchQuery: String = ""
    public var manualSteamURLText: String = ""
    public var isProvisioningSteam: Bool = false
    public var steamProvisioningStatus: String?
    public private(set) var pendingAppShortcuts: Set<String> = []
    @ObservationIgnored private var incomingURLRouter = IncomingURLRouter()

    // Bottles creation & inspector state
    public var newBottleName: String = ""
    public var selectedRecipeID: String = "steam"
    public var selectedCreateEngineID: String = ""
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
        guard !query.isEmpty else { return installedGames }
        return installedGames.filter {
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
        doctorReport = SystemDoctor().run()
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
        // Keep Sikarugir engines working even if the Sikarugir app is removed later.
        _ = try? await engineManager.importSikarugirRuntime()
        do {
            installedEngines = try await engineManager.listEngines()
            detectedEngines = await engineManager.detectLocalEngines()
            d3dmetalPath = await engineManager.installedD3DMetalURL()
            bottleStatuses = try await bottleManager.listBottleStatuses()

            // arm64 engines are opt-in: never preselected.
            if selectedCreateEngineID.isEmpty,
               let preferredEngine = InstalledEngine.implicitDefault(in: installedEngines) {
                selectedCreateEngineID = preferredEngine.id
            }
            if selectedDXMTTargetEngineID.isEmpty,
               let preferredDXMTEngine = InstalledEngine.implicitDefault(in: installedEngines) {
                selectedDXMTTargetEngineID = preferredDXMTEngine.id
            }
            if selectedBottleID == nil || !bottleStatuses.contains(where: { $0.bottle.id == selectedBottleID }) {
                selectedBottleID = bottleStatuses.first?.bottle.id
            }

            let store = currentRecipeStore()
            installedGames = try await gameLibraryService.scanAllGames(bottleManager: bottleManager, recipeStore: store)
            runningProcesses = await supervisor.runningProcesses()
            recentLogs = await supervisor.recentLogs(limit: 500)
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
        if installedEngines.isEmpty, let wine11 = catalogEntries.first(where: { $0.id == "wine-sikarugir-11" }) {
            // Fresh Mac: fetch the recommended engine and its runtime without asking.
            await downloadCatalogItem(wine11)
        }
        guard let engine = InstalledEngine.implicitDefault(in: installedEngines) else {
            lastError = lastError ?? String(localized: "Install or import a WineCX engine first in the Engines tab.")
            selectedSection = .engines
            return
        }
        do {
            busyMessage = String(localized: "Preparing Wine runtime…")
            try await engineManager.ensureSikarugirRuntime()
        } catch {
            busyMessage = nil
            lastError = String(localized: "Could not download the Wine runtime libraries. \(error.localizedDescription.forDisplay)")
            return
        }

        if d3dmetalPath == nil, shouldOfferD3DMetalDownload() {
            await downloadD3DMetal()
        }

        isProvisioningSteam = true
        busyMessage = String(localized: "Provisioning Steam…")
        steamProvisioningStatus = ProvisioningStep.creatingBottle.localizedDescription
        defer {
            isProvisioningSteam = false
            busyMessage = nil
        }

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

    @discardableResult
    public func launchInstalledGame(_ game: InstalledGame, mode: GameLaunchMode = .smartSteamFirst) -> Task<Void, Never>? {
        gameLaunchGate.start(game.bottleID) { await self.performGameLaunch(game, mode: mode) }
    }

    private func performGameLaunch(_ game: InstalledGame, mode: GameLaunchMode) async {
        do {
            let hasLogin = bottleStatuses
                .first(where: { $0.bottle.id == game.bottleID })
                .map { steamService.hasRememberedSteamLogin(in: $0.bottle) } ?? false

            let info = try await steamService.launchGame(game, mode: mode, recipeStore: currentRecipeStore())
            if !hasLogin && mode != .directExecutablePreferred {
                statusMessage = String(localized: "Opening Steam to launch '\(game.manifest.name)' — sign in in the Steam window (first time only) and the game will open automatically.")
            } else {
                statusMessage = String(localized: "Launching '\(game.manifest.name)' (PID \(String(info.pid))).")
            }
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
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
                    await launchInstalledGame(game)?.value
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
        let engineID = selectedCreateEngineID.isEmpty ? InstalledEngine.implicitDefault(in: installedEngines)?.id : selectedCreateEngineID
        let customDir = customBottleDirectory

        busyMessage = String(localized: "Creating bottle '\(name)'…")
        defer { busyMessage = nil }

        do {
            let bottle = try await bottleManager.createBottle(
                name: name,
                customDirectory: customDir,
                recipe: recipe,
                engineID: engineID
            )

            if initializePrefixOnCreate,
               let engine = installedEngines.first(where: { $0.id == engineID }) ?? InstalledEngine.implicitDefault(in: installedEngines) {
                busyMessage = String(localized: "Initializing prefix (wineboot -u)…")
                try await recipeEngine.initializePrefix(bottle: bottle, engine: engine)
            }

            newBottleName = ""
            customBottleDirectory = nil
            selectedBottleID = bottle.id
            statusMessage = String(localized: "Bottle '\(bottle.name)' created.")
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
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

    public func chooseAndRunExecutable(in bottle: Bottle) async {
        guard let exeURL = pickFileOrDirectory(
            prompt: String(localized: "Run in Bottle"),
            allowDirectories: false,
            allowedExtensions: ["exe", "msi", "bat"]
        ) else {
            return
        }

        do {
            let engine = try await steamService.resolveEngine(for: bottle)
            let d3dmetalURL = await engineManager.installedD3DMetalURL()
            let info = try await supervisor.launch(
                LaunchRequest(
                    bottle: bottle,
                    engine: engine,
                    executable: exeURL.path,
                    workingDirectory: exeURL.deletingLastPathComponent(),
                    d3dmetalLayerURL: d3dmetalURL
                )
            )
            statusMessage = String(localized: "Running \(exeURL.lastPathComponent) (PID \(String(info.pid))).")
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription.forDisplay
        }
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
                    ? (InstalledEngine.implicitDefault(in: installedEngines)?.id ?? "")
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

    private static let d3dmetalDeclinedKey = "LicourD3DMetalDownloadDeclined"

    /// Asks once whether to download Apple's D3DMetal; the answer is remembered.
    private func shouldOfferD3DMetalDownload() -> Bool {
        guard !UserDefaults.standard.bool(forKey: Self.d3dmetalDeclinedKey) else { return false }
        let accepted = confirmD3DMetalLicense()
        if !accepted { UserDefaults.standard.set(true, forKey: Self.d3dmetalDeclinedKey) }
        return accepted
    }

    private func confirmD3DMetalLicense() -> Bool {
        let source = D3DMetalDownloadSource.sikarugirTemplate
        while true {
            let alert = NSAlert()
            alert.messageText = String(localized: "Enable DirectX 12 (Apple D3DMetal)?")
            alert.informativeText = String(localized: "Licour can download Apple's D3DMetal \(source.version) (about 90 MB, from the Sikarugir project) so DirectX 12 games can run. It is licensed by Apple for non-commercial use, under Apple's license. Licour tests DirectX 12 after installing and falls back to DXMT if the test fails.")
            alert.addButton(withTitle: String(localized: "Accept License and Download"))
            alert.addButton(withTitle: String(localized: "Use DXMT Only"))
            alert.addButton(withTitle: String(localized: "View License"))
            switch alert.runModal() {
            case .alertFirstButtonReturn: return true
            case .alertThirdButtonReturn: NSWorkspace.shared.open(source.licenseURL)
            default: return false
            }
        }
    }

    /// Downloads the pinned D3DMetal layer. Used by one-click Steam and the Engines tab.
    public func downloadD3DMetal(askFirst: Bool = false) async {
        if askFirst {
            guard confirmD3DMetalLicense() else { return }
            UserDefaults.standard.removeObject(forKey: Self.d3dmetalDeclinedKey)
        }
        busyMessage = String(localized: "Downloading D3DMetal…")
        defer { busyMessage = nil }
        do {
            let dest = try await engineManager.installD3DMetal()
            d3dmetalPath = dest
            statusMessage = String(localized: "D3DMetal installed to \(dest.displayPath).")
            lastError = nil
        } catch {
            lastError = String(localized: "D3DMetal download failed; Steam will use DXMT. \(error.localizedDescription.forDisplay)")
        }
    }

    public func importD3DMetalViaPanel() async {
        guard let sourceURL = pickFileOrDirectory(
            prompt: String(localized: "Select D3DMetal.framework or GPTK Folder"),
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
