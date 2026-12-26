import SwiftUI
import LicourCore

struct EnginesView: View {
    @Bindable var appState: LicourAppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerSection
                importControlsSection
                installedEnginesSection
                catalogSection
                localLayersSection
            }
            .padding(24)
        }
        .navigationTitle("Engines")
        .toolbar {
            ToolbarItemGroup {
                Button("Import D3DMetal…", systemImage: "square.and.arrow.down") {
                    Task { await appState.importD3DMetalViaPanel() }
                }
                .disabled(appState.isBusy)

                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task { await appState.refreshRuntimeState() }
                }
            }
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Engines & Graphics Layers")
                .font(.title2.bold())
            Text("Use Licour Wine with DXMT, or enable Apple D3DMetal for DirectX 12 game evaluation.")
                .foregroundStyle(.secondary)
        }
    }

    private var importControlsSection: some View {
        GroupBox("Import Local Engine (.tar.xz / .tar.gz / Folder)") {
            HStack(spacing: 10) {
                TextField("Name", text: $appState.importEngineName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                TextField("Version", text: $appState.importEngineVersion)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                Picker("Type", selection: $appState.importEngineKind) {
                    ForEach(EngineKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .frame(width: 210)
                Spacer()
                Button("Choose File or Folder…") {
                    Task { await appState.importEngineViaPanel() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(appState.isBusy)
            }
        }
    }

    private var installedEnginesSection: some View {
        GroupBox("Engines Installed in Licour (\(appState.installedEngines.count))") {
            if appState.installedEngines.isEmpty {
                Text("No engines installed yet. Download one from the catalog below or import a file or folder.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(appState.installedEngines) { engine in
                        HStack(alignment: .center, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Text("\(engine.name) (\(engine.version))")
                                        .font(.headline)
                                    Text(engine.kind.rawValue)
                                        .font(.caption2.monospaced())
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.secondary.opacity(0.15), in: Capsule())
                                    Text(engine.effectiveArchitecture.displayName)
                                        .font(.caption2)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background((engine.effectiveArchitecture == .arm64 ? Color.orange : Color.secondary).opacity(0.15), in: Capsule())
                                    if engine.supportsDXMT {
                                        Text("DXMT \(engine.dxmtVersion ?? String(localized: "active"))")
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(.green.opacity(0.18), in: Capsule())
                                            .foregroundStyle(.green)
                                    }
                                }
                                Text(engine.wineBinaryURL.displayPath)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Install Local DXMT…") {
                                Task { await appState.installLocalDXMTViaPanel(into: engine) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(appState.isBusy)

                            Button("Finder") {
                                appState.revealInFinder(engine.rootURL)
                            }
                            .buttonStyle(.bordered)

                            Button("Remove", role: .destructive) {
                                Task { await appState.deleteEngine(engine) }
                            }
                            .buttonStyle(.bordered)
                        }
                        Divider()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var catalogSection: some View {
        GroupBox("Open-Source Catalog (\(appState.catalogEntries.count))") {
            VStack(alignment: .leading, spacing: 12) {
                if !appState.installedEngines.isEmpty {
                    HStack {
                        Text("Target engine for DXMT layers:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Target Engine", selection: $appState.selectedDXMTTargetEngineID) {
                            // DXMT layers are x86_64; arm64 engines bring their own ARM64EC DXMT.
                            ForEach(appState.installedEngines.filter { $0.effectiveArchitecture == .x86_64 }) { engine in
                                Text("\(engine.name) (\(engine.version))").tag(engine.id)
                            }
                        }
                        .frame(width: 260)
                    }
                }

                ForEach(appState.catalogEntries) { entry in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(entry.name)
                                    .font(.headline)
                                Text(entry.githubRepo ?? String(localized: "Direct URL"))
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            if let notes = entry.notes {
                                Text(notes)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("Download & Install") {
                            Task { await appState.downloadCatalogItem(entry) }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(appState.isBusy || (entry.category == .dxmt && appState.installedEngines.isEmpty))
                    }
                    Divider()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var localLayersSection: some View {
        GroupBox("Local Layers & D3DMetal") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    LabeledContent("Imported D3DMetal", value: appState.d3dmetalPath?.displayPath ?? String(localized: "Not imported (optional)"))
                    Spacer()
                    if let d3dmetalPath = appState.d3dmetalPath {
                        Button("Show in Finder") {
                            appState.revealInFinder(d3dmetalPath)
                        }
                        .buttonStyle(.bordered)
                    } else {
                        if appState.bundledD3DMetal != nil {
                            Button("Enable D3DMetal…") {
                                Task { await appState.offerBundledD3DMetal() }
                            }
                            .disabled(appState.isBusy || appState.isProvisioningSteam)
                        }
                        Button("Get GPTK from Apple…") {
                            appState.openGamePortingToolkitDownload()
                        }
                        .buttonStyle(.bordered)
                        Button("Import D3DMetal / GPTK…") {
                            Task { await appState.importD3DMetalViaPanel() }
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Divider()

                HStack {
                    LabeledContent("Wine runtime (x86_64)", value: appState.wineRuntime.map {
                        String(localized: "Licour runtime \($0.manifest.version)")
                    } ?? String(localized: "Not installed"))
                    Spacer()
                    if let runtime = appState.wineRuntime {
                        Button("Show in Finder") {
                            appState.revealInFinder(runtime.directory)
                        }
                        .buttonStyle(.bordered)
                    }
                    Button("Import Wine Runtime…") {
                        Task { await appState.importWineRuntimeViaPanel() }
                    }
                    .buttonStyle(.bordered)
                    .disabled(appState.isBusy)
                }
                Text("Extract the archive first. Select the folder containing RUNTIME.json.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Divider()

                HStack {
                    LabeledContent(
                        "ARM64EC Toolchain (Static v3)",
                        value: appState.staticV3ToolchainPath != nil
                            ? String(localized: "Installed (llvm-mingw)")
                            : String(localized: "Not installed (optional)")
                    )
                    Spacer()
                    if let tcPath = appState.staticV3ToolchainPath {
                        Button("Show in Finder") {
                            appState.revealInFinder(URL(fileURLWithPath: tcPath).deletingLastPathComponent())
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button(appState.isStaticV3Busy ? "Installing…" : "Install ARM64EC Toolchain") {
                            Task { await appState.installStaticV3Toolchain() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(appState.isBusy || appState.isStaticV3Busy)
                    }
                }
                if let msg = appState.staticV3StatusMessage {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider()

                Text("Detected Local Engines (\(appState.detectedEngines.count))")
                    .font(.subheadline.bold())
                if appState.detectedEngines.isEmpty {
                    Text("No local CrossOver, Sikarugir, or Wineskin installation found.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(appState.detectedEngines) { detected in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(detected.name)
                                    .font(.subheadline)
                                Text(detected.wineBinaryURL.displayPath)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Import into Licour") {
                                Task { await appState.importDetectedLocalEngine(detected) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(appState.isBusy)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
