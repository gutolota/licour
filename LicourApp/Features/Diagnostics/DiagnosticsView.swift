import SwiftUI
import LicourCore

struct DiagnosticsView: View {
    @Bindable var appState: LicourAppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                runningProcessesSection
                liveLogsSection
                systemDoctorSection
                steamURLsSection
            }
            .padding(24)
        }
        .navigationTitle("Diagnóstico")
        .toolbar {
            ToolbarItem {
                Button("Executar Diagnóstico", systemImage: "arrow.clockwise") {
                    appState.refreshDiagnostics()
                    Task { await appState.refreshRuntimeState() }
                }
            }
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Diagnóstico & Processos")
                .font(.title2.bold())
            Text("Supervisor de processos isolados por bottle, console de logs Wine/DXMT/Steam ao vivo e checagens do macOS.")
                .foregroundStyle(.secondary)
        }
    }

    private var runningProcessesSection: some View {
        GroupBox("Processos em Execução (\(appState.runningProcesses.count))") {
            if appState.runningProcesses.isEmpty {
                Text("Nenhum processo Wine ativo no momento.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(appState.runningProcesses) { proc in
                        HStack(spacing: 10) {
                            Text(proc.isSteamClient ? "Steam Client" : "Jogo / App")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    proc.isSteamClient ? Color.blue.opacity(0.18) : Color.green.opacity(0.18),
                                    in: Capsule()
                                )
                            Text("\(proc.executableName) (PID \(String(proc.pid)))")
                                .font(.caption.monospaced())
                            Spacer()
                            Button("Encerrar") {
                                Task { await appState.terminateProcess(id: proc.id, force: false) }
                            }
                            .buttonStyle(.bordered)
                            Button("Forçar", role: .destructive) {
                                Task { await appState.terminateProcess(id: proc.id, force: true) }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var liveLogsSection: some View {
        GroupBox("Console de Logs ao Vivo (\(appState.filteredLogs.count))") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Picker("Bottle", selection: $appState.logFilterBottleID) {
                        Text("Todas as Bottles").tag(UUID?.none)
                        ForEach(appState.bottleStatuses) { status in
                            Text(status.bottle.name).tag(Optional(status.bottle.id))
                        }
                    }
                    .frame(width: 180)

                    Picker("Stream", selection: $appState.logFilterStream) {
                        Text("Todos").tag(LogStreamKind?.none)
                        Text("stdout").tag(Optional(LogStreamKind.stdout))
                        Text("stderr").tag(Optional(LogStreamKind.stderr))
                        Text("system").tag(Optional(LogStreamKind.system))
                    }
                    .frame(width: 130)

                    TextField("Filtrar texto...", text: $appState.logSearchQuery)
                        .textFieldStyle(.roundedBorder)

                    Button("Copiar") {
                        appState.copyFilteredLogsToPasteboard()
                    }
                    .buttonStyle(.bordered)
                    .disabled(appState.filteredLogs.isEmpty)

                    Button("Pasta Logs") {
                        appState.revealInFinder(appState.paths.logsDirectory)
                    }
                    .buttonStyle(.bordered)

                    Button("Limpar") {
                        Task { await appState.clearLogs() }
                    }
                    .buttonStyle(.bordered)
                }

                if appState.filteredLogs.isEmpty {
                    Text("Sem logs capturados para o filtro atual.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(appState.filteredLogs.suffix(200)) { entry in
                                Text("[\(entry.stream.rawValue.uppercased())] [\(entry.executableName):\(String(entry.pid))] \(entry.message)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(color(for: entry.stream))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .frame(height: 180)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var systemDoctorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Diagnóstico do Sistema")
                .font(.headline)

            if let report = appState.doctorReport {
                ForEach(report.checks) { check in
                    GroupBox {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                statusIcon(for: check.status)
                                Text(check.title)
                                    .font(.headline)
                                Spacer()
                            }
                            Text(check.summary)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if let remediation = check.remediation {
                                Text(remediation)
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private var steamURLsSection: some View {
        GroupBox("Eventos steam:// Recebidos (\(appState.incomingSteamURLs.count))") {
            if appState.incomingSteamURLs.isEmpty {
                Text("Nenhuma URL steam:// recebida nesta sessão.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(appState.incomingSteamURLs, id: \.self) { entry in
                        Text(entry)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func color(for stream: LogStreamKind) -> Color {
        switch stream {
        case .stdout: return .primary
        case .stderr: return .orange
        case .system: return .secondary
        }
    }

    @ViewBuilder
    private func statusIcon(for status: DoctorCheckStatus) -> some View {
        switch status {
        case .pass:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
        case .warning:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        case .fail:
            Image(systemName: "xmark.circle.fill")
                .foregroundStyle(.red)
        }
    }
}
