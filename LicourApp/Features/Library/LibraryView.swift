import SwiftUI
import LicourCore

private struct GamePlayButton: View {
    @Bindable var appState: LicourAppState
    let game: InstalledGame

    var body: some View {
        let target = GameBottleChoice.resolve(game, preferred: appState.preferredBottle(for: game), in: appState.installedGames)
        VStack(alignment: .trailing, spacing: 4) {
            Button("Play") { appState.launchInstalledGame(game) }
                .disabled(target.map { appState.gameLaunchGate.contains($0.bottleID) } ?? true)
                .buttonStyle(.borderedProminent)
            if let target, target.bottleID != game.bottleID {
                Text("Via \(target.bottleName)").font(.caption).lineLimit(1)
            } else if target == nil {
                Text("Check installation").font(.caption)
            }
        }
    }
}

struct LibraryView: View {
    @Bindable var appState: LicourAppState
    private var artworkService: State<GameArtworkService>

    init(appState: LicourAppState) {
        self.appState = appState
        artworkService = State(initialValue: GameArtworkService(paths: appState.paths))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                quickToolsBar
                steamSection
                installedGamesSection
                DisclosureGroup("Profiles & Recipes") {
                    gameRecipesSection
                    bottleRecipesSection
                }
                DisclosureGroup("Advanced") {
                    if appState.gameStorageMode == .isolated {
                        preparationSection
                    }
                }
            }
            .padding(24)
        }
        .navigationTitle("Library")
        .toolbar {
            ToolbarItemGroup {
                Menu("Install Steam", systemImage: "plus.circle") {
                    Text(steamBackendExplanation)
                    Button("Standard Install (One Click)") {
                        Task { await appState.installSteamOneClick() }
                    }
                    Button("Choose External SSD or Folder…") {
                        Task { await appState.installSteamToCustomFolderViaPanel() }
                    }
                    Divider()
                    Button("Link Existing Steam Library…") {
                        Task { await appState.linkExistingSteamLibraryViaPanel() }
                    }
                }
                .disabled(appState.isProvisioningSteam)

                Button("Refresh", systemImage: "arrow.clockwise") {
                    appState.loadRecipes()
                    Task { await appState.refreshRuntimeState() }
                }
            }
        }
    }

    private var preparationSection: some View {
        DisclosureGroup("Use a game in another bottle") {
            VStack(alignment: .leading, spacing: 10) {
                Group {
                    Picker("Installed game", selection: $appState.preparationGameID) {
                        Text("Select a game").tag(nil as String?)
                        ForEach(appState.preparationSources) { game in
                            Text("\(game.manifest.name) — \(game.bottleName)").tag(Optional(game.id))
                        }
                    }
                    .onChange(of: appState.preparationGameID) { _, _ in
                        appState.preparationTarget = nil
                        appState.preparationStatus = nil
                    }
                    Picker("Destination", selection: $appState.preparationTarget) {
                        Text("Select a different Steam bottle").tag(nil as UUID?)
                        ForEach(appState.preparationTargets) { bottle in
                            Text(bottle.name).tag(Optional(bottle.id))
                        }
                    }
                    .onChange(of: appState.preparationTarget) { _, _ in appState.preparationStatus = nil }
                }
                .disabled(appState.preparationTask != nil)
                Text("Experimental. Quit Steam and games in both bottles. Use only clean installations without mods or personal files. Requires the same APFS volume; otherwise install the game normally in Steam. Steam may download additional files.")
                    .font(.caption).foregroundStyle(.secondary)
                if let task = appState.preparationTask {
                    Button("Stop Preparing") { task.cancel() }
                } else {
                    Button("Prepare Files") { appState.startPreparation() }
                        .disabled(appState.isBusy || appState.isProvisioningSteam || !appState.preparationTargets.contains { $0.id == appState.preparationTarget })
                }
                if let status = appState.preparationStatus { Text(status).textSelection(.enabled) }
            }
            .padding(.top, 8)
        }
    }

    private var headerSection: some View {
        Text("Library").font(.title2.bold())
    }

    private var quickToolsBar: some View {
        GroupBox {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search games, App IDs, or recipes…", text: $appState.librarySearchQuery)
                        .textFieldStyle(.plain)
                    if !appState.librarySearchQuery.isEmpty {
                        Button("Clear") {
                            appState.librarySearchQuery = ""
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }

                Divider()

                HStack(spacing: 10) {
                    Image(systemName: "link")
                        .foregroundStyle(.secondary)
                    TextField("Paste a steam://joinlobby/… link to join the lobby directly", text: $appState.manualSteamURLText)
                        .textFieldStyle(.roundedBorder)
                    Button("Open Steam Link") {
                        appState.submitManualSteamURL()
                    }
                    .buttonStyle(.bordered)
                    .disabled(appState.manualSteamURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var steamBackendExplanation: String {
        if appState.d3dmetalPath != nil {
            return String(localized: "New x86_64 Steam bottles use D3DMetal if the DirectX 12 test passes. Otherwise they use DXMT.")
        }
        if appState.bundledD3DMetal != nil {
            return String(localized: "For DirectX 12 game evaluation, enable D3DMetal during Licour Wine x86_64 setup or in Engines. Otherwise Steam uses DXMT.")
        }
        return String(localized: "For DirectX 12 game evaluation, import a compatible Apple Game Porting Toolkit in Engines. Otherwise Steam uses DXMT.")
    }

    @ViewBuilder
    private var steamSection: some View {
        let steamBottles = appState.bottleStatuses
            .map(\.bottle)
            .filter { appState.steamService.isSteamInstalled(in: $0) }
        if !steamBottles.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Steam").font(.headline)
                gameStorageSection
                ForEach(steamBottles, id: \.id) { bottle in
                    GroupBox {
                        HStack(spacing: 14) {
                            Image(systemName: "gamecontroller.fill").font(.title2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Steam").font(.headline)
                                Text(bottle.name).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Open Steam") {
                                Task { await appState.launchSteamClient(for: bottle) }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(6)
                    }
                }
            }
        }
    }

    private var gameStorageSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Game storage", selection: $appState.gameStorageMode) {
                Text("Shared library").tag(GameStorageMode.shared)
                Text("Isolated (APFS)").tag(GameStorageMode.isolated)
            }
            .pickerStyle(.segmented)
            Text(appState.gameStorageMode == .shared
                 ? "Games install once and appear in every Steam bottle. Choose the Licour Shared folder in Steam's install dialog. Mods and files are shared."
                 : "Each bottle keeps its own copy. Use \"Use a game in another bottle\" to clone files without downloading again.")
                .font(.caption).foregroundStyle(.secondary)
            Text("Changing this never moves or deletes games. Games already installed stay where they are.")
                .font(.caption).foregroundStyle(.secondary)
            if !appState.gameStoragePending.isEmpty {
                ForEach(appState.gameStoragePending.sorted(by: { $0.value < $1.value }), id: \.key) { _, message in
                    Text(message).font(.caption).foregroundStyle(.orange)
                }
                Button("Apply Again") { appState.applyGameStorageToSteamBottles() }
            }
        }
    }

    private var installedGamesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Installed Games (\(appState.filteredGames.count))")
                    .font(.headline)
                Spacer()
                if appState.isProvisioningSteam, let status = appState.steamProvisioningStatus {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(status)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if appState.filteredGames.isEmpty {
                GroupBox {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(appState.installedGames.isEmpty ? String(localized: "No Steam games detected yet") : String(localized: "No games match your search"))
                                .font(.headline)
                            Text(steamBackendExplanation)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Choose SSD…") {
                            Task { await appState.installSteamToCustomFolderViaPanel() }
                        }
                        .buttonStyle(.bordered)
                        .disabled(appState.isProvisioningSteam)

                        Button("Install Steam (One Click)") {
                            Task { await appState.installSteamOneClick() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(appState.isProvisioningSteam)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(appState.filteredGames) { game in
                    let steamDirectory = appState.bottleStatuses.first { $0.bottle.id == game.bottleID }
                        .map { appState.steamService.steamExecutableURL(in: $0.bottle).deletingLastPathComponent() }
                    GameArtworkCard(appID: game.manifest.appID, steamDirectory: steamDirectory, service: artworkService.wrappedValue) {
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    Text(game.manifest.name)
                                        .font(.headline)
                                    Text("AppID \(String(game.manifest.appID))")
                                        .font(.caption.monospaced())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.secondary.opacity(0.15), in: Capsule())
                                    if let recipe = game.appliedRecipe {
                                        Label(recipe.id, systemImage: "checkmark.seal.fill")
                                            .font(.caption)
                                            .foregroundStyle(.green)
                                    }
                                }
                                HStack(spacing: 12) {
                                    Label(game.bottleName, systemImage: "cylinder.split.1x2")
                                    Label(game.effectiveGraphicsBackend.displayName, systemImage: "display")
                                    Label(game.effectiveSyncMode.displayName, systemImage: "bolt")
                                    if game.isSteamOverlayDisabled {
                                        Label("Overlay Isolated", systemImage: "shield.checkmark")
                                            .foregroundStyle(.green)
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            Spacer()

                            Menu("Options") {
                                Button("Launch via Steam Client (-applaunch)") {
                                    appState.launchInstalledGame(game, mode: .viaSteamClient)
                                }
                                .disabled(appState.gameLaunchGate.contains(game.bottleID))
                                Button("Run .exe Directly (Steam Already Open)") {
                                    appState.launchInstalledGame(game, mode: .directExecutablePreferred)
                                }
                                .disabled(appState.gameLaunchGate.contains(game.bottleID))
                                GameBottleMenu(appState: appState, game: game)
                                Divider()
                                Button("Show Game Folder in Finder") {
                                    appState.revealInFinder(game.manifest.installDirectoryURL)
                                }
                                if let status = appState.bottleStatuses.first(where: { $0.bottle.id == game.bottleID }) {
                                    Button("Open Bottle’s Steam") {
                                        Task { await appState.launchSteamClient(for: status.bottle) }
                                    }
                                }
                                Divider()
                                if appState.hasAppShortcut(game) {
                                    Button("Remove App Shortcut", role: .destructive) {
                                        Task { await appState.changeAppShortcut(game, remove: true) }
                                    }
                                    .disabled(appState.pendingAppShortcuts.contains(game.id))
                                } else {
                                    Button("Add App Shortcut to Applications") {
                                        Task { await appState.changeAppShortcut(game, remove: false) }
                                    }
                                    .disabled(appState.pendingAppShortcuts.contains(game.id))
                                }
                                Divider()
                                Button("Uninstall in Steam…", role: .destructive) {
                                    Task { await appState.uninstallGame(game) }
                                }
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()

                            GamePlayButton(appState: appState, game: game)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private var gameRecipesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Game Profiles (\(appState.filteredGameRecipes.count))")
                .font(.headline)

            ForEach(appState.filteredGameRecipes) { recipe in
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(recipe.name)
                                .font(.headline)
                            if let appID = recipe.steamAppID {
                                Text("Steam AppID \(String(appID))")
                                    .font(.caption.monospaced())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(.secondary.opacity(0.15), in: Capsule())
                            }
                            Spacer()
                            if recipe.disableSteamOverlay {
                                Label("Overlay Isolated", systemImage: "shield.checkmark")
                                    .font(.caption)
                                    .foregroundStyle(.green)
                            }
                        }

                        HStack(spacing: 12) {
                            if let gfx = recipe.graphicsBackend {
                                Label(gfx.displayName, systemImage: "display")
                            }
                            if let sync = recipe.syncMode {
                                Label(sync.displayName, systemImage: "bolt")
                            }
                            if let exe = recipe.executableRelativePath {
                                Label(exe, systemImage: "app.badge")
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                        if let notes = recipe.notes {
                            Text(notes)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var bottleRecipesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Launcher & Bottle Recipes (\(appState.filteredBottleRecipes.count))")
                .font(.headline)

            ForEach(appState.filteredBottleRecipes) { recipe in
                GroupBox {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(recipe.name)
                                .font(.headline)
                            Spacer()
                            Text(recipe.windowsVersion.displayName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 12) {
                            Label(recipe.graphicsBackend.displayName, systemImage: "display")
                            Label(recipe.syncMode.displayName, systemImage: "bolt")
                            if let installer = recipe.installer {
                                Label(installer.filename, systemImage: "arrow.down.circle")
                            }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                        if let notes = recipe.notes {
                            Text(notes)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}