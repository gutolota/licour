import Foundation

/// Centralizes default and custom filesystem locations used by Licour.
public struct LicourPaths: Sendable, Equatable {
    public let baseDirectory: URL

    public init(baseDirectory: URL? = nil) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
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
