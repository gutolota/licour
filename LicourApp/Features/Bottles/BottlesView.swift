import SwiftUI
import LicourCore

struct BottlesView: View {
    @Bindable var appState: LicourAppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection
                createBottleSection
                managedBottlesSection
                selectedBottleInspector
            }
            .padding(24)
        }
        .navigationTitle("Bottles")
        .toolbar {
            ToolbarItem {
                Button("Atualizar", systemImage: "arrow.clockwise") {
                    Task { await appState.refreshRuntimeState() }
                }
            }
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Bottles")
                .font(.title2.bold())
            Text("Prefixos Wine isolados em ~/Library/Application Support/Licour/Bottles ou em pasta customizada (ex.: SSD externo).")
                .foregroundStyle(.secondary)
        }
    }

    private var createBottleSection: some View {
        GroupBox("Nova Bottle") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    TextField("Nome da bottle (ex.: Steam Principal)", text: $appState.newBottleName)
                        .textFieldStyle(.roundedBorder)

                    Picker("Receita", selection: $appState.selectedRecipeID) {
                        Text("Vazia").tag("")
                        ForEach(appState.bottleRecipes) { recipe in
                            Text(recipe.name).tag(recipe.id)
                        }
                    }
                    .frame(width: 160)

                    Picker("Engine", selection: $appState.selectedCreateEngineID) {
                        if appState.installedEngines.isEmpty {
                            Text("Nenhum instalado").tag("")
                        } else {
                            ForEach(appState.installedEngines) { engine in
                                Text("\(engine.name) (\(engine.version))").tag(engine.id)
                            }
                        }
                    }
                    .frame(width: 210)
                }

                HStack(spacing: 12) {
                    Button("Escolher Pasta (SSD)...") {
                        appState.pickCustomBottleDirectory()
                    }
                    .buttonStyle(.bordered)

                    if let customDir = appState.customBottleDirectory {
                        Text(customDir.path)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Button("Usar Padrão") {
                            appState.customBottleDirectory = nil
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    } else {
                        Text("Destino padrão: \(appState.paths.bottlesDirectory.path)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }

                    Spacer()

                    Toggle("Inicializar prefixo (wineboot -u)", isOn: $appState.initializePrefixOnCreate)
                        .toggleStyle(.checkbox)

                    Button("Criar Bottle") {
                        Task { await appState.createBottleFromForm() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(appState.newBottleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || appState.isBusy)
                }
            }
        }
    }

    private var managedBottlesSection: some View {
        GroupBox("Bottles Gerenciadas (\(appState.bottleStatuses.count))") {
            if appState.bottleStatuses.isEmpty {
                Text("Nenhuma bottle criada ainda.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(appState.bottleStatuses) { status in
                        let bottle = status.bottle
                        let isSelected = appState.selectedBottleStatus?.bottle.id == bottle.id
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Text(bottle.name)
                                        .font(.headline)
                                    if bottle.isExternalLocation {
                                        Text("Externa")
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(.blue.opacity(0.15), in: Capsule())
                                    }
                                    if !status.isAccessibleOnDisk {
                                        Text("Offline")
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(.orange.opacity(0.2), in: Capsule())
                                    }
                                }
                                Text("\(bottle.configuration.windowsVersion.displayName) • \(bottle.configuration.graphicsBackend.displayName) • \(bottle.configuration.syncMode.displayName)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(bottle.path.path)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Button(isSelected ? "Selecionada" : "Configurar") {
                                appState.selectedBottleID = bottle.id
                            }
                            .buttonStyle(.bordered)
                            .disabled(isSelected)
                        }
                        .padding(6)
                        .background(isSelected ? Color.accentColor.opacity(0.08) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private var selectedBottleInspector: some View {
        if let status = appState.selectedBottleStatus {
            let bottle = status.bottle
            GroupBox("Configurações & Ações — \(bottle.name)") {
                VStack(alignment: .leading, spacing: 14) {
                    if !status.isAccessibleOnDisk {
                        Label("Bottle inacessível no disco. Conecte o drive externo antes de editar ou executar.", systemImage: "externaldrive.badge.xmark")
                            .foregroundStyle(.orange)
                            .font(.caption)
                    }

                    HStack(spacing: 16) {
                        Picker("Engine", selection: engineBinding(for: bottle)) {
                            Text("Automático").tag("")
                            ForEach(appState.installedEngines) { engine in
                                Text("\(engine.name) (\(engine.version))").tag(engine.id)
                            }
                        }

                        Picker("Windows", selection: configBinding(for: bottle, \.windowsVersion)) {
                            ForEach(WindowsVersion.allCases) { ver in
                                Text(ver.displayName).tag(ver)
                            }
                        }
                    }

                    HStack(spacing: 16) {
                        Picker("Backend Gráfico", selection: configBinding(for: bottle, \.graphicsBackend)) {
                            ForEach(GraphicsBackend.allCases) { backend in
                                Text(backend.displayName).tag(backend)
                            }
                        }

                        Picker("Sincronização", selection: configBinding(for: bottle, \.syncMode)) {
                            ForEach(SyncMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                    }

                    HStack(spacing: 20) {
                        Toggle("Metal HUD", isOn: configBinding(for: bottle, \.metalHUDEnabled))
                        Toggle("Isolar Steam Overlay por padrão", isOn: steamOptionBinding(for: bottle, \.disableOverlayByDefault, default: false))
                        Toggle("Desativar GPU do CEF (Steam)", isOn: steamOptionBinding(for: bottle, \.disableCEFGPUAcceleration, default: true))
                    }
                    .toggleStyle(.checkbox)

                    Divider()

                    HStack(spacing: 10) {
                        Button("Salvar Configurações") {
                            if let latest = appState.bottleStatuses.first(where: { $0.bottle.id == bottle.id })?.bottle {
                                Task { await appState.saveBottleConfiguration(latest) }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!status.isAccessibleOnDisk)

                        Button("Executar .exe...") {
                            Task { await appState.chooseAndRunExecutable(in: bottle) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(!status.isAccessibleOnDisk)

                        if appState.steamService.isSteamInstalled(in: bottle) {
                            Button("Abrir Steam") {
                                Task { await appState.launchSteamClient(for: bottle) }
                            }
                            .buttonStyle(.bordered)
                        }

                        Menu("Manutenção") {
                            Button("Inicializar / Reparar Prefixo (wineboot -u)") {
                                Task { await appState.repairBottlePrefix(bottle) }
                            }
                            Button("Encerrar wineserver (-k)") {
                                Task { await appState.shutdownBottleWineServer(bottle) }
                            }
                            Button("Abrir Pasta no Finder") {
                                appState.revealInFinder(bottle.path)
                            }
                        }

                        Spacer()

                        Menu("Remover") {
                            Button("Remover apenas do índice Licour") {
                                Task { await appState.removeBottle(bottle, deleteFiles: false) }
                            }
                            Button("Apagar bottle e arquivos do disco", role: .destructive) {
                                Task { await appState.removeBottle(bottle, deleteFiles: true) }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func configBinding<T>(for bottle: Bottle, _ keyPath: WritableKeyPath<BottleConfiguration, T>) -> Binding<T> {
        Binding(
            get: {
                appState.bottleStatuses.first(where: { $0.bottle.id == bottle.id })?.bottle.configuration[keyPath: keyPath]
                    ?? bottle.configuration[keyPath: keyPath]
            },
            set: { newValue in
                guard let idx = appState.bottleStatuses.firstIndex(where: { $0.bottle.id == bottle.id }) else { return }
                var updated = appState.bottleStatuses[idx].bottle
                updated.configuration[keyPath: keyPath] = newValue
                appState.bottleStatuses[idx] = BottleStatus(
                    bottle: updated,
                    isAccessibleOnDisk: appState.bottleStatuses[idx].isAccessibleOnDisk
                )
            }
        )
    }

    private func engineBinding(for bottle: Bottle) -> Binding<String> {
        Binding(
            get: {
                appState.bottleStatuses.first(where: { $0.bottle.id == bottle.id })?.bottle.configuration.engineID ?? ""
            },
            set: { newValue in
                guard let idx = appState.bottleStatuses.firstIndex(where: { $0.bottle.id == bottle.id }) else { return }
                var updated = appState.bottleStatuses[idx].bottle
                updated.configuration.engineID = newValue.isEmpty ? nil : newValue
                appState.bottleStatuses[idx] = BottleStatus(
                    bottle: updated,
                    isAccessibleOnDisk: appState.bottleStatuses[idx].isAccessibleOnDisk
                )
            }
        )
    }

    private func steamOptionBinding(
        for bottle: Bottle,
        _ keyPath: WritableKeyPath<SteamBottleOptions, Bool>,
        default defaultValue: Bool
    ) -> Binding<Bool> {
        Binding(
            get: {
                let current = appState.bottleStatuses.first(where: { $0.bottle.id == bottle.id })?.bottle.configuration.steamOptions
                    ?? bottle.configuration.steamOptions
                return current?[keyPath: keyPath] ?? defaultValue
            },
            set: { newValue in
                guard let idx = appState.bottleStatuses.firstIndex(where: { $0.bottle.id == bottle.id }) else { return }
                var updated = appState.bottleStatuses[idx].bottle
                var options = updated.configuration.steamOptions ?? SteamBottleOptions()
                options[keyPath: keyPath] = newValue
                updated.configuration.steamOptions = options
                appState.bottleStatuses[idx] = BottleStatus(
                    bottle: updated,
                    isAccessibleOnDisk: appState.bottleStatuses[idx].isAccessibleOnDisk
                )
            }
        )
    }
}
