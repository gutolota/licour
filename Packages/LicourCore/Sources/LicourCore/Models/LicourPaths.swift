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

    /// Licour-owned copy of Sikarugir Template runtime files (Frameworks + bundled DXMT),
    /// so Sikarugir engines keep working after the Sikarugir app is removed.
    public var sikarugirRuntimeDirectory: URL {
        layersDirectory.appendingPathComponent("sikarugir-template", isDirectory: true)
    }

    /// Where the Sikarugir app installs its Templates.
    public static var sikarugirTemplateSourceDirectory: URL {
        URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/Sikarugir/Template", isDirectory: true)
    }

    /// Template `.app` bundles, Licour-owned copies first, newest version first within each root.
    public func sikarugirTemplateApps(extraRoots: [URL] = [LicourPaths.sikarugirTemplateSourceDirectory]) -> [URL] {
        ([sikarugirRuntimeDirectory] + extraRoots).flatMap { root in
            ((try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
                .filter { $0.pathExtension == "app" }
                .sorted { $0.lastPathComponent.compare($1.lastPathComponent, options: .numeric) == .orderedDescending }
        }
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
}
