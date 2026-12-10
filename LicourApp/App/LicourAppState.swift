import AppKit
import Foundation
import LicourCore
import Observation
import UniformTypeIdentifiers

public enum SidebarSection: String, CaseIterable, Identifiable, Sendable {
    case library = "Biblioteca"
    case bottles = "Bottles"
    case engines = "Engines"
    case diagnostics = "Diagnóstico"

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .library: return "square.grid.2x2"
        case .bottles: return "cylinder.split.1x2"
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
    public var librarySearchQuery: String = ""
    public var manualSteamURLText: String = ""
    public var isProvisioningSteam: Bool = false
    public var steamProvisioningStatus: String?

    // Bottles creation & inspector state
    public var newBottleName: String = ""
    public var selectedRecipeID: String = "steam"
    public var selectedCreateEngineID: String = ""
    public var customBottleDirectory: URL?
    public var initializePrefixOnCreate: Bool = true
    public var selectedBottleID: UUID?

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
            lastError = "Diretório Recipes/ não localizado automaticamente."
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
            lastError = error.localizedDescription
        }
    }

    public func refreshRuntimeState() async {
        do {
            installedEngines = try await engineManager.listEngines()
            detectedEngines = await engineManager.detectLocalEngines()
            d3dmetalPath = await engineManager.installedD3DMetalURL()
            bottleStatuses = try await bottleManager.listBottleStatuses()

            if selectedCreateEngineID.isEmpty,
               let preferredEngine = installedEngines.first(where: { $0.version.contains("11") }) ?? installedEngines.first {
                selectedCreateEngineID = preferredEngine.id
            }
            if selectedDXMTTargetEngineID.isEmpty,
               let preferredDXMTEngine = installedEngines.first(where: { $0.version.contains("11") }) ?? installedEngines.first {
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
            lastError = error.localizedDescription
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
            lastError = "Caminho não encontrado no disco: \(url.path)"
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
            lastError = "Receita 'steam' não encontrada."
            return
        }
        guard let engine = installedEngines.first(where: { $0.version.contains("11") }) ?? installedEngines.first else {
            lastError = "Instale ou importe um engine WineCX primeiro na aba Engines."
            selectedSection = .engines
            return
        }

        isProvisioningSteam = true
        busyMessage = "Provisionando Steam..."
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
            statusMessage = "Bottle '\(created.name)' provisionada com sucesso."
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
            steamProvisioningStatus = nil
        }
    }

    public func installSteamToCustomFolderViaPanel() async {
        guard let folder = pickDirectory(prompt: "Escolher Pasta para Bottle Steam") else { return }
        await installSteamOneClick(customDirectory: folder)
    }

    public func linkExistingSteamLibraryViaPanel() async {
        guard let targetBottle = selectedBottleStatus?.bottle ?? bottleStatuses.first?.bottle else {
            lastError = "Crie ou selecione uma bottle antes de vincular uma biblioteca Steam."
            selectedSection = .bottles
            return
        }
        guard let steamFolder = pickDirectory(prompt: "Selecionar pasta Steam (que contém steamapps)") else { return }
        do {
            try steamService.linkExternalSteamLibrary(steamFolder, in: targetBottle)
            statusMessage = "Biblioteca Steam vinculada à bottle '\(targetBottle.name)'."
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func launchInstalledGame(_ game: InstalledGame, mode: GameLaunchMode = .smartSteamFirst) async {
        do {
            let hasLogin = bottleStatuses
                .first(where: { $0.bottle.id == game.bottleID })
                .map { steamService.hasRememberedSteamLogin(in: $0.bottle) } ?? false

            let info = try await steamService.launchGame(game, mode: mode, recipeStore: currentRecipeStore())
            if !hasLogin && mode != .directExecutablePreferred {
                statusMessage = "Abrindo a Steam para iniciar '\(game.manifest.name)' — faça login na janela da Steam (1ª vez) e o jogo abrirá automaticamente."
            } else {
                statusMessage = "Iniciando '\(game.manifest.name)' (PID \(info.pid))."
            }
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func launchSteamClient(for bottle: Bottle) async {
        do {
            let info = try await steamService.launchSteam(in: bottle)
            statusMessage = "Steam iniciada na bottle '\(bottle.name)' (PID \(info.pid))."
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func submitManualSteamURL() {
        let trimmed = manualSteamURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), !trimmed.isEmpty else {
            lastError = "Informe uma URL steam:// válida (ex.: steam://joinlobby/3241660/...)."
            return
        }
        manualSteamURLText = ""
        handleIncomingURL(url)
    }

    public func handleIncomingURL(_ url: URL) {
        Task {
            do {
                let result = try await steamService.dispatchSteamURL(url, recipeStore: currentRecipeStore())
                incomingSteamURLs.insert(
                    "\(url.absoluteString) → bottle '\(result.bottle.name)' (PID \(result.processInfo.pid))",
                    at: 0
                )
                statusMessage = "Link Steam encaminhado para '\(result.bottle.name)'."
                await refreshRuntimeState()
            } catch {
                if let action = try? SteamURLRouter.parse(url) {
                    let args = SteamURLRouter.steamLaunchArguments(for: action, originalURL: url)
                    incomingSteamURLs.insert(
                        "\(url.absoluteString) (pré-visualização: \(args.joined(separator: " ")) — \(error.localizedDescription))",
                        at: 0
                    )
                } else {
                    incomingSteamURLs.insert("Erro ao interpretar \(url.absoluteString): \(error.localizedDescription)", at: 0)
                }
            }
            selectedSection = .diagnostics
        }
    }

    // MARK: - Bottle Actions

    public func pickCustomBottleDirectory() {
        if let dir = pickDirectory(prompt: "Selecionar Pasta da Bottle") {
            customBottleDirectory = dir
        }
    }

    public func createBottleFromForm() async {
        let name = newBottleName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }

        let recipe = bottleRecipes.first { $0.id == selectedRecipeID }
        let engineID = selectedCreateEngineID.isEmpty ? installedEngines.first?.id : selectedCreateEngineID
        let customDir = customBottleDirectory

        busyMessage = "Criando bottle '\(name)'..."
        defer { busyMessage = nil }

        do {
            let bottle = try await bottleManager.createBottle(
                name: name,
                customDirectory: customDir,
                recipe: recipe,
                engineID: engineID
            )

            if initializePrefixOnCreate,
               let engine = installedEngines.first(where: { $0.id == engineID }) ?? installedEngines.first {
                busyMessage = "Inicializando prefixo (wineboot -u)..."
                try await recipeEngine.initializePrefix(bottle: bottle, engine: engine)
            }

            newBottleName = ""
            customBottleDirectory = nil
            selectedBottleID = bottle.id
            statusMessage = "Bottle '\(bottle.name)' criada."
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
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
            lastError = error.localizedDescription
        }
    }

    public func saveBottleConfiguration(_ bottle: Bottle) async {
        do {
            _ = try await bottleManager.updateBottle(bottle)
            statusMessage = "Configurações de '\(bottle.name)' salvas."
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func chooseAndRunExecutable(in bottle: Bottle) async {
        guard let exeURL = pickFileOrDirectory(
            prompt: "Executar na Bottle",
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
            statusMessage = "Executando \(exeURL.lastPathComponent) (PID \(info.pid))."
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func repairBottlePrefix(_ bottle: Bottle) async {
        busyMessage = "Executando wineboot -u em '\(bottle.name)'..."
        defer { busyMessage = nil }

        do {
            let engine = try await steamService.resolveEngine(for: bottle)
            try await recipeEngine.initializePrefix(bottle: bottle, engine: engine)
            statusMessage = "Prefixo de '\(bottle.name)' atualizado via wineboot -u."
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func shutdownBottleWineServer(_ bottle: Bottle) async {
        do {
            let engine = try await steamService.resolveEngine(for: bottle)
            try await supervisor.shutdownBottle(bottle: bottle, engine: engine)
            statusMessage = "wineserver encerrado para '\(bottle.name)'."
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func removeBottle(_ bottle: Bottle, deleteFiles: Bool) async {
        do {
            try await bottleManager.deleteBottle(id: bottle.id, removeFiles: deleteFiles)
            statusMessage = "Bottle '\(bottle.name)' removida."
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    // MARK: - Engine Actions

    public func downloadCatalogItem(_ entry: EngineCatalogEntry) async {
        busyMessage = "Baixando \(entry.name)..."
        defer { busyMessage = nil }

        let store = currentRecipeStore().map { EngineCatalogStore(recipesDirectory: $0.recipesDirectory) }
        do {
            if entry.category == .dxmt {
                let targetID = selectedDXMTTargetEngineID.isEmpty
                    ? (installedEngines.first?.id ?? "")
                    : selectedDXMTTargetEngineID
                guard !targetID.isEmpty else {
                    lastError = "Instale ou importe um engine WineCX antes de instalar o DXMT."
                    return
                }
                let updated = try await engineManager.downloadAndInstallDXMT(
                    entry: entry,
                    intoEngineID: targetID,
                    catalogStore: store
                )
                statusMessage = "DXMT instalado no engine '\(updated.name)'."
            } else {
                let installed = try await engineManager.downloadAndInstall(entry: entry, catalogStore: store)
                statusMessage = "Engine '\(installed.name)' baixado e instalado."
            }
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func importEngineViaPanel() async {
        guard let sourceURL = pickFileOrDirectory(
            prompt: "Importar Engine (.tar.xz / .tar.gz / Pasta)",
            allowDirectories: true,
            allowedExtensions: ["xz", "gz", "tgz", "tar", "7z"]
        ) else {
            return
        }

        let cleanName = importEngineName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = cleanName.isEmpty ? sourceURL.deletingPathExtension().lastPathComponent : cleanName
        let version = importEngineVersion.trimmingCharacters(in: .whitespacesAndNewlines)

        busyMessage = "Importando engine '\(name)'..."
        defer { busyMessage = nil }

        do {
            let engine = try await engineManager.importEngine(
                from: sourceURL,
                name: name,
                version: version.isEmpty ? "custom" : version,
                kind: importEngineKind
            )
            statusMessage = "Engine '\(engine.name)' importado com sucesso."
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func installLocalDXMTViaPanel(into engine: InstalledEngine) async {
        guard let sourceURL = pickFileOrDirectory(
            prompt: "Selecionar DXMT (.tar.gz / Pasta)",
            allowDirectories: true,
            allowedExtensions: ["gz", "xz", "tgz", "tar"]
        ) else {
            return
        }

        busyMessage = "Instalando DXMT em '\(engine.name)'..."
        defer { busyMessage = nil }

        do {
            let updated = try await engineManager.installDXMT(
                from: sourceURL,
                intoEngineID: engine.id,
                version: sourceURL.deletingPathExtension().lastPathComponent
            )
            statusMessage = "DXMT instalado em '\(updated.name)'."
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func importD3DMetalViaPanel() async {
        guard let sourceURL = pickFileOrDirectory(
            prompt: "Selecionar D3DMetal.framework ou pasta do GPTK",
            allowDirectories: true
        ) else {
            return
        }

        busyMessage = "Importando D3DMetal..."
        defer { busyMessage = nil }

        do {
            let dest = try await engineManager.importD3DMetal(from: sourceURL)
            statusMessage = "D3DMetal importado para \(dest.path)."
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func importDetectedLocalEngine(_ detected: InstalledEngine) async {
        busyMessage = "Importando '\(detected.name)'..."
        defer { busyMessage = nil }

        do {
            let imported = try await engineManager.importEngine(
                from: detected.rootURL,
                name: detected.name,
                version: detected.version,
                kind: detected.kind
            )
            statusMessage = "Engine local '\(imported.name)' importado para o Licour."
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
        }
    }

    public func deleteEngine(_ engine: InstalledEngine) async {
        do {
            try await engineManager.removeEngine(id: engine.id, deleteFiles: true)
            statusMessage = "Engine '\(engine.name)' removido."
            lastError = nil
            await refreshRuntimeState()
        } catch {
            lastError = error.localizedDescription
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
        statusMessage = "\(filteredLogs.count) linhas de log copiadas."
    }

    public func clearLogs() async {
        await supervisor.clearLogs(forBottle: logFilterBottleID)
        recentLogs = await supervisor.recentLogs(limit: 500)
    }
}
