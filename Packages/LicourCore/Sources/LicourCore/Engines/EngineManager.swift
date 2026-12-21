import CryptoKit
import Darwin
import Foundation

/// Errors raised by `EngineManager`.
public enum EngineManagerError: Error, LocalizedError, Sendable {
    case sourceNotFound(URL)
    case unsupportedArchiveFormat(String)
    case extractionFailed(status: Int32, details: String)
    case wineBinaryNotFound(URL)
    case engineNotFound(String)
    case invalidDXMTStructure(URL)
    case d3dmetalFrameworkNotFound(URL)
    case incompleteD3DMetal(URL)
    case checksumMismatch(expected: String, actual: String)
    case downloadFailed(statusCode: Int, url: URL)
    case invalidCatalogCategory(expected: EngineCatalogCategory, actual: EngineCatalogCategory)
    case invalidRuntime(URL, reason: String)
    case diskImageAttachFailed(URL, details: String)

    public var errorDescription: String? {
        switch self {
        case .sourceNotFound(let url):
            return "Source file or directory not found: \(url.path)"
        case .unsupportedArchiveFormat(let ext):
            return "Unsupported archive format for automatic extraction: .\(ext)"
        case .extractionFailed(let status, let details):
            return "Failed to extract archive (code \(status)): \(details)"
        case .wineBinaryNotFound(let url):
            return "Executable bin/wine or bin/wine64 not found in \(url.path)."
        case .engineNotFound(let id):
            return "Engine '\(id)' not found in the Licour index."
        case .invalidDXMTStructure(let url):
            return "Invalid DXMT layout at \(url.path): expected 'x86_64-windows' directory."
        case .incompleteD3DMetal(let url):
            return "Incomplete D3DMetal layer at \(url.path): expected framework binary and Windows/Unix DXGI and D3D12 modules."
        case .d3dmetalFrameworkNotFound(let url):
            return "D3DMetal.framework not found inside \(url.path)."
        case .checksumMismatch(let expected, let actual):
            return "SHA-256 mismatch (expected \(expected), got \(actual))."
        case .downloadFailed(let status, let url):
            return "Download failed (HTTP \(status)) for \(url.absoluteString)."
        case .invalidCatalogCategory(let expected, let actual):
            return "Catalog category mismatch: expected '\(expected.rawValue)', got '\(actual.rawValue)'."
        case .invalidRuntime(let url, let reason):
            return "Not a Licour runtime (scripts/build-runtime.sh output) at \(url.path): \(reason)."
        case .diskImageAttachFailed(let url, let details):
            return "Could not open the disk image \(url.path) (\(details)). If it asks you to accept Apple's licence, "
                + "open it in Finder, accept, and import the mounted volume in /Volumes instead."
        }
    }
}

