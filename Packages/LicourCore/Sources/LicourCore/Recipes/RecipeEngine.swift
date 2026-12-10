import Foundation

/// Progress steps emitted while provisioning a bottle from a Level 1 recipe.
public enum ProvisioningStep: String, Sendable, Equatable {
    case creatingBottle
    case initializingPrefix
    case downloadingInstaller
    case runningInstaller
    case completed

    public var localizedDescription: String {
        switch self {
        case .creatingBottle: return "Criando estrutura da bottle..."
        case .initializingPrefix: return "Inicializando prefixo Wine (wineboot -u)..."
        case .downloadingInstaller: return "Baixando instalador..."
        case .runningInstaller: return "Executando instalador na bottle..."
        case .completed: return "Provisionamento concluído."
        }
    }
}

/// Errors thrown by `RecipeEngine` during bottle provisioning.
public enum RecipeEngineError: Error, LocalizedError, Sendable {
    case prefixInitializationFailed(exitCode: Int32?)
    case installerDownloadFailed(statusCode: Int, url: URL)
    case installerExecutionFailed(exitCode: Int32?)
    case localInstallerNotFound(URL)

    public var errorDescription: String? {
        switch self {
        case .prefixInitializationFailed(let code):
            return "Falha ao inicializar prefixo Wine com wineboot -u (código \(code.map(String.init) ?? "timeout"))."
        case .installerDownloadFailed(let status, let url):
            return "Falha ao baixar instalador (HTTP \(status)): \(url.absoluteString)"
        case .installerExecutionFailed(let code):
            return "Instalador encerrou com erro (código \(code.map(String.init) ?? "timeout"))."
        case .localInstallerNotFound(let url):
            return "Instalador local não encontrado: \(url.path)"
        }
    }
}

/// Provisions bottles from Level 1 `BottleRecipe` definitions (`wineboot -u` + installer).
public actor RecipeEngine {
    public let paths: LicourPaths
    public let bottleManager: BottleManager
    public let supervisor: WineProcessSupervisor

    public init(
        paths: LicourPaths = LicourPaths(),
        bottleManager: BottleManager? = nil,
        supervisor: WineProcessSupervisor? = nil
    ) {
        self.paths = paths
        self.bottleManager = bottleManager ?? BottleManager(paths: paths)
        self.supervisor = supervisor ?? WineProcessSupervisor(paths: paths)
    }

    /// Runs `wineboot -u` to initialize a valid Wine prefix inside `bottle`.
    public func initializePrefix(
        bottle: Bottle,
        engine: InstalledEngine,
        useRosetta: Bool = true
    ) async throws {
        let result = try await supervisor.launchAndWait(
            LaunchRequest(
                bottle: bottle,
                engine: engine,
                executable: "wineboot",
                arguments: ["-u"],
                workingDirectory: bottle.path,
                useRosetta: useRosetta
            ),
            timeoutSeconds: 120
        )
        guard result.exitCode == 0 else {
            throw RecipeEngineError.prefixInitializationFailed(exitCode: result.exitCode)
        }
    }

    /// Creates a bottle from `recipe`, runs `wineboot -u`, and executes the recipe installer if present.
    public func provisionBottle(
        from recipe: BottleRecipe,
        bottleName: String? = nil,
        customDirectory: URL? = nil,
        engine: InstalledEngine,
        localInstallerURL: URL? = nil,
        useRosetta: Bool = true,
        onStep: (@Sendable (ProvisioningStep) -> Void)? = nil
    ) async throws -> Bottle {
        onStep?(.creatingBottle)
        let bottle = try await bottleManager.createBottle(
            name: bottleName ?? recipe.name,
            customDirectory: customDirectory,
            recipe: recipe,
            engineID: engine.id
        )

        onStep?(.initializingPrefix)
        try await initializePrefix(bottle: bottle, engine: engine, useRosetta: useRosetta)

        if let installer = recipe.installer {
            let installerFileURL: URL
            if let localInstallerURL {
                guard FileManager.default.fileExists(atPath: localInstallerURL.path) else {
                    throw RecipeEngineError.localInstallerNotFound(localInstallerURL)
                }
                installerFileURL = localInstallerURL
            } else {
                onStep?(.downloadingInstaller)
                installerFileURL = try await downloadInstaller(installer)
            }

            onStep?(.runningInstaller)
            let result = try await supervisor.launchAndWait(
                LaunchRequest(
                    bottle: bottle,
                    engine: engine,
                    executable: installerFileURL.path,
                    arguments: installer.arguments,
                    workingDirectory: installerFileURL.deletingLastPathComponent(),
                    useRosetta: useRosetta
                ),
                timeoutSeconds: 600
            )
            guard result.exitCode == 0 else {
                throw RecipeEngineError.installerExecutionFailed(exitCode: result.exitCode)
            }
        }

        onStep?(.completed)
        return bottle
    }

    private func downloadInstaller(_ installer: BottleInstallerSpec) async throws -> URL {
        let fm = FileManager.default
        let installersDir = paths.cacheDirectory.appendingPathComponent("Installers", isDirectory: true)
        try fm.createDirectory(at: installersDir, withIntermediateDirectories: true)

        let (tempURL, response) = try await URLSession.shared.download(from: installer.downloadURL)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw RecipeEngineError.installerDownloadFailed(statusCode: http.statusCode, url: installer.downloadURL)
        }

        let targetURL = installersDir.appendingPathComponent(installer.filename, isDirectory: false)
        if fm.fileExists(atPath: targetURL.path) {
            try fm.removeItem(at: targetURL)
        }
        try fm.moveItem(at: tempURL, to: targetURL)
        return targetURL
    }
}
