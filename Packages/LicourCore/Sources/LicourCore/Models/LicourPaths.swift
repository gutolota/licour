import Foundation

/// Centralizes default and custom filesystem locations used by Licour.
public struct LicourPaths: Sendable, Equatable {
    public let baseDirectory: URL

    /// `LICOUR_HOME` (when `baseDirectory` is nil) points Licour at an isolated data directory,
    /// e.g. a lab copy that never touches `~/Library/Application Support/Licour`.
    public init(baseDirectory: URL? = nil, environment: [String: String] = ProcessInfo.processInfo.environment) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else if let home = environment["LICOUR_HOME"], !home.isEmpty {
            self.baseDirectory = URL(fileURLWithPath: (home as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            let appSupport = FileManager.default.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            ).first ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.baseDirectory = appSupport.appendingPathComponent("Licour", isDirectory: true)
        }
    }

    public var enginesDirectory: URL {
        baseDirectory.appendingPathComponent("Engines", isDirectory: true)
    }

    public var enginesIndexFile: URL {
        baseDirectory.appendingPathComponent("engines.json", isDirectory: false)
    }

    public var layersDirectory: URL {
        enginesDirectory.appendingPathComponent("Layers", isDirectory: true)
    }

    /// Licour's own x86_64 Wine runtime libraries (`scripts/build-runtime.sh`, imported with
    /// `licour engine import-runtime`). Always on the engines' library path.
    public var runtimeDirectory: URL {
        layersDirectory.appendingPathComponent("frameworks", isDirectory: true)
    }

    /// Copy of Sikarugir Template runtime files made by Licour 0.2.1/0.2.2. Still read so existing
    /// installs keep working, but never created or refreshed any more.
    public var legacySikarugirRuntimeDirectory: URL {
        layersDirectory.appendingPathComponent("sikarugir-template", isDirectory: true)
    }

    /// Template `.app` bundles inside the legacy copy, newest version first.
    public func legacySikarugirTemplateApps() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: legacySikarugirRuntimeDirectory, includingPropertiesForKeys: nil,
                                                        options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.pathExtension == "app" }
            .sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
    }

    public var bottlesDirectory: URL {
        baseDirectory.appendingPathComponent("Bottles", isDirectory: true)
    }

    public var bottlesIndexFile: URL {
        baseDirectory.appendingPathComponent("bottles.json", isDirectory: false)
    }

    public var logsDirectory: URL {
        baseDirectory.appendingPathComponent("Logs", isDirectory: true)
    }

    public var cacheDirectory: URL {
        baseDirectory.appendingPathComponent("Cache", isDirectory: true)
    }

    public var aotCacheDirectory: URL {
        cacheDirectory.appendingPathComponent("LiveAOT", isDirectory: true)
    }

    public var aotProfilesDirectory: URL {
        aotCacheDirectory.appendingPathComponent("profiles", isDirectory: true)
    }
}