/// Manages WineCX/Wine engines, DXMT overlays, and local D3DMetal imports.
public actor EngineManager {
    public nonisolated let paths: LicourPaths

    public init(paths: LicourPaths = LicourPaths()) {
        self.paths = paths
    }

    // MARK: - Persistence & Queries

    public func listEngines() throws -> [InstalledEngine] {
        try Self.readEngines(paths: paths)
    }

    /// Reads `engines.json` without going through the actor (used by `BottleManager`).
    nonisolated static func readEngines(paths: LicourPaths) throws -> [InstalledEngine] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: paths.enginesIndexFile.path) else {
            return []
        }
        let data = try Data(contentsOf: paths.enginesIndexFile)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([InstalledEngine].self, from: data)
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func engine(id: String) throws -> InstalledEngine? {
        try listEngines().first { $0.id == id }
    }

    private func requiredEngine(id: String) throws -> InstalledEngine {
        guard let selected = try engine(id: id) else { throw EngineManagerError.engineNotFound(id) }
        return selected
    }

    public func engineForNewBottle(id: String?) throws -> InstalledEngine? {
        if let id { return try requiredEngine(id: id) }
        return InstalledEngine.preferredForNewBottle(in: try listEngines())
    }

    /// Only an unbound bottle can use an implicit engine. A CLI override is a one-shot selection.
    public func launchEngine(for bottle: Bottle, overrideID: String? = nil) throws -> InstalledEngine {
        if let id = overrideID ?? bottle.configuration.engineID {
            let selected = try requiredEngine(id: id)
            try bottle.validateEngineArchitecture(selected.effectiveArchitecture)
            return selected
        }
        guard let fallback = InstalledEngine.implicitDefault(in: try listEngines(),
            architecture: bottle.configuration.effectiveEngineArchitecture) else {
            throw SteamIntegrationError.noEngineAvailable(bottle)
        }
        return fallback
    }

    private func saveEngines(_ engines: [InstalledEngine]) throws {
        try FileManager.default.createDirectory(at: paths.baseDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(engines)
        try data.write(to: paths.enginesIndexFile, options: .atomic)
    }

    // MARK: - Local Detection

    /// Performs a read-only scan for existing CrossOver, Sikarugir, or Wineskin Wine installations on disk.
    public func detectLocalEngines() -> [InstalledEngine] {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        var detected: [InstalledEngine] = []

        // 1. CrossOver (/Applications and ~/Applications)
        let crossoverCandidates = [
            URL(fileURLWithPath: "/Applications/CrossOver.app/Contents/SharedSupport/CrossOver", isDirectory: true),
            URL(fileURLWithPath: "\(home)/Applications/CrossOver.app/Contents/SharedSupport/CrossOver", isDirectory: true)
        ]
        for (idx, crossoverRoot) in crossoverCandidates.enumerated() {
            if let wineBin = findWineBinary(inRoot: crossoverRoot) {
                let hasDXMT = fm.fileExists(atPath: crossoverRoot.appendingPathComponent("lib/dxmt").path)
                let hasD3DMetal = fm.fileExists(atPath: crossoverRoot.appendingPathComponent("lib64/apple_gptk").path)
                    || fm.fileExists(atPath: crossoverRoot.appendingPathComponent("lib/apple_gptk").path)
                detected.append(
                    InstalledEngine(
                        id: idx == 0 ? "detected-crossover" : "detected-crossover-user",
                        name: idx == 0 ? "CrossOver (Local)" : "CrossOver (User)",
                        version: "detected",
                        kind: .wineCX,
                        source: .detectedLocal,
                        rootURL: crossoverRoot,
                        wineBinaryURL: wineBin,
                        supportsDXMT: hasDXMT,
                        supportsD3DMetal: hasD3DMetal
                    )
                )
            }
        }

        // 2. Sikarugir wrappers (`~/Applications/Sikarugir/*.app/Contents/SharedSupport/wine`)
        let sikarugirWrappersDir = URL(fileURLWithPath: "\(home)/Applications/Sikarugir", isDirectory: true)
        if let wrappers = try? fm.contentsOfDirectory(
            at: sikarugirWrappersDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for wrapper in wrappers where wrapper.pathExtension == "app" {
                let wineRoot = wrapper.appendingPathComponent("Contents/SharedSupport/wine", isDirectory: true)
                if let wineBin = findWineBinary(inRoot: wineRoot) {
                    let hasDXMT = checkDXMTInstalled(in: wineRoot)
                    let hasD3DMetal = fm.fileExists(
                        atPath: wrapper.appendingPathComponent("Contents/SharedSupport/renderer/d3dmetal/external/D3DMetal.framework").path
                    )
                    detected.append(
                        InstalledEngine(
                            id: "detected-wrapper-\(Self.slugify(wrapper.deletingPathExtension().lastPathComponent))",
                            name: "\(wrapper.deletingPathExtension().lastPathComponent) (Sikarugir Wrapper)",
                            version: "detected",
                            kind: .wineCX,
                            source: .detectedLocal,
                            rootURL: wineRoot,
                            wineBinaryURL: wineBin,
                            supportsDXMT: hasDXMT,
                            supportsD3DMetal: hasD3DMetal
                        )
                    )
                }
            }
        }

        // 2. Sikarugir / Wineskin Engines directories
        let engineDirs: [(prefix: String, dir: URL)] = [
            ("sikarugir", URL(fileURLWithPath: "\(home)/Library/Application Support/Sikarugir/Engines", isDirectory: true)),
            ("wineskin", URL(fileURLWithPath: "\(home)/Library/Application Support/Wineskin/Engines", isDirectory: true))
        ]

        for (prefix, dir) in engineDirs where fm.fileExists(atPath: dir.path) {
            guard let children = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for child in children {
                if let resolved = resolveEngineRoot(inside: child, maxDepth: 3) {
                    let hasDXMT = checkDXMTInstalled(in: resolved.rootURL)
                    detected.append(
                        InstalledEngine(
                            id: "detected-\(prefix)-\(Self.slugify(child.lastPathComponent))",
                            name: "\(child.lastPathComponent) (\(prefix.capitalized))",
                            version: "detected",
                            kind: .wineCX,
                            source: .detectedLocal,
                            rootURL: resolved.rootURL,
                            wineBinaryURL: resolved.wineBinaryURL,
                            supportsDXMT: hasDXMT,
                            supportsD3DMetal: false
                        )
                    )
                }
            }
        }

        return detected
    }

    // MARK: - Import / Extraction

    /// Imports an engine from a directory or archive (`.tar.xz`, `.tar.gz`, `.tgz`, `.tar`).
    public func importEngine(
        from sourceURL: URL,
        name: String,
        version: String,
        kind: EngineKind = .wineCX,
        source: EngineSource = .localImport
    ) throws -> InstalledEngine {
        try stageEngine(from: sourceURL, name: name, version: version, kind: kind,
                        source: source, catalogID: nil, dxmtArchive: nil)
    }

    private func stageEngine(from sourceURL: URL, name: String, version: String, kind: EngineKind,
                             source: EngineSource, catalogID: String?, dxmtArchive: URL?) throws -> InstalledEngine {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else {
            throw EngineManagerError.sourceNotFound(sourceURL)
        }

        try fm.createDirectory(at: paths.enginesDirectory, withIntermediateDirectories: true)

        let slug = Self.slugify("\(name)-\(version)")
        let uniqueSuffix = UUID().uuidString.prefix(6).lowercased()
        let engineID = "\(slug)-\(uniqueSuffix)"
        let destinationRoot = paths.enginesDirectory.appendingPathComponent(engineID, isDirectory: true)
        if fm.fileExists(atPath: destinationRoot.path) {
            try fm.removeItem(at: destinationRoot)
        }
        try fm.createDirectory(at: destinationRoot, withIntermediateDirectories: true)

        var isDir: ObjCBool = false
        fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir)

        do {
            if isDir.boolValue {
                let stageURL = destinationRoot.appendingPathComponent("imported", isDirectory: true)
                try fm.copyItem(at: sourceURL, to: stageURL)
            } else {
                try extractArchive(at: sourceURL, to: destinationRoot)
            }

            guard let resolved = resolveEngineRoot(inside: destinationRoot, maxDepth: 5) else {
                throw EngineManagerError.wineBinaryNotFound(destinationRoot)
            }

            let architecture = MachOArchitecture.detectEngine(wineBinary: resolved.wineBinaryURL)
            if let dxmtArchive {
                guard architecture == .x86_64 else {
                    throw EngineManagerError.invalidRuntime(resolved.rootURL, reason: "expected x86_64 Wine")
                }
                // Stage next to (never over) Wine's builtins. If either archive fails, no index entry
                // or shared DXMT layer is left behind or replaced under another running bottle.
                let layer = resolved.rootURL.appendingPathComponent("licour-dxmt", isDirectory: true)
                try fm.createDirectory(at: layer, withIntermediateDirectories: false)
                try extractArchive(at: dxmtArchive, to: layer)
                guard Self.licourDXMTDirectory(in: resolved.rootURL) != nil else {
                    throw EngineManagerError.invalidDXMTStructure(dxmtArchive)
                }
            }
            stripQuarantine(at: destinationRoot)
            let hasDXMT = dxmtArchive != nil || checkDXMTInstalled(in: resolved.rootURL)
            let engine = InstalledEngine(
                id: engineID,
                name: name,
                version: version,
                kind: kind,
                source: source,
                rootURL: resolved.rootURL,
                wineBinaryURL: resolved.wineBinaryURL,
                supportsDXMT: hasDXMT,
                supportsD3DMetal: false,
                architecture: architecture, catalogID: catalogID
            )

            var engines = try listEngines()
            engines.append(engine)
            try saveEngines(engines)
            return engine
        } catch {
            try? fm.removeItem(at: destinationRoot)
            throw error
        }
    }

    // MARK: - DXMT & D3DMetal Layers

    /// Installs DXMT (`x86_64-windows` + `x86_64-unix`) into an already imported engine.
    public func installDXMT(
        from sourceURL: URL,
        intoEngineID engineID: String,
        version: String
    ) throws -> InstalledEngine {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else {
            throw EngineManagerError.sourceNotFound(sourceURL)
        }
        var engines = try listEngines()
        guard let index = engines.firstIndex(where: { $0.id == engineID }) else {
            throw EngineManagerError.engineNotFound(engineID)
        }

        let tempExtract = fm.temporaryDirectory.appendingPathComponent("licour-dxmt-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempExtract) }

        let inspectRoot: URL
        var isDir: ObjCBool = false
        fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir)
        if isDir.boolValue {
            inspectRoot = sourceURL
        } else {
            try fm.createDirectory(at: tempExtract, withIntermediateDirectories: true)
            try extractArchive(at: sourceURL, to: tempExtract)
            inspectRoot = tempExtract
        }

        guard let winSrc = findDirectory(named: "x86_64-windows", inside: inspectRoot, maxDepth: 5) else {
            throw EngineManagerError.invalidDXMTStructure(sourceURL)
        }
        let archRoot = winSrc.deletingLastPathComponent()

        // DXMT lives in its own layer directory and is injected per launch (WINEDLLPATH_DXMT).
        // Never overwrite the engine's builtin d3d11/dxgi: Steam's CEF and other non-game
        // processes need them, and replacing them globally leaves Steam with a black window.
        let engine = engines[index]
        let layerWineDir = dxmtLayerURL(version: version)
        if fm.fileExists(atPath: layerWineDir.path) {
            try fm.removeItem(at: layerWineDir)
        }
        try fm.createDirectory(at: layerWineDir, withIntermediateDirectories: true)
        for arch in ["x86_64-windows", "i386-windows", "aarch64-windows", "x86_64-unix", "aarch64-unix"] {
            let src = archRoot.appendingPathComponent(arch, isDirectory: true)
            guard fm.fileExists(atPath: src.path) else { continue }
            try copyDirectoryContents(from: src, to: layerWineDir.appendingPathComponent(arch, isDirectory: true))
        }

        stripQuarantine(at: layerWineDir)
        var updated = engine
        updated.supportsDXMT = true
        updated.dxmtVersion = version
        engines[index] = updated
        try saveEngines(engines)
        return updated
    }

    /// Directory holding a DXMT layer (`<arch>-windows` / `<arch>-unix` subfolders), suitable for `WINEDLLPATH_DXMT`.
    public nonisolated func dxmtLayerURL(version: String) -> URL {
        paths.layersDirectory
            .appendingPathComponent("dxmt", isDirectory: true)
            .appendingPathComponent(version, isDirectory: true)
            .appendingPathComponent("wine", isDirectory: true)
    }

    /// Imports Apple's D3DMetal into `Engines/Layers/d3dmetal/` from the user's own copy of the Game
    /// Porting Toolkit (downloaded from developer.apple.com after accepting Apple's licence): the `.dmg`
    /// itself, its mounted volume, an extracted folder, or a wrapper that already contains it.
    /// Licour never downloads D3DMetal.
    public func importD3DMetal(from sourceURL: URL) throws -> URL {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else {
            throw EngineManagerError.sourceNotFound(sourceURL)
        }
        if sourceURL.pathExtension.lowercased() == "dmg" {
            return try withMountedDiskImage(sourceURL) { volume in
                if findDirectory(named: "D3DMetal.framework", inside: volume, maxDepth: 6) == nil,
                   let nested = findDiskImage(inside: volume, maxDepth: 2) {
                    // GPTK 2/3 put the redistributable files in a second image inside the download.
                    return try withMountedDiskImage(nested) { inner in
                        try importD3DMetalDirectory(inner, licenseRoots: [inner, volume])
                    }
                }
                return try importD3DMetalDirectory(volume, licenseRoots: [volume])
            }
        }
        return try importD3DMetalDirectory(sourceURL, licenseRoots: [sourceURL])
    }

    /// Called only after the user chooses the bundled game evaluation environment.
    /// Never replace a user's existing copy, even if it is incomplete or another install races us.
    public func installBundledD3DMetal(from source: URL) throws -> URL {
        try prepareLayerDirectories()
        let dest = paths.layersDirectory.appendingPathComponent("d3dmetal", isDirectory: true)
        if FileManager.default.fileExists(atPath: dest.path) {
            guard LicourRuntime.isDirectory(dest), Self.hasD3DMetalPayload(at: dest) else {
                throw EngineManagerError.incompleteD3DMetal(dest)
            }
            return dest
        }
        return try importD3DMetalDirectory(source, licenseRoots: [], bundled: true)
    }

    private func findDiskImage(inside root: URL, maxDepth: Int) -> URL? {
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        while let url = walker?.nextObject() as? URL {
            if walker?.level ?? 0 > maxDepth { walker?.skipDescendants(); continue }
            if url.pathExtension.lowercased() == "dmg" { return url }
        }
        return nil
    }

    /// Attaches `image` read-only and hidden from Finder, runs `body` with the mount point, then detaches.
    /// Images with an embedded licence agreement fail here on purpose: the user must accept Apple's
    /// licence themselves (in Finder), Licour never answers it.
    private func withMountedDiskImage<T>(_ image: URL, _ body: (URL) throws -> T) throws -> T {
        let fm = FileManager.default
        try fm.createDirectory(at: paths.cacheDirectory, withIntermediateDirectories: true)
        let mountPoint = paths.cacheDirectory.appendingPathComponent(".dmg-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: mountPoint) }
        let attach = try ProcessRunner.run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen", "-noverify",
                                                                "-mountpoint", mountPoint.path, image.path])
        guard attach.status == 0 else {
            let details = attach.stderrText
            throw EngineManagerError.diskImageAttachFailed(image, details: details.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        defer {
            for extra in [[], ["-force"]] {
                guard let detach = try? ProcessRunner.run("/usr/bin/hdiutil", ["detach", mountPoint.path, "-quiet"] + extra) else { break }
                if detach.status == 0 { break }
            }
        }
        return try body(mountPoint)
    }

    private func importD3DMetalDirectory(_ sourceURL: URL, licenseRoots: [URL], bundled: Bool = false) throws -> URL {
        let fm = FileManager.default

        let wrapperFramework = sourceURL.appendingPathComponent("Contents/SharedSupport/renderer/d3dmetal/external/D3DMetal.framework")
        let frameworkSrc: URL
        if sourceURL.lastPathComponent == "D3DMetal.framework" {
            frameworkSrc = sourceURL
        } else if fm.fileExists(atPath: wrapperFramework.path) {
            frameworkSrc = wrapperFramework
        } else if let found = findDirectory(named: "D3DMetal.framework", inside: sourceURL, maxDepth: 5) {
            frameworkSrc = found
        } else {
            throw EngineManagerError.d3dmetalFrameworkNotFound(sourceURL)
        }

        let external = frameworkSrc.deletingLastPathComponent()
        let renderer = external.lastPathComponent == "external" ? external.deletingLastPathComponent() : external
        let stage = paths.layersDirectory.appendingPathComponent(".d3dmetal-" + UUID().uuidString)
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: stage) }
        if external.lastPathComponent == "external" {
            // Preserve relative Wine module symlinks into external/, while exposing
            // the canonical framework path used by Licour's runtime checks.
            try fm.copyItem(at: external, to: stage.appendingPathComponent("external"))
            try fm.createSymbolicLink(atPath: stage.appendingPathComponent("D3DMetal.framework").path,
                                      withDestinationPath: "external/D3DMetal.framework")
        } else {
            try fm.copyItem(at: frameworkSrc, to: stage.appendingPathComponent("D3DMetal.framework"))
        }
        for (parent, name) in [(renderer, "libd3dshared.dylib"), (renderer, "wine"),
                               (renderer, "License.rtf"), (renderer, "Acknowledgements.rtf"),
                               (renderer, "x86_64-unix"), (renderer, "x86_64-windows")] {
            let item = parent.appendingPathComponent(name)
            if fm.fileExists(atPath: item.path) {
                try fm.copyItem(at: item, to: stage.appendingPathComponent(name))
            }
        }
        if !fm.fileExists(atPath: stage.appendingPathComponent("License.rtf").path),
           let license = licenseRoots.lazy.compactMap({ self.findFile(named: "License.rtf", inside: $0, maxDepth: 2) }).first {
            try fm.copyItem(at: license, to: stage.appendingPathComponent("License.rtf"))
        }
        guard Self.hasD3DMetalPayload(at: stage) else { throw EngineManagerError.incompleteD3DMetal(sourceURL) }
        stripQuarantine(at: stage)
        let d3dmetalDest = paths.layersDirectory.appendingPathComponent("d3dmetal", isDirectory: true)
        if bundled {
            for name in ["License.rtf", "Acknowledgements.rtf", "external/libd3dshared.dylib"] {
                let item = stage.appendingPathComponent(name)
                guard let info = try? item.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      info.isRegularFile == true, (info.fileSize ?? 0) > 0 else {
                    throw EngineManagerError.incompleteD3DMetal(sourceURL)
                }
            }
            guard renamex_np(stage.path, d3dmetalDest.path, UInt32(RENAME_EXCL)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } else if fm.fileExists(atPath: d3dmetalDest.path) {
            _ = try fm.replaceItemAt(d3dmetalDest, withItemAt: stage)
        } else {
            try fm.moveItem(at: stage, to: d3dmetalDest)
        }
        return d3dmetalDest
    }

    nonisolated static func hasD3DMetalPayload(at layer: URL) -> Bool {
        func hasPayload(_ url: URL) -> Bool {
            let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            return values?.isRegularFile == true && (values?.fileSize ?? 0) > 0
                && FileManager.default.isReadableFile(atPath: url.path)
        }
        let modules = ["x86_64-windows/dxgi.dll", "x86_64-windows/d3d12.dll",
                       "x86_64-unix/dxgi.so", "x86_64-unix/d3d12.so"]
        return hasPayload(layer.appendingPathComponent("D3DMetal.framework/D3DMetal")) &&
            [layer.appendingPathComponent("wine"), layer].contains { root in
                modules.allSatisfy { hasPayload(root.appendingPathComponent($0)) }
            }
    }

    private func prepareLayerDirectories() throws {
        let fm = FileManager.default
        for dir in [paths.baseDirectory, paths.enginesDirectory, paths.layersDirectory] {
            if !fm.fileExists(atPath: dir.path) {
                try fm.createDirectory(at: dir, withIntermediateDirectories: dir == paths.baseDirectory)
            }
            guard LicourRuntime.isDirectory(dir) else {
                throw EngineManagerError.invalidRuntime(dir, reason: "unsafe installation directory")
            }
        }
    }

    // MARK: - Licour runtime

    /// Accept only the trusted build output folder itself. The generic archive extractor cannot
    /// guarantee confinement. Manifest hashes describe source tarballs, not binary authenticity.
    @discardableResult
    public func importRuntime(from sourceURL: URL) throws -> InstalledRuntime {
        try importRuntime(from: sourceURL, copy: { try FileManager.default.copyItem(at: $0, to: $1) })
    }

    func importRuntime(from sourceURL: URL, copy: @Sendable (URL, URL) throws -> Void) throws -> InstalledRuntime {
        let fm = FileManager.default
        guard fm.fileExists(atPath: sourceURL.path) else { throw EngineManagerError.sourceNotFound(sourceURL) }
        let manifest = try LicourRuntime.validate(sourceURL, installed: false)
        try prepareLayerDirectories()

        let stage = paths.layersDirectory.appendingPathComponent(".runtime-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: stage) }
        for name in LicourRuntime.requiredLibraries {
            try copy(sourceURL.appendingPathComponent("lib/" + name), stage.appendingPathComponent(name))
        }
        try copy(sourceURL.appendingPathComponent(LicourRuntime.manifestFileName),
                 stage.appendingPathComponent(LicourRuntime.manifestFileName))
        for (name, files) in LicourRuntime.licenseFiles {
            let relative = "licenses/" + name
            let dir = stage.appendingPathComponent(relative)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for file in files {
                try copy(sourceURL.appendingPathComponent(relative + "/" + file), dir.appendingPathComponent(file))
            }
        }
        guard try LicourRuntime.validate(stage, installed: true) == manifest else {
            throw EngineManagerError.invalidRuntime(sourceURL, reason: "manifest changed while staging")
        }
        // Atomic swap: on failure the original never moved; on success defer removes the old tree.
        // Do not fall back to delete-then-move on volumes without swap support.
        let dest = paths.runtimeDirectory
        let replacing = fm.fileExists(atPath: dest.path)
        guard !replacing || LicourRuntime.isDirectory(dest) else {
            throw EngineManagerError.invalidRuntime(dest, reason: "unsafe runtime destination")
        }
        if replacing {
            var relationship = FileManager.URLRelationship.other
            try fm.getRelationship(&relationship, ofDirectoryAt: dest, toItemAt: sourceURL.resolvingSymlinksInPath())
            guard relationship == .other else {
                throw EngineManagerError.invalidRuntime(sourceURL, reason: "source inside existing installation")
            }
        }
        let flags = UInt32(replacing ? RENAME_SWAP : RENAME_EXCL)
        guard renamex_np(stage.path, dest.path, flags) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return InstalledRuntime(directory: dest, manifest: manifest)
    }

    /// The runtime in `Engines/Layers/frameworks`, if it is complete.
    public func installedRuntime() -> InstalledRuntime? {
        Self.installedRuntime(paths: paths)
    }

    nonisolated static func installedRuntime(paths: LicourPaths) -> InstalledRuntime? {
        let dir = paths.runtimeDirectory
        guard [paths.baseDirectory, paths.enginesDirectory, paths.layersDirectory].allSatisfy(LicourRuntime.isDirectory),
              let manifest = try? LicourRuntime.validate(dir, installed: true) else { return nil }
        return InstalledRuntime(directory: dir, manifest: manifest)
    }

    /// Returns the locally imported D3DMetal layer directory if present.
    public func installedD3DMetalURL() -> URL? {
        let dir = paths.layersDirectory.appendingPathComponent("d3dmetal", isDirectory: true)
        return Self.hasD3DMetalPayload(at: dir) ? dir : nil
    }

    // MARK: - Download & Checksum

    /// Computes and verifies a file's SHA-256 hex digest using streaming reads.
    public func verifySHA256(fileURL: URL, expectedHex: String) throws -> Bool {
        let actual = try computeSHA256Hex(fileURL: fileURL)
        return actual.lowercased() == expectedHex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public func computeSHA256Hex(fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 1024 * 1024)
            if chunk.isEmpty {
                return false
            }
            hasher.update(data: chunk)
            return true
        }) {}

        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func licourDXMTDirectory(in root: URL) -> URL? {
        let layer = root.appendingPathComponent("licour-dxmt/v0.80", isDirectory: true)
        let files = ["x86_64-unix/winemetal.so"] + ["x86_64-windows", "i386-windows"].flatMap { arch in
            ["d3d11.dll", "dxgi.dll", "winemetal.dll"].map { arch + "/" + $0 }
        }
        for name in files {
            let file = layer.appendingPathComponent(name)
            guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isReadableKey]),
                  info.isRegularFile == true, info.isReadable == true, (info.fileSize ?? 0) > 0 else { return nil }
        }
        return layer
    }

    private static let licourDXMT = EngineCatalogEntry(
        id: "dxmt-v0.80-builtin", name: "DXMT", version: "0.80", category: .dxmt, kind: .custom,
        downloadURL: URL(string: "https://github.com/3Shain/dxmt/releases/download/v0.80/dxmt-v0.80-builtin.tar.gz"),
        sha256: "8f260e36b5739e68f3bad613381441385c4dc7b85b78ba8de653d5a6a264529d")

    /// Downloads a catalog engine entry, optionally verifies SHA-256, and installs it.
    public func downloadAndInstall(
        entry: EngineCatalogEntry,
        catalogStore: EngineCatalogStore? = nil
    ) async throws -> InstalledEngine {
        guard entry.category == .engine else {
            throw EngineManagerError.invalidCatalogCategory(expected: .engine, actual: entry.category)
        }
        var dxmtArchive: URL?
        if entry.id == InstalledEngine.licourWineID {
            guard let pin = entry.sha256, pin.count == 64, pin.allSatisfy({ $0.isHexDigit }) else {
                throw EngineCatalogError.missingChecksum
            }
            dxmtArchive = try await downloadCatalogEntry(Self.licourDXMT, catalogStore: catalogStore)
        }
        let cachedFile = try await downloadCatalogEntry(entry, catalogStore: catalogStore)
        let resolvedVersion = Self.deriveVersion(entryVersion: entry.version, fileURL: cachedFile)
        // A second request can replace the cached layer while the actor awaits the Wine archive.
        if let dxmtArchive, let pin = Self.licourDXMT.sha256 {
            let actual = try computeSHA256Hex(fileURL: dxmtArchive)
            guard actual == pin else { throw EngineManagerError.checksumMismatch(expected: pin, actual: actual) }
        }
        return try stageEngine(
            from: cachedFile,
            name: entry.name,
            version: resolvedVersion,
            kind: entry.kind,
            source: .catalogDownload, catalogID: entry.id, dxmtArchive: dxmtArchive
        )
    }

    /// Downloads a DXMT catalog entry, verifies optional SHA-256, and installs it into an existing engine.
    public func downloadAndInstallDXMT(
        entry: EngineCatalogEntry,
        intoEngineID engineID: String,
        catalogStore: EngineCatalogStore? = nil
    ) async throws -> InstalledEngine {
        guard entry.category == .dxmt else {
            throw EngineManagerError.invalidCatalogCategory(expected: .dxmt, actual: entry.category)
        }
        let cachedFile = try await downloadCatalogEntry(entry, catalogStore: catalogStore)
        let resolvedVersion = Self.deriveVersion(entryVersion: entry.version, fileURL: cachedFile)
        return try installDXMT(from: cachedFile, intoEngineID: engineID, version: resolvedVersion)
    }

    private func downloadCatalogEntry(
        _ entry: EngineCatalogEntry,
        catalogStore: EngineCatalogStore?
    ) async throws -> URL {
        let store = catalogStore ?? EngineCatalogStore(catalogURL: paths.baseDirectory.appendingPathComponent("engines-catalog.json"))
        let remoteURL = try await store.resolveDownloadURL(for: entry)

        let fm = FileManager.default
        try fm.createDirectory(at: paths.cacheDirectory, withIntermediateDirectories: true)

        let (tempDownloadedURL, response) = try await URLSession.shared.download(from: remoteURL)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw EngineManagerError.downloadFailed(statusCode: http.statusCode, url: remoteURL)
        }

        let filename = remoteURL.lastPathComponent.isEmpty ? "\(entry.id).tar.xz" : remoteURL.lastPathComponent
        let cachedFile = paths.cacheDirectory.appendingPathComponent(filename, isDirectory: false)
        if fm.fileExists(atPath: cachedFile.path) {
            try fm.removeItem(at: cachedFile)
        }
        try fm.moveItem(at: tempDownloadedURL, to: cachedFile)

        if let expectedSHA = entry.sha256, !expectedSHA.isEmpty {
            let actualSHA = try computeSHA256Hex(fileURL: cachedFile)
            if actualSHA.lowercased() != expectedSHA.lowercased() {
                try? fm.removeItem(at: cachedFile)
                throw EngineManagerError.checksumMismatch(expected: expectedSHA, actual: actualSHA)
            }
        }

        return cachedFile
    }

    public func removeEngine(id: String, deleteFiles: Bool) throws {
        var engines = try listEngines()
        guard let index = engines.firstIndex(where: { $0.id == id }) else {
            throw EngineManagerError.engineNotFound(id)
        }
        let removed = engines.remove(at: index)
        try saveEngines(engines)

        if deleteFiles {
            let engineContainer = paths.enginesDirectory.appendingPathComponent(removed.id, isDirectory: true)
            if FileManager.default.fileExists(atPath: engineContainer.path) {
                try FileManager.default.removeItem(at: engineContainer)
            }
        }
    }

    // MARK: - Helpers

    private func extractArchive(at archiveURL: URL, to destination: URL) throws {
        let lowerName = archiveURL.lastPathComponent.lowercased()
        let process = Process()
        var env = ProcessInfo.processInfo.environment
        let existingPath = env["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
        process.environment = env

        if lowerName.hasSuffix(".tar.xz") || lowerName.hasSuffix(".txz") ||
            lowerName.hasSuffix(".tar.gz") || lowerName.hasSuffix(".tgz") ||
            lowerName.hasSuffix(".tar.bz2") || lowerName.hasSuffix(".tar") {
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
            process.arguments = ["-xf", archiveURL.path, "-C", destination.path]
        } else if lowerName.hasSuffix(".zip") {
            try extractZip(at: archiveURL, to: destination)
            return
        } else if lowerName.hasSuffix(".tar.7z") || lowerName.hasSuffix(".7z") {
            let sevenZipCandidates = ["/opt/homebrew/bin/7zz", "/opt/homebrew/bin/7z", "/usr/local/bin/7zz", "/usr/local/bin/7z"]
            guard let bin = sevenZipCandidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
                throw EngineManagerError.unsupportedArchiveFormat("7z (install p7zip/sevenzip via Homebrew or extract before importing)")
            }
            process.executableURL = URL(fileURLWithPath: bin)
            process.arguments = ["x", archiveURL.path, "-o\(destination.path)", "-y"]
        } else {
            throw EngineManagerError.unsupportedArchiveFormat(archiveURL.pathExtension)
        }

        let result = try ProcessRunner.run(process.executableURL!.path, process.arguments ?? [], environment: env)
        if result.status != 0 {
            throw EngineManagerError.extractionFailed(status: result.status, details: result.stderrText)
        }
    }

    /// Extracts a `.zip` archive into `destination` using `/usr/bin/ditto -x -k`, which preserves the
    /// `.app` bundle layout, symlinks and permissions. Entry names are listed and validated first so a
    /// crafted archive can never write outside `destination` (zip-slip: absolute paths or `..` components).
    private func extractZip(at archiveURL: URL, to destination: URL) throws {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: "/usr/bin/ditto") else {
            throw EngineManagerError.unsupportedArchiveFormat("zip (ditto unavailable)")
        }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)

        if fm.isExecutableFile(atPath: "/usr/bin/zipinfo") {
            let list = try ProcessRunner.run("/usr/bin/zipinfo", ["-1", archiveURL.path])
            guard list.status == 0 else {
                throw EngineManagerError.extractionFailed(status: list.status, details: list.stderrText)
            }
            let text = list.stdoutText
            for rawName in text.split(separator: "\n", omittingEmptySubsequences: true) {
                let name = String(rawName)
                if name.hasPrefix("/") || rawName.split(separator: "/").contains(where: { $0 == ".." }) {
                    throw EngineManagerError.extractionFailed(status: 1, details: "zip entry escapes the destination: \\(name)")
                }
            }
        }

        let extract = try ProcessRunner.run("/usr/bin/ditto", ["-x", "-k", archiveURL.path, destination.path])
        if extract.status != 0 {
            throw EngineManagerError.extractionFailed(status: extract.status, details: extract.stderrText)
        }
    }

    private func resolveEngineRoot(inside directory: URL, maxDepth: Int) -> (rootURL: URL, wineBinaryURL: URL)? {
        if let direct = findWineBinary(inRoot: directory) {
            return (directory, direct)
        }
        guard maxDepth > 0 else { return nil }
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        for child in children {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue {
                if let match = resolveEngineRoot(inside: child, maxDepth: maxDepth - 1) {
                    return match
                }
            }
        }
        return nil
    }

    private func findWineBinary(inRoot root: URL) -> URL? {
        let fm = FileManager.default
        let candidates = [
            root.appendingPathComponent("bin/wine", isDirectory: false),
            root.appendingPathComponent("bin/wine64", isDirectory: false),
            root.appendingPathComponent("bin/wineloader64", isDirectory: false)
        ]
        return candidates.first { fm.isExecutableFile(atPath: $0.path) }
    }

    private func checkDXMTInstalled(in engineRoot: URL) -> Bool {
        let fm = FileManager.default
        let x64Win = engineRoot.appendingPathComponent("lib/wine/x86_64-windows", isDirectory: true)
        return fm.fileExists(atPath: x64Win.appendingPathComponent("d3d11.dll").path)
            && fm.fileExists(atPath: x64Win.appendingPathComponent("winemetal.dll").path)
    }

    private func findDirectory(named targetName: String, inside root: URL, maxDepth: Int) -> URL? {
        let fm = FileManager.default
        if root.lastPathComponent == targetName {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue {
                return root
            }
        }
        guard maxDepth > 0 else { return nil }
        guard let children = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }

        for child in children {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue {
                if let match = findDirectory(named: targetName, inside: child, maxDepth: maxDepth - 1) {
                    return match
                }
            }
        }
        return nil
    }

    private func findFile(named targetName: String, inside root: URL, maxDepth: Int) -> URL? {
        let fm = FileManager.default
        let direct = root.appendingPathComponent(targetName)
        if fm.fileExists(atPath: direct.path) { return direct }
        guard maxDepth > 0, let children = try? fm.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return nil }
        for child in children where (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            if let match = findFile(named: targetName, inside: child, maxDepth: maxDepth - 1) { return match }
        }
        return nil
    }

    private func copyDirectoryContents(from sourceDir: URL, to destinationDir: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: destinationDir, withIntermediateDirectories: true)
        let items = try fm.contentsOfDirectory(at: sourceDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        for item in items {
            let target = destinationDir.appendingPathComponent(item.lastPathComponent)
            if fm.fileExists(atPath: target.path) {
                try fm.removeItem(at: target)
            }
            try fm.copyItem(at: item, to: target)
        }
    }

    private func stripQuarantine(at url: URL) {
        _ = try? ProcessRunner.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", url.path])
    }

    private static func deriveVersion(entryVersion: String, fileURL: URL) -> String {
        if entryVersion.lowercased() != "latest", !entryVersion.isEmpty {
            return entryVersion
        }
        var name = fileURL.lastPathComponent
        for suffix in [".tar.xz", ".tar.gz", ".tar.bz2", ".tar.7z", ".txz", ".tgz", ".tar", ".7z"] {
            if name.lowercased().hasSuffix(suffix) {
                name = String(name.dropLast(suffix.count))
                break
            }
        }
        if name.lowercased().hasPrefix("dxmt-") {
            return String(name.dropFirst(5))
        }
        return name.isEmpty ? entryVersion : name
    }

    private static func slugify(_ input: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let mapped = input.lowercased().unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(mapped)
            .split(separator: "-")
            .joined(separator: "-")
        return collapsed.isEmpty ? "engine" : collapsed
    }
}
