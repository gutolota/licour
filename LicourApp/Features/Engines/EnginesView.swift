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
                Button("Importar D3DMetal...", systemImage: "square.and.arrow.down") {
                    Task { await appState.importD3DMetalViaPanel() }
                }
                .disabled(appState.isBusy)

                Button("Atualizar", systemImage: "arrow.clockwise") {
                    Task { await appState.refreshRuntimeState() }
                }
            }
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Engines & Camadas Gráficas")
                .font(.title2.bold())
            Text("Base 100% open-source com WineCX + DXMT/DXVK por padrão, além de detecção e importação local opcional de D3DMetal/GPTK.")
                .foregroundStyle(.secondary)
        }
    }

    private var importControlsSection: some View {
        GroupBox("Importar Engine Local (.tar.xz / .tar.gz / Pasta)") {
            HStack(spacing: 10) {
                TextField("Nome", text: $appState.importEngineName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 180)
                TextField("Versão", text: $appState.importEngineVersion)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 110)
                Picker("Tipo", selection: $appState.importEngineKind) {
                    ForEach(EngineKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .frame(width: 210)
                Spacer()
                Button("Selecionar Arquivo / Pasta...") {
                    Task { await appState.importEngineViaPanel() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(appState.isBusy)
            }
        }
    }

    private var installedEnginesSection: some View {
        GroupBox("Engines Instalados no Licour (\(appState.installedEngines.count))") {
            if appState.installedEngines.isEmpty {
                Text("Nenhum engine instalado ainda. Baixe pelo catálogo abaixo ou importe um arquivo/pasta.")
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
                                    if engine.supportsDXMT {
                                        Text("DXMT \(engine.dxmtVersion ?? "ativo")")
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(.green.opacity(0.18), in: Capsule())
                                            .foregroundStyle(.green)
                                    }
                                }
                                Text(engine.wineBinaryURL.path)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Instalar DXMT Local...") {
                                Task { await appState.installLocalDXMTViaPanel(into: engine) }
                            }
                            .buttonStyle(.bordered)
                            .disabled(appState.isBusy)

                            Button("Finder") {
                                appState.revealInFinder(engine.rootURL)
                            }
                            .buttonStyle(.bordered)

                            Button("Remover", role: .destructive) {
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
        GroupBox("Catálogo Open-Source (\(appState.catalogEntries.count))") {
            VStack(alignment: .leading, spacing: 12) {
                if !appState.installedEngines.isEmpty {
                    HStack {
                        Text("Engine alvo para camadas DXMT:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Picker("Engine alvo", selection: $appState.selectedDXMTTargetEngineID) {
                            ForEach(appState.installedEngines) { engine in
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
                                Text(entry.githubRepo ?? "URL direta")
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
                        Button("Baixar e Instalar") {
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
        GroupBox("Camadas Locais & D3DMetal") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    LabeledContent("D3DMetal importado", value: appState.d3dmetalPath?.path ?? "Não importado (opcional)")
                    Spacer()
                    if let d3dmetalPath = appState.d3dmetalPath {
                        Button("Abrir no Finder") {
                            appState.revealInFinder(d3dmetalPath)
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button("Importar D3DMetal / GPTK...") {
                            Task { await appState.importD3DMetalViaPanel() }
                        }
                        .buttonStyle(.bordered)
                    }
                }

                Divider()

                Text("Engines locais detectados (\(appState.detectedEngines.count))")
                    .font(.subheadline.bold())
                if appState.detectedEngines.isEmpty {
                    Text("Nenhuma instalação local de CrossOver, Sikarugir ou Wineskin encontrada.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(appState.detectedEngines) { detected in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(detected.name)
                                    .font(.subheadline)
                                Text(detected.wineBinaryURL.path)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Importar para o Licour") {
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
