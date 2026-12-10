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
        .navigationTitle("Diagnostics")
        .toolbar {
            ToolbarItem {
                Button("Run Diagnostics", systemImage: "arrow.clockwise") {
                    appState.refreshDiagnostics()
                    Task { await appState.refreshRuntimeState() }
                }
            }
        }
    }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Diagnostics & Processes")
                .font(.title2.bold())
            Text("Per-bottle process supervisor, live Wine/DXMT/Steam log console, and macOS checks.")
                .foregroundStyle(.secondary)
        }
    }

    private var runningProcessesSection: some View {
        GroupBox("Running Processes (\(appState.runningProcesses.count))") {
            if appState.runningProcesses.isEmpty {
                Text("No Wine processes are running.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(appState.runningProcesses) { proc in
                        HStack(spacing: 10) {
                            Text(proc.isSteamClient ? String(localized: "Steam Client") : String(localized: "Game / App"))
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    proc.isSteamClient ? Color.blue.opacity(0.18) : Color.green.opacity(0.18),
                                    in: Capsule()
                                )
                            Text("\(proc.executableName.forDisplay) (PID \(String(proc.pid)))")
                                .font(.caption.monospaced())
                            Spacer()
                            Button("Quit") {
                                Task { await appState.terminateProcess(id: proc.id, force: false) }
                            }
                            .buttonStyle(.bordered)
                            Button("Force Quit", role: .destructive) {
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
        GroupBox("Live Log Console (\(appState.filteredLogs.count))") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Picker("Bottle", selection: $appState.logFilterBottleID) {
                        Text("All Bottles").tag(UUID?.none)
                        ForEach(appState.bottleStatuses) { status in
                            Text(status.bottle.name).tag(Optional(status.bottle.id))
                        }
                    }
                    .frame(width: 180)

                    Picker("Stream", selection: $appState.logFilterStream) {
                        Text("All").tag(LogStreamKind?.none)
                        Text("stdout").tag(Optional(LogStreamKind.stdout))
                        Text("stderr").tag(Optional(LogStreamKind.stderr))
                        Text("system").tag(Optional(LogStreamKind.system))
                    }
                    .frame(width: 130)

                    TextField("Filter text…", text: $appState.logSearchQuery)
                        .textFieldStyle(.roundedBorder)

                    Button("Copy") {
                        appState.copyFilteredLogsToPasteboard()
                    }
                    .buttonStyle(.bordered)
                    .disabled(appState.filteredLogs.isEmpty)

                    Button("Logs Folder") {
                        appState.revealInFinder(appState.paths.logsDirectory)
                    }
                    .buttonStyle(.bordered)

                    Button("Clear") {
                        Task { await appState.clearLogs() }
                    }
                    .buttonStyle(.bordered)
                }

                if appState.filteredLogs.isEmpty {
                    Text("No logs captured for the current filter.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 8)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(appState.filteredLogs.suffix(200)) { entry in
                                Text(verbatim: "[\(entry.stream.rawValue.uppercased())] [\(entry.executableName):\(String(entry.pid))] \(entry.message)".forDisplay)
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
            Text("System Diagnostics")
                .font(.headline)

            if let report = appState.doctorReport {
                ForEach(report.checks) { check in
                    GroupBox {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                statusIcon(for: check.status)
                                Text(check.title.forDisplay)
                                    .font(.headline)
                                Spacer()
                            }
                            Text(check.summary.forDisplay)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            if let remediation = check.remediation {
                                Text(remediation.forDisplay)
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
        GroupBox("Received steam:// Events (\(appState.incomingSteamURLs.count))") {
            if appState.incomingSteamURLs.isEmpty {
                Text("No steam:// URLs received this session.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(appState.incomingSteamURLs, id: \.self) { entry in
                        Text(entry.forDisplay)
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
