import SwiftUI
import LicourCore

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
                gameRecipesSection
                bottleRecipesSection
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

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Games & Recipes Library")
                .font(.title2.bold())
            Text("Games detected through Steam (libraryfolders.vdf / appmanifest_*.acf) automatically get the optimal WineCX + DXMT profile and Steam Overlay isolation.")
                .foregroundStyle(.secondary)
            if let path = appState.recipesDirectoryPath {
                Text("Recipes loaded from: \(path.forDisplay)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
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
        appState.d3dmetalPath != nil
            ? String(localized: "New Steam bottles use D3DMetal (DirectX 12) if the DirectX 12 test passes; otherwise DXMT.")
            : String(localized: "For DirectX 12, import D3DMetal from Apple's Game Porting Toolkit in the Engines tab. Without it, Steam uses DXMT.")
    }

    @ViewBuilder
    private var steamSection: some View {
        let steamBottles = appState.bottleStatuses
            .map(\.bottle)
            .filter { appState.steamService.isSteamInstalled(in: $0) }
        if !steamBottles.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Steam").font(.headline)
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

                            Button("Play") {
                                appState.launchInstalledGame(game)
                            }
                            .disabled(appState.gameLaunchGate.contains(game.bottleID))
                            .buttonStyle(.borderedProminent)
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
