import SwiftUI
import LicourCore

struct DiagnosticsView: View {
    @Bindable var appState: LicourAppState

    private func adjustment(_ action: Compatibility.Action) -> String {
        action == .tryDXMT ? "DXMT" : String(localized: "Disable synchronization")
    }

    private func helpPanel(_ session: LicourAppState.HelpSession) -> some View {
        GroupBox("Compatibility Help") {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: session.name).bold()
                Text(verbatim: session.message)
                if session.game {
                    Text("The observed process may be a launcher. Check the game itself. No automatic Steam restart.")
                    Text("For the overlay, open it, interact, close it and test Join Friend before confirming.")
                }
                if !session.confirmed {
                    switch session.signal {
                    case .missingRuntime:
                        Text("Missing libinotify. Import the extracted runtime in Engines.")
                    case .graphics:
                        Text("Graphics initialization error.")
                    case .sync:
                        Text("MSync initialization error.")
                    default: EmptyView()
                    }
                }
                if !session.game {
                    LabeledContent("Adjustments tried", value: "\(session.cycle.tried.count)/2")
                    if let applied = session.applied {
                        LabeledContent("This launch only", value: adjustment(applied))
                        if !session.confirmed && applied != session.saved {
                            Text("Confirming saves this adjustment for this file, engine version and bottle.")
                        }
                    }
                    if let saved = session.saved {
                        LabeledContent("Saved adjustment", value: adjustment(saved))
                    }
                    if let suggestion = session.suggestion {
                        LabeledContent("Relaunch once with", value: adjustment(suggestion))
                    }
                }
                HStack {
                    if session.waiting || session.checking {
                        ProgressView().controlSize(.small)
                    } else if session.observed && !session.confirmed {
                        Button("It worked") { appState.confirmHelp(session.id) }
                        if session.suggestion != nil {
                            Button("Try fix") { Task { await appState.retryHelp(session.id) } }
                        } else {
                            Button("It did not work") { appState.rejectHelp(session.id) }
                        }
                    }
                    if session.saved != nil {
                        Button("Forget adjustment") { appState.forgetHelp(session.id) }
                            .disabled(session.checking)
                    }
                    Button("Cancel") { appState.cancelHelp(session.id) }
                        .help("Stop helping without closing any apps.")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                if let session = appState.helpSession { helpPanel(session) }
                runningProcessesSection
                liveAOTSection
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

    private var liveAOTSection: some View {
        GroupBox("Live AOT Recompiler & Cache (\(appState.liveAOTCacheEntries.count) cached)") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(
                        appState.liveAOTToolchainAvailable ? "Daemon toolchain ready" : "Daemon toolchain not installed",
                        systemImage: appState.liveAOTToolchainAvailable ? "checkmark.circle.fill" : "exclamationmark.triangle"
                    )
                    .font(.caption)
                    .foregroundStyle(appState.liveAOTToolchainAvailable ? .green : .secondary)
                    Spacer()
                    Button("Sync GitHub Profiles") {
                        Task { await appState.syncCommunityAOTProfiles() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(appState.isBusy)
                    Button("Import Profile…") { appState.importCommunityAOTProfile() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("Refresh AOT") { appState.refreshLiveAOTState() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    Button("Clear All Cache") { appState.clearLiveAOTCache() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(appState.liveAOTCacheEntries.isEmpty)
                }

                HStack(spacing: 6) {
                    Image(systemName: "lock.shield")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(
                        appState.communityTelemetryConfig.isRemoteActive
                            ? "Community Telemetry: Enabled (anonymous RVAs only)"
                            : "Community Profiles: Auto-download from gutolota/licour-aot-profiles · Auto-upload disabled (manual GitHub share only)"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    if !appState.localCommunityProfiles.isEmpty {
                        Text("· \(appState.localCommunityProfiles.count) local profile(s)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                let activeSessions = appState.liveAOTStatusByBottle.values.flatMap(\.sessions)
                if !activeSessions.isEmpty {
                    ForEach(activeSessions) { sess in
                        HStack(spacing: 8) {
                            Image(systemName: "bolt.fill").foregroundStyle(.green)
                            Text("\(sess.module) (PID \(sess.macPID))")
                                .font(.caption.monospaced())
                            Text("\(sess.activeFunctions) fns · \(sess.loadedShards) shards · \(sess.state)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if appState.liveAOTCacheEntries.isEmpty {
                    Text("No cached modules yet. Enable Live AOT Recompiler on an ARM64 bottle and play a game to populate .licourcache automatically.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(appState.liveAOTCacheEntries) { entry in
                        HStack {
                            Text(entry.moduleName)
                                .font(.caption.monospaced())
                            Text("\(entry.compiledFunctions) native fns")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if entry.quarantinedFunctions > 0 {
                                Text("(\(entry.quarantinedFunctions) quarantined)")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            }
                            Spacer()
                            Text(entry.baseDLLExists ? "Tier 0 Ready" : "Shards Only")
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    (entry.baseDLLExists ? Color.green : Color.orange).opacity(0.16),
                                    in: Capsule()
                                )
                            Button("Share on GitHub…") {
                                appState.shareCommunityAOTProfileOnGitHub(for: entry)
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                            Button("Export Profile…") {
                                appState.exportCommunityAOTProfile(for: entry)
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                            Button("Clear") {
                                appState.clearLiveAOTCache(module: entry.moduleName)
                            }
                            .buttonStyle(.borderless)
                            .font(.caption)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
