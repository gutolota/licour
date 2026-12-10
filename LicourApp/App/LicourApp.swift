import AppKit
import SwiftUI

@MainActor
final class LicourAppDelegate: NSObject, NSApplicationDelegate {
    var onOpenURLs: (([URL]) -> Void)?
    var didHandleStartupLaunch = false
    private var snapshotWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        if let flagIndex = args.firstIndex(of: "--export-snapshots"),
           flagIndex + 1 < args.count {
            let outputDir = URL(fileURLWithPath: args[flagIndex + 1], isDirectory: true)
            Task { @MainActor [weak self] in
                await self?.exportSnapshots(to: outputDir)
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        onOpenURLs?(urls)
    }

    private func exportSnapshots(to outputDir: URL) async {
        try? FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let snapshotState = LicourAppState()
        await snapshotState.refreshRuntimeState()

        let hosting = NSHostingController(
            rootView: ContentView(appState: snapshotState)
                .frame(width: 1060, height: 700)
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 700),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "Licour"
        window.contentViewController = hosting
        window.setContentSize(NSSize(width: 1060, height: 700))
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.snapshotWindow = window

        let targets: [(SidebarSection, String)] = [
            (.library, "01-library.png"),
            (.bottles, "02-bottles.png"),
            (.engines, "03-engines.png"),
            (.diagnostics, "04-diagnostics.png")
        ]

        for (section, filename) in targets {
            snapshotState.selectedSection = section
            try? await Task.sleep(nanoseconds: 350_000_000)
            renderWindow(window, to: outputDir.appendingPathComponent(filename, isDirectory: false))
        }

        // Light Mode library snapshot
        window.appearance = NSAppearance(named: .aqua)
        snapshotState.selectedSection = .library
        try? await Task.sleep(nanoseconds: 350_000_000)
        renderWindow(window, to: outputDir.appendingPathComponent("01-library-light.png", isDirectory: false))

        // Adaptive & HIG Logo Showcase snapshot
        let showcaseWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 980, height: 560),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        showcaseWindow.contentViewController = NSHostingController(rootView: LicourLogoShowcaseView())
        showcaseWindow.setContentSize(NSSize(width: 980, height: 560))
        showcaseWindow.center()
        showcaseWindow.makeKeyAndOrderFront(nil)
        try? await Task.sleep(nanoseconds: 300_000_000)
        renderWindow(showcaseWindow, to: outputDir.appendingPathComponent("05-logo-adaptive.png", isDirectory: false))

        NSApp.terminate(nil)
    }

    private func renderWindow(_ window: NSWindow, to targetURL: URL) {
        guard let view = window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()

        let bounds = view.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else {
            return
        }
        window.effectiveAppearance.performAsCurrentDrawingAppearance {
            if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = ctx
                NSColor.windowBackgroundColor.setFill()
                bounds.fill()
                NSGraphicsContext.restoreGraphicsState()
            }
        }
        view.cacheDisplay(in: bounds, to: rep)
        if let pngData = rep.representation(using: .png, properties: [:]) {
            try? pngData.write(to: targetURL, options: .atomic)
        }
    }
}

@main
struct LicourApp: App {
    @NSApplicationDelegateAdaptor(LicourAppDelegate.self) private var appDelegate
    private let appState = LicourAppState()

    var body: some Scene {
        WindowGroup("Licour") {
            ContentView(appState: appState)
                .frame(minWidth: 980, minHeight: 640)
                .onAppear {
                    appDelegate.onOpenURLs = { urls in
                        for url in urls {
                            appState.handleIncomingURL(url)
                        }
                    }
                }
                .onOpenURL { url in
                    appState.handleIncomingURL(url)
                }
                .task {
                    let args = CommandLine.arguments
                    guard !appDelegate.didHandleStartupLaunch,
                          !args.contains("--export-snapshots"),
                          let idx = args.firstIndex(of: "--launch-appid"),
                          idx + 1 < args.count,
                          let targetAppID = Int(args[idx + 1]) else {
                        return
                    }
                    appDelegate.didHandleStartupLaunch = true
                    await appState.refreshRuntimeState()
                    if let matched = appState.installedGames.first(where: { $0.manifest.appID == targetAppID }) {
                        await appState.launchInstalledGame(matched)
                    } else {
                        appState.lastError = String(localized: "Game with AppID \(targetAppID) not found for automatic launch.")
                    }
                }
        }
    }
}

struct ContentView: View {
    @Bindable var appState: LicourAppState

    var body: some View {
        NavigationSplitView {
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    LicourLogoView(variant: .adaptive, tint: .accentColor)
                        .frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Licour")
                            .font(.headline)
                            .lineLimit(1)
                        Text("WineCX • DXMT")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    Spacer(minLength: 0)
                }
                .help("L.I.C.O.U.R. — Layer for Integrated Compatibility Over Unified Runtimes")
                .padding(.horizontal, 14)
                .padding(.top, 10)

                List(SidebarSection.allCases, selection: $appState.selectedSection) { section in
                    HStack {
                        Label(LocalizedStringKey(section.rawValue), systemImage: section.systemImage)
                        Spacer()
                        if let count = badgeCount(for: section), count > 0 {
                            Text(String(count))
                                .font(.caption2.monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(.secondary.opacity(0.18), in: Capsule())
                        }
                    }
                    .tag(section)
                }
            }
            .navigationSplitViewColumnWidth(min: 205, ideal: 220, max: 250)
            .navigationTitle("Licour")
        } detail: {
            VStack(spacing: 0) {
                globalBanner
                Group {
                    switch appState.selectedSection {
                    case .library:
                        LibraryView(appState: appState)
                    case .bottles:
                        BottlesView(appState: appState)
                    case .storage:
                        StorageView(appState: appState)
                    case .engines:
                        EnginesView(appState: appState)
                    case .diagnostics:
                        DiagnosticsView(appState: appState)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private var globalBanner: some View {
        if let busy = appState.busyMessage {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(busy.forDisplay)
                    .font(.caption)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.blue.opacity(0.12))
        } else if let error = appState.lastError {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(error.forDisplay)
                    .font(.caption)
                    .lineLimit(2)
                Spacer()
                Button("Close") {
                    appState.clearBannerMessages()
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.orange.opacity(0.14))
        } else if let status = appState.statusMessage {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(status.forDisplay)
                    .font(.caption)
                    .lineLimit(2)
                Spacer()
                Button("Close") {
                    appState.clearBannerMessages()
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.green.opacity(0.12))
        }
    }

    private func badgeCount(for section: SidebarSection) -> Int? {
        switch section {
        case .library: return appState.installedGames.isEmpty ? nil : appState.installedGames.count
        case .bottles: return appState.bottleStatuses.isEmpty ? nil : appState.bottleStatuses.count
        case .storage: return nil
        case .engines: return appState.installedEngines.isEmpty ? nil : appState.installedEngines.count
        case .diagnostics: return appState.runningProcesses.isEmpty ? nil : appState.runningProcesses.count
        }
    }
}
