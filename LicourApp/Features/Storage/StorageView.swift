import SwiftUI
import LicourCore

struct StorageView: View {
    let appState: LicourAppState

    private var cleanup: CleanupService { CleanupService(paths: appState.paths) }

    var body: some View {
        List {
            Section("Bottles") {
                ForEach(appState.bottleStatuses) { status in
                    LabeledContent {
                        sizeLabel(appState.bottleSizes[status.id])
                    } label: {
                        Text(status.bottle.name)
                        Text(status.bottle.path.path).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Regenerable Caches") {
                ForEach(CleanupCache.allCases) { cache in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(cache == .installers ? String(localized: "Downloaded installers") : String(localized: "Game artwork cache"))
                            Text(cleanup.directory(for: cache).path).font(.caption).foregroundStyle(.secondary)
                            if let error = appState.cacheScanErrors[cache] {
                                Text(error).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        sizeLabel(appState.cacheSizes[cache])
                        Button("Clear") { Task { await update(clearing: cache) } }
                            .disabled(appState.isScanningStorage || appState.isBusy || appState.isProvisioningSteam || (appState.cacheSizes[cache] ?? 0) == 0)
                    }
                }
            }
        }
        .navigationTitle("Storage")
        .toolbar {
            Button("Refresh", systemImage: "arrow.clockwise") { Task { await update() } }
                .disabled(appState.isScanningStorage)
        }
        .task(id: appState.bottleStatuses) { await update() }
    }

    private func sizeLabel(_ bytes: Int64?) -> some View {
        Text(bytes.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—")
            .monospacedDigit()
    }

    private func update(clearing cache: CleanupCache? = nil) async {
        guard !appState.isScanningStorage else { return }
        if cache != nil, appState.isBusy || appState.isProvisioningSteam { return }
        appState.isScanningStorage = true
        defer { appState.isScanningStorage = false }
        let cleanup = cleanup
        let bottles = appState.bottleStatuses.filter(\.isAccessibleOnDisk).map(\.bottle)
        if let cache {
            do {
                try await Task.detached { try cleanup.clear(cache) }.value
                appState.lastError = nil
                appState.statusMessage = String(localized: "Cache cleared.")
            } catch {
                appState.lastError = error.localizedDescription.forDisplay
            }
        }
        (appState.bottleSizes, appState.cacheSizes, appState.cacheScanErrors) = await Task.detached(priority: .utility) {
            var bottleSizes: [UUID: Int64] = [:]
            var cacheSizes: [CleanupCache: Int64] = [:]
            var cacheErrors: [CleanupCache: String] = [:]
            for bottle in bottles { bottleSizes[bottle.id] = try? CleanupService.size(of: bottle.path) }
            for cache in CleanupCache.allCases {
                do { cacheSizes[cache] = try cleanup.bytes(in: cache) }
                catch { cacheErrors[cache] = error.localizedDescription.forDisplay }
            }
            return (bottleSizes, cacheSizes, cacheErrors)
        }.value
    }
}
