import SwiftUI
import LicourCore

struct BottlesView: View {
    @Bindable var appState: LicourAppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection
                steamImportSection
                createBottleSection
                managedBottlesSection
                selectedBottleInspector
            }
            .padding(24)
        }
        .navigationTitle("Bottles")
        .alert("Move this bottle to Trash?", isPresented: $appState.showTrashConfirmation, presenting: appState.bottlePendingTrash) { bottle in
            Button("Move to Trash", role: .destructive) {
                Task { await appState.removeBottle(bottle, moveToTrash: true) }
            }
            Button("Cancel", role: .cancel) { }
        } message: { bottle in
            Text("The entire folder at \(bottle.path.path) will move to Trash, including local saves, installed games, and Steam login data. Close all Wine apps in this bottle first. Emptying Trash makes this permanent.")
        }
        .toolbar {
            ToolbarItem {
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { await appState.refreshRuntimeState() }
                }
            }
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Bottles")
                .font(.title2.bold())
            Text("Isolated Wine prefixes in ~/Library/Application Support/Licour/Bottles or a custom folder (e.g., an external SSD).")
                .foregroundStyle(.secondary)
        }
    }

    private var steamImportSection: some View {
        GroupBox("Existing Steam Bottle") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Button("Import Existing Bottle…") { appState.chooseSteamBottle() }
                        .disabled(appState.installedEngines.isEmpty)
                    if appState.installedEngines.isEmpty {
                        Button("Set Up an Engine") { appState.selectedSection = .engines }
                    } else {
                        Text("Select the folder containing drive_c. Games stay in place.")
                            .foregroundStyle(.secondary)
                    }
                }
                if let folder = appState.steamImportFolder {
                    Text(folder.displayPath).font(.caption.monospaced()).textSelection(.enabled)
                    TextField("Bottle name", text: $appState.steamImportName)
                    Picker("Engine", selection: $appState.steamImportEngineID) {
                        Text("Choose the original engine").tag("")
                        ForEach(appState.installedEngines) { engine in
                            Text("\(engine.name) \(engine.version) · \(engine.effectiveArchitecture.displayName)" +
                                 (appState.steamImportSuggestion == engine.id ? " (detected)" : "")).tag(engine.id)
                        }
                    }
                    Text("Use only a trusted prefix and its original engine. Launching with a different Wine version can change the prefix.")
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Cancel") { appState.steamImportFolder = nil }
                        Button("Import and Scan") { Task { await appState.confirmSteamImport() } }
                            .buttonStyle(.borderedProminent)
                            .disabled(appState.steamImportEngineID.isEmpty || appState.steamImportName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .disabled(appState.isBusy)
        }
    }

    private var createBottleSection: some View {
        GroupBox("New Bottle") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    TextField("Bottle name (e.g., Main Steam)", text: $appState.newBottleName)
                        .textFieldStyle(.roundedBorder)

                    Picker("Recipe", selection: $appState.selectedRecipeID) {
                        Text("Empty").tag("")
                        ForEach(appState.bottleRecipes) { recipe in
                            Text(recipe.name).tag(recipe.id)
                        }
                    }
                    .frame(width: 160)

                    Picker("Engine", selection: $appState.selectedCreateEngineID) {
                        if appState.installedEngines.isEmpty {
                            Text("None Installed").tag("")
                        } else {
                            ForEach(appState.installedEngines) { engine in
                                Text("\(engine.name) (\(engine.version)) — \(engine.effectiveArchitecture.displayName)").tag(engine.id)
                            }
                        }
                    }
                    .frame(width: 210)
                }

                if appState.installedEngines.first(where: { $0.id == appState.selectedCreateEngineID })?.effectiveArchitecture == .arm64 {
                    Label("ARM64 + FEX: supports DXMT, bundled D3DMetal/DXVK, and Live AOT Recompiler.", systemImage: "bolt.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                let seedCandidates = appState.bottleStatuses
                    .filter { $0.isAccessibleOnDisk && appState.steamService.isSteamInstalled(in: $0.bottle) }
                    .map(\.bottle)
                if !seedCandidates.isEmpty {
                    HStack(spacing: 12) {
                        Picker("Base Layer (APFS)", selection: $appState.selectedSeedBottleID) {
                            Text("Fresh (empty)").tag(UUID?.none)
                            ForEach(seedCandidates) { src in
                                Text("Inherit Steam & data from \(src.name) (0 B)").tag(UUID?.some(src.id))
                            }
                        }
                        .frame(maxWidth: 420)
                        Text("Reuses Steam client, login & game AppData via APFS copy-on-write without touching Windows system files.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 12) {
                    Button("Choose Folder (SSD)…") {
                        appState.pickCustomBottleDirectory()
                    }
                    .buttonStyle(.bordered)

                    if let customDir = appState.customBottleDirectory {
                        Text(customDir.displayPath)
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Button("Use Default") {
                            appState.customBottleDirectory = nil
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    } else {
                        Text("Default location: \(appState.paths.bottlesDirectory.displayPath)")
                            .font(.caption.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }

                    Spacer()

                    Toggle("Initialize prefix (wineboot -u)", isOn: $appState.initializePrefixOnCreate)
                        .toggleStyle(.checkbox)

                    Button("Create Bottle") {
                        Task { await appState.createBottleFromForm() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(appState.newBottleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || appState.isBusy)
                }
            }
        }
    }

    private var managedBottlesSection: some View {
        GroupBox("Managed Bottles (\(appState.bottleStatuses.count))") {
            if appState.bottleStatuses.isEmpty {
                Text("No bottles created yet.")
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
                                        Text("External")
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(.blue.opacity(0.15), in: Capsule())
                                    }
                                    if let layer = BottleAssetReuseService.layerMetadata(for: bottle) {
                                        Text("Layered from \(layer.baseBottleName)")
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(.purple.opacity(0.15), in: Capsule())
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
                                Text(bottle.path.displayPath)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            Button(isSelected ? String(localized: "Selected") : String(localized: "Configure")) {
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
            GroupBox("Settings & Actions — \(bottle.name)") {
                VStack(alignment: .leading, spacing: 14) {
                    if !status.isAccessibleOnDisk {
                        Label("Bottle is not accessible on disk. Connect the external drive before editing or running.", systemImage: "externaldrive.badge.xmark")
                            .foregroundStyle(.orange)
                            .font(.caption)
                    }

                    HStack(spacing: 16) {
                        Picker("Engine", selection: engineBinding(for: bottle)) {
                            Text("Automatic").tag("")
                            ForEach(appState.installedEngines) { engine in
                                Text("\(engine.name) (\(engine.version)) — \(engine.effectiveArchitecture.displayName)").tag(engine.id)
                            }
                        }

                        Picker("Windows", selection: configBinding(for: bottle, \.windowsVersion)) {
                            ForEach(WindowsVersion.allCases) { ver in
                                Text(ver.displayName).tag(ver)
                            }
                        }
                    }

                    HStack(spacing: 16) {
                        Picker("Graphics Backend", selection: configBinding(for: bottle, \.graphicsBackend)) {
                            ForEach(GraphicsBackend.allCases) { backend in
                                Text(backend.displayName).tag(backend)
                            }
                        }

                        Picker("Synchronization", selection: configBinding(for: bottle, \.syncMode)) {
                            ForEach(SyncMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                    }

                    HStack(spacing: 20) {
                        Toggle("Metal HUD", isOn: configBinding(for: bottle, \.metalHUDEnabled))
                        Toggle("Retina (full resolution)", isOn: configBinding(for: bottle, \.retinaMode))
                            .help("Games see the display's real pixels instead of half resolution. Restart Steam after changing.")
                        Toggle("Automatic DPI", isOn: configBinding(for: bottle, \.retinaDPICompensation))
                            .disabled(!bottle.configuration.retinaMode)
                            .help("Use 192 DPI on a 2× Retina display and restore the previous DPI on a 1× display. Restart Steam after switching displays.")
                        Toggle("Isolate Steam Overlay by default", isOn: steamOptionBinding(for: bottle, \.disableOverlayByDefault, default: false))
                        Toggle("Disable CEF GPU (Steam)", isOn: steamOptionBinding(for: bottle, \.disableCEFGPUAcceleration, default: true))
                    }
                    .toggleStyle(.checkbox)
                    Text("Exit Steam and close all games and Wine apps before reopening to apply display changes. DPI affects the whole bottle and may not fix overlay scaling.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    let selectedEngineArch = appState.installedEngines.first(where: { $0.id == bottle.configuration.engineID })?.effectiveArchitecture
                    let isARM64Bottle = bottle.configuration.effectiveEngineArchitecture == .arm64 || selectedEngineArch == .arm64
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 12) {
                            Toggle("Live AOT Recompiler (Beta)", isOn: configBinding(for: bottle, \.liveAOTEnabled))
                                .toggleStyle(.checkbox)
                                .disabled(!isARM64Bottle)
                                .help("Compiles hot x86-64 game functions to native ARM64 in the background on E-cores while you play and saves them to .licourcache.")
                            if !isARM64Bottle {
                                Text("Requires an ARM64 (MetalSharp / FEX) engine")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            } else if !appState.liveAOTToolchainAvailable {
                                Text("Toolchain not found")
                                    .font(.caption2)
                                    .foregroundStyle(.orange)
                            }
                            Spacer()
                            Button("Clear AOT Cache") {
                                appState.clearLiveAOTCache()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(appState.liveAOTCacheEntries.isEmpty)
                        }
                        if isARM64Bottle,
                           let aotStatus = appState.liveAOTStatusByBottle[bottle.id],
                           let active = aotStatus.sessions.first {
                            Label(
                                "\(active.module) · \(active.activeFunctions) native ARM64 functions · \(active.loadedShards) shard(s) [\(active.state)]",
                                systemImage: "bolt.fill"
                            )
                            .font(.caption)
                            .foregroundStyle(.green)
                        } else if !appState.liveAOTCacheEntries.isEmpty {
                            let totalFns = appState.liveAOTCacheEntries.reduce(0) { $0 + $1.compiledFunctions }
                            Text("Persisted .licourcache: \(appState.liveAOTCacheEntries.count) module(s), \(totalFns) native functions ready for instant Tier 0 boot.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if isARM64Bottle {
                            HStack(spacing: 10) {
                                Text("Static Recompiler v3 (Experimental)")
                                    .font(.caption.bold())
                                if appState.staticV3ToolchainPath == nil {
                                    Text("Install ARM64EC Toolchain in Engines")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                                Spacer()
                                Button(appState.isStaticV3Busy ? "Working…" : "Recompile DLL / EXE…") {
                                    Task { await appState.chooseAndRecompileStaticV3(in: bottle) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(!status.isAccessibleOnDisk || appState.isStaticV3Busy || appState.staticV3ToolchainPath == nil)

                                Button("Restore Original…") {
                                    Task { await appState.chooseAndRestoreStaticV3(in: bottle) }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(!status.isAccessibleOnDisk || appState.isStaticV3Busy)
                            }
                            .padding(.top, 4)

                            if let v3Msg = appState.staticV3StatusMessage {
                                Text(v3Msg)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Divider()

                    HStack(spacing: 10) {
                        Button("Save Settings") {
                            if let latest = appState.bottleStatuses.first(where: { $0.bottle.id == bottle.id })?.bottle {
                                Task { await appState.saveBottleConfiguration(latest) }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!status.isAccessibleOnDisk)

                        Menu("Run .exe…") {
                            Button("Run with Compatibility Help…") {
                                Task { await appState.chooseAndRunExecutable(in: bottle, showHelp: true) }
                            }
                        } primaryAction: {
                            Task { await appState.chooseAndRunExecutable(in: bottle) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(!status.isAccessibleOnDisk)

                        if appState.steamService.isSteamInstalled(in: bottle) {
                            Button("Open Steam") {
                                Task { await appState.launchSteamClient(for: bottle) }
                            }
                            .buttonStyle(.bordered)
                        }

                        let reuseSources = appState.bottleStatuses
                            .filter { $0.isAccessibleOnDisk && $0.bottle.id != bottle.id && appState.steamService.isSteamInstalled(in: $0.bottle) }
                            .map(\.bottle)
                        if !reuseSources.isEmpty {
                            Menu("Reuse Steam & Data…") {
                                ForEach(reuseSources) { src in
                                    Button("Clone from \(src.name) (APFS, 0 B)") {
                                        Task { await appState.reuseBottleAssets(from: src, to: bottle) }
                                    }
                                }
                            }
                            .disabled(!status.isAccessibleOnDisk || appState.isBusy)
                            .help("Instantly reuses Steam client, login, and game AppData/shader caches via APFS copy-on-write without touching Windows system files.")
                        }

                        Menu("Maintenance") {
                            Button("Initialize / Repair Prefix (wineboot -u)") {
                                Task { await appState.repairBottlePrefix(bottle) }
                            }
                            Button("Stop wineserver (-k)") {
                                Task { await appState.shutdownBottleWineServer(bottle) }
                            }
                            Button("Show in Finder") {
                                appState.revealInFinder(bottle.path)
                            }
                        }

                        Spacer()

                        Menu("Remove") {
                            Button("Remove from Licour Index Only") {
                                Task { await appState.removeBottle(bottle, moveToTrash: false) }
                            }
                            Button("Move Bottle to Trash…", role: .destructive) {
                                appState.bottlePendingTrash = bottle
                                appState.showTrashConfirmation = true
                            }
                            .disabled(appState.runningProcesses.contains { $0.bottleID == bottle.id } || appState.isBusy)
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
