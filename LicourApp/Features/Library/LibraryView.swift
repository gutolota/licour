import SwiftUI
import LicourCore

struct LibraryView: View {
    @Bindable var appState: LicourAppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                quickToolsBar
                installedGamesSection
                gameRecipesSection
                bottleRecipesSection
            }
            .padding(24)
        }
        .navigationTitle("Biblioteca")
        .toolbar {
            ToolbarItemGroup {
                Menu("Instalar Steam", systemImage: "plus.circle") {
                    Button("Instalação Padrão (1 clique)") {
                        Task { await appState.installSteamOneClick() }
                    }
                    Button("Escolher SSD Externo / Pasta...") {
                        Task { await appState.installSteamToCustomFolderViaPanel() }
                    }
                    Divider()
                    Button("Vincular Biblioteca Steam Existente...") {
                        Task { await appState.linkExistingSteamLibraryViaPanel() }
                    }
                }
                .disabled(appState.isProvisioningSteam)

                Button("Atualizar", systemImage: "arrow.clockwise") {
                    appState.loadRecipes()
                    Task { await appState.refreshRuntimeState() }
                }
            }
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Biblioteca de Jogos e Receitas")
                .font(.title2.bold())
            Text("Os jogos detectados via Steam (libraryfolders.vdf / appmanifest_*.acf) recebem automaticamente o perfil ideal de WineCX + DXMT e isolamento do Steam Overlay.")
                .foregroundStyle(.secondary)
            if let path = appState.recipesDirectoryPath {
                Text("Receitas carregadas de: \(path)")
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
                    TextField("Buscar jogo, AppID ou receita...", text: $appState.librarySearchQuery)
                        .textFieldStyle(.plain)
                    if !appState.librarySearchQuery.isEmpty {
                        Button("Limpar") {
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
                    TextField("Colar link steam://joinlobby/... para entrar direto na sala", text: $appState.manualSteamURLText)
                        .textFieldStyle(.roundedBorder)
                    Button("Abrir Link Steam") {
                        appState.submitManualSteamURL()
                    }
                    .buttonStyle(.bordered)
                    .disabled(appState.manualSteamURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private var installedGamesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Jogos Instalados (\(appState.filteredGames.count))")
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
                            Text(appState.installedGames.isEmpty ? "Nenhum jogo Steam detectado ainda" : "Nenhum jogo corresponde à busca")
                                .font(.headline)
                            Text("Provisione uma bottle Steam pronta com WineCX + DXMT + MSync em 1 clique (na pasta padrão ou em um SSD externo).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Escolher SSD...") {
                            Task { await appState.installSteamToCustomFolderViaPanel() }
                        }
                        .buttonStyle(.bordered)
                        .disabled(appState.isProvisioningSteam)

                        Button("Instalar Steam (1 clique)") {
                            Task { await appState.installSteamOneClick() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(appState.isProvisioningSteam)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(appState.filteredGames) { game in
                    GroupBox {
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
                                        Label("Overlay Isolado", systemImage: "shield.checkmark")
                                            .foregroundStyle(.green)
                                    }
                                }
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            }
                            Spacer()

                            Menu("Opções") {
                                Button("Iniciar via Cliente Steam (-applaunch)") {
                                    Task { await appState.launchInstalledGame(game, mode: .viaSteamClient) }
                                }
                                Button("Executar .exe Direto (Steam já aberta)") {
                                    Task { await appState.launchInstalledGame(game, mode: .directExecutablePreferred) }
                                }
                                Divider()
                                Button("Abrir Pasta do Jogo no Finder") {
                                    appState.revealInFinder(game.manifest.installDirectoryURL)
                                }
                                if let status = appState.bottleStatuses.first(where: { $0.bottle.id == game.bottleID }) {
                                    Button("Abrir Steam da Bottle") {
                                        Task { await appState.launchSteamClient(for: status.bottle) }
                                    }
                                }
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()

                            Button("Jogar") {
                                Task { await appState.launchInstalledGame(game) }
                            }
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
            Text("Perfis de Jogos (\(appState.filteredGameRecipes.count))")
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
                                Label("Overlay Isolado", systemImage: "shield.checkmark")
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
            Text("Receitas de Launchers / Bottles (\(appState.filteredBottleRecipes.count))")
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
