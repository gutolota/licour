import Foundation
import Testing
@testable import LicourCore

@Suite
struct EngineManagerTests {
    private func repoRecipesDirectory() throws -> URL {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let found = RecipeStore.defaultRecipesDirectory(startingFrom: testFileURL.deletingLastPathComponent())
        return try #require(found, "Expected to locate repository Recipes/ directory")
    }

    @Test
    func importsSplitRendererAndPreservesLayerOnInvalidReplacement() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        let renderer = temp.appendingPathComponent("Steam.app/Contents/SharedSupport/renderer/d3dmetal")
        let modules = ["wine/x86_64-unix/dxgi.so", "wine/x86_64-unix/d3d12.so",
                       "wine/x86_64-windows/dxgi.dll", "wine/x86_64-windows/d3d12.dll"]
        for path in modules + ["external/D3DMetal.framework/D3DMetal", "external/libd3dshared.dylib"] {
            let file = renderer.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(path.utf8).write(to: file)
        }
        // Sikarugir Unix modules point back into external/, not to a flat sibling.
        let unixModule = renderer.appendingPathComponent(modules[1])
        try fm.removeItem(at: unixModule)
        try fm.createSymbolicLink(atPath: unixModule.path, withDestinationPath: "../../external/libd3dshared.dylib")
        let manager = EngineManager(paths: LicourPaths(baseDirectory: temp.appendingPathComponent("data")))
        let layer = try await manager.importD3DMetal(from: temp.appendingPathComponent("Steam.app"))
        for path in modules {
            #expect(try Data(contentsOf: layer.appendingPathComponent(path)) == Data((path == modules[1] ? "external/libd3dshared.dylib" : path).utf8))
        }
        try Data().write(to: renderer.appendingPathComponent(modules[0]))
        await #expect(throws: (any Error).self) { try await manager.importD3DMetal(from: renderer) }
        #expect(try Data(contentsOf: layer.appendingPathComponent(modules[0])) == Data(modules[0].utf8))
    }

    @Test
    func downloadsPinnedArchiveAndInstallsOnlyItsD3DMetalLayer() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("licour-d3d-download-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: temp) }
        let inner = "Template.app/Contents/SharedSupport/renderer/d3dmetal"
        try SteamIntegrationTests.writeFakeD3DMetalRenderer(at: temp.appendingPathComponent("src/\(inner)"))
        try Data("dxmt".utf8).write(to: temp.appendingPathComponent("src/Template.app/Contents/other.dll"))
        let archive = temp.appendingPathComponent("Template.tar.xz")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-cJf", archive.path, "-C", temp.appendingPathComponent("src").path, "Template.app"]
        try tar.run()
        tar.waitUntilExit()
        let manager = EngineManager(paths: LicourPaths(baseDirectory: temp.appendingPathComponent("data")))
        let sha = try await manager.computeSHA256Hex(fileURL: archive)
        func source(_ digest: String) -> D3DMetalDownloadSource {
            D3DMetalDownloadSource(url: archive, sha256: digest, archivePath: inner, version: "test",
                                   licenseURL: URL(string: "https://example.invalid/License.pdf")!)
        }

        await #expect(throws: EngineManagerError.self) { try await manager.installD3DMetal(from: source(String(repeating: "0", count: 64))) }
        #expect(await manager.installedD3DMetalURL() == nil)

        let layer = try await manager.installD3DMetal(from: source(sha))
        #expect(await manager.installedD3DMetalURL() == layer)
        #expect(fm.fileExists(atPath: layer.appendingPathComponent("License.rtf").path))
        #expect(!fm.fileExists(atPath: layer.appendingPathComponent("other.dll").path))
    }

    /// Opt-in hardware test: `LICOUR_REAL_D3D12_DATA=<Licour data dir with an engine and D3DMetal>`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LICOUR_REAL_D3D12_DATA"] != nil))
    func realDirectX12ProbePassesOnlyWithD3DMetalLayer() async throws {
        let data = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["LICOUR_REAL_D3D12_DATA"]))
        let paths = LicourPaths(baseDirectory: data)
        let manager = EngineManager(paths: paths)
        let engine = try #require(try await manager.listEngines().first)
        let layer = try #require(await manager.installedD3DMetalURL())
        let bottles = BottleManager(paths: paths)
        let supervisor = WineProcessSupervisor(paths: paths)
        let bottle = try await bottles.createBottle(name: "D3D12 Probe \(UUID().uuidString.prefix(6))", engineID: engine.id)
        try await RecipeEngine(paths: paths, bottleManager: bottles, supervisor: supervisor)
            .initializePrefix(bottle: bottle, engine: engine)

        #expect(await D3D12Probe.run(in: bottle, engine: engine, layer: layer, supervisor: supervisor))
        let empty = data.appendingPathComponent("empty-layer-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        #expect(!(await D3D12Probe.run(in: bottle, engine: engine, layer: empty, supervisor: supervisor)))
    }

    @Test
    func importsSikarugirRuntimeSoEnginesSurviveRemovingSikarugir() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("licour-sik-runtime-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: temp) }
        let source = temp.appendingPathComponent("Sikarugir/Template")
        let app = source.appendingPathComponent("Template-1.0.27.app/Contents")
        for file in ["Frameworks/libgnutls.30.dylib", "SharedSupport/renderer/dxmt/wine/x86_64-windows/d3d11.dll",
                     "SharedSupport/renderer/dxvk/wine/x86_64-windows/d3d11.dll", "MacOS/Template"] {
            let url = app.appendingPathComponent(file)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.utf8).write(to: url)
        }
        let paths = LicourPaths(baseDirectory: temp.appendingPathComponent("data"))
        let manager = EngineManager(paths: paths)

        #expect(try await manager.importSikarugirRuntime(from: source) == ["Template-1.0.27.app"])
        #expect(try await manager.importSikarugirRuntime(from: source).isEmpty)
        try fm.removeItem(at: temp.appendingPathComponent("Sikarugir"))

        let copied = paths.sikarugirRuntimeDirectory.appendingPathComponent("Template-1.0.27.app/Contents")
        #expect(fm.fileExists(atPath: copied.appendingPathComponent("Frameworks/libgnutls.30.dylib").path))
        #expect(!fm.fileExists(atPath: copied.appendingPathComponent("SharedSupport/renderer/dxvk").path))
        #expect(!fm.fileExists(atPath: copied.appendingPathComponent("MacOS").path))
        #expect(paths.sikarugirTemplateApps(extraRoots: []).map(\.lastPathComponent) == ["Template-1.0.27.app"])

        let engine = InstalledEngine(id: "sik", name: "Sik", version: "11", kind: .wineCX, source: .localImport,
                                     rootURL: temp, wineBinaryURL: temp.appendingPathComponent("bin/wine"))
        let supervisor = WineProcessSupervisor(paths: paths)
        #expect(supervisor.resolveDXMTDirectory(for: engine, isSikarugirEngine: true)?.standardizedFileURL.path
            == copied.appendingPathComponent("SharedSupport/renderer/dxmt/wine").standardizedFileURL.path)
    }

    @Test
    func ensuresRuntimeFromPinnedArchiveWithoutAnySikarugirInstall() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("licour-runtime-dl-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: temp) }
        let app = "Template-9.app"
        for file in ["Frameworks/libgnutls.30.dylib", "SharedSupport/renderer/dxmt/wine/x86_64-windows/d3d11.dll",
                     "SharedSupport/renderer/d3dmetal/external/libd3dshared.dylib", "MacOS/Template"] {
            let url = temp.appendingPathComponent("src/\(app)/Contents/\(file)")
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.utf8).write(to: url)
        }
        let archive = temp.appendingPathComponent("Template.tar.xz")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-cJf", archive.path, "-C", temp.appendingPathComponent("src").path, app]
        try tar.run()
        tar.waitUntilExit()
        let paths = LicourPaths(baseDirectory: temp.appendingPathComponent("data"))
        let manager = EngineManager(paths: paths)
        let source = D3DMetalDownloadSource(url: archive, sha256: try await manager.computeSHA256Hex(fileURL: archive),
                                            archivePath: "\(app)/Contents/SharedSupport/renderer/d3dmetal", version: "t",
                                            licenseURL: URL(string: "https://example.invalid")!)
        let noLocal = temp.appendingPathComponent("no-sikarugir")

        try await manager.ensureSikarugirRuntime(source: source, localTemplateRoot: noLocal)

        let copied = paths.sikarugirRuntimeDirectory.appendingPathComponent("\(app)/Contents")
        #expect(fm.fileExists(atPath: copied.appendingPathComponent("Frameworks/libgnutls.30.dylib").path))
        #expect(fm.fileExists(atPath: copied.appendingPathComponent("SharedSupport/renderer/dxmt/wine/x86_64-windows/d3d11.dll").path))
        // Apple's D3DMetal is never installed without the user's license acceptance.
        #expect(!fm.fileExists(atPath: copied.appendingPathComponent("SharedSupport/renderer/d3dmetal").path))
        #expect(await manager.installedD3DMetalURL() == nil)
        // Second call is a no-op even if the archive is gone.
        try fm.removeItem(at: archive)
        try await manager.ensureSikarugirRuntime(source: source, localTemplateRoot: noLocal)
    }

    @Test
    func pinnedSikarugirSourceMatchesReleasedTemplate() {
        let source = D3DMetalDownloadSource.sikarugirTemplate
        #expect(source.url.host == "github.com")
        #expect(source.sha256.count == 64)
        #expect(source.archivePath.hasSuffix("/renderer/d3dmetal"))
        #expect(D3D12Probe.executable.count == 1024)
        #expect(D3D12Probe.executable.prefix(2) == Data("MZ".utf8))
    }

    @Test
    func loadsRealEnginesCatalog() throws {
        let recipesDir = try repoRecipesDirectory()
        let catalog = try EngineCatalogStore(recipesDirectory: recipesDir).loadCatalog()
        #expect(catalog.schemaVersion == 1)
        let ids = Set(catalog.entries.map(\.id))
        #expect(ids.contains("winecx-sikarugir-latest"))
        #expect(ids.contains("dxmt-latest"))

        let ms = try #require(catalog.entries.first { $0.id == "metalsharp-wine-16-arm64" })
        #expect(ms.sha256 == "6405412933e4043f94dcc1ed92ac1c6cd0674d5d6586edda8fdb640eea912a43")
        #expect(ms.downloadURL?.absoluteString
            == "https://github.com/metalsharp/MetalSharp-Wine/releases/download/v16.0/metalsharp-wine-16.0-arm64.tar.xz")
        #expect(ms.githubRepo == nil)  // pinned asset, never "latest"
        #expect(ms.license == "AGPL-3.0")
        #expect(ms.sourceURL?.absoluteString == "https://github.com/metalsharp/MetalSharp-Wine/tree/v16.0")
        let notice = try #require(ms.licenseNotice)
        #expect(notice.contains("AGPL-3.0"))
        #expect(notice.contains("https://github.com/metalsharp/MetalSharp-Wine/tree/v16.0"))
        #expect(notice.contains("not bundled"))
        #expect(ms.notes?.contains("AGPL-3.0") == true)
        // Entries without licence metadata have no notice.
        #expect(catalog.entries.first { $0.id == "dxmt-latest" }?.licenseNotice == nil)
    }

    /// A pinned catalog download with the wrong SHA-256 installs nothing and leaves no cached archive.
    @Test
    func catalogDownloadFailsClosedOnChecksumMismatch() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent("licour-pinned-dl-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: temp) }
        let bin = temp.appendingPathComponent("src/ms/bin")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        try Data(EngineArchitectureTests.arm64Header).write(to: bin.appendingPathComponent("wineserver"))
        try "#!/bin/sh\nexec \"$0-launcher\" \"$@\"\n".write(to: bin.appendingPathComponent("wine"), atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("wine").path)
        let archive = temp.appendingPathComponent("ms.tar.xz")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-cJf", archive.path, "-C", temp.appendingPathComponent("src").path, "ms"]
        try tar.run()
        tar.waitUntilExit()

        let paths = LicourPaths(baseDirectory: temp.appendingPathComponent("data"))
        let manager = EngineManager(paths: paths)
        let store = EngineCatalogStore(catalogURL: temp.appendingPathComponent("unused.json"))
        func entry(_ sha: String) -> EngineCatalogEntry {
            EngineCatalogEntry(id: "ms", name: "MS", version: "16.0", category: .engine, kind: .wineUpstream,
                               downloadURL: archive, sha256: sha)
        }

        await #expect(throws: EngineManagerError.self) {
            _ = try await manager.downloadAndInstall(entry: entry(String(repeating: "0", count: 64)), catalogStore: store)
        }
        #expect(try await manager.listEngines().isEmpty)
        #expect(!fm.fileExists(atPath: paths.cacheDirectory.appendingPathComponent("ms.tar.xz").path))

        let installed = try await manager.downloadAndInstall(entry: entry(try await manager.computeSHA256Hex(fileURL: archive)),
                                                             catalogStore: store)
        #expect(installed.architecture == .arm64)
        #expect(installed.source == .catalogDownload)
    }

    @Test
    func importRecordsEngineArchitectureFromMachOHeader() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("licour-arch-import-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }
        let manager = EngineManager(paths: LicourPaths(baseDirectory: tempRoot.appendingPathComponent("LicourData", isDirectory: true)))

        func makeEngine(_ name: String, wine: Data) throws -> URL {
            let bin = tempRoot.appendingPathComponent("\(name)/bin", isDirectory: true)
            try fm.createDirectory(at: bin, withIntermediateDirectories: true)
            let wineURL = bin.appendingPathComponent("wine")
            try wine.write(to: wineURL)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wineURL.path)
            return bin.deletingLastPathComponent()
        }

        let arm = try makeEngine("ms", wine: Data(EngineArchitectureTests.arm64Header))
        let armEngine = try await manager.importEngine(from: arm, name: "MS", version: "16.0", kind: .wineUpstream)
        #expect(armEngine.architecture == .arm64)
        #expect(try await manager.engine(id: armEngine.id)?.architecture == .arm64)

        let script = try makeEngine("sh", wine: Data("#!/bin/sh\necho fake-wine\n".utf8))
        let scriptEngine = try await manager.importEngine(from: script, name: "SH", version: "1", kind: .wineUpstream)
        #expect(scriptEngine.architecture == nil)
        #expect(scriptEngine.effectiveArchitecture == .x86_64)
    }

    @Test
    func importsEngineDirectoryAndTarGzArchiveAndInstallsDXMTAndD3DMetal() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("licour-engine-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        let paths = LicourPaths(baseDirectory: tempRoot.appendingPathComponent("LicourData", isDirectory: true))
        let manager = EngineManager(paths: paths)

        // Create fake WineCX tree
        let fakeEngineSrc = tempRoot.appendingPathComponent("WS12WineCX24", isDirectory: true)
        let binDir = fakeEngineSrc.appendingPathComponent("bin", isDirectory: true)
        try fm.createDirectory(at: binDir, withIntermediateDirectories: true)
        let wineScript = binDir.appendingPathComponent("wine", isDirectory: false)
        try "#!/bin/sh\necho fake-wine\n".write(to: wineScript, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wineScript.path)

        // Package into .tar.gz
        let archiveURL = tempRoot.appendingPathComponent("WS12WineCX24.tar.gz", isDirectory: false)
        let tarProc = Process()
        tarProc.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tarProc.arguments = ["-czf", archiveURL.path, "-C", tempRoot.path, "WS12WineCX24"]
        try tarProc.run()
        tarProc.waitUntilExit()
        #expect(tarProc.terminationStatus == 0)

        // Verify SHA-256 helper
        let digest = try await manager.computeSHA256Hex(fileURL: archiveURL)
        #expect(digest.count == 64)
        #expect(try await manager.verifySHA256(fileURL: archiveURL, expectedHex: digest))
        #expect(!(try await manager.verifySHA256(fileURL: archiveURL, expectedHex: String(repeating: "0", count: 64))))

        // Import from .tar.gz archive
        let importedFromTar = try await manager.importEngine(
            from: archiveURL,
            name: "WineCX",
            version: "24.0.7",
            kind: .wineCX
        )
        #expect(fm.isExecutableFile(atPath: importedFromTar.wineBinaryURL.path))
        #expect(!importedFromTar.supportsDXMT)

        // Verify persistence across a fresh EngineManager instance
        let reloadedManager = EngineManager(paths: paths)
        let listed = try await reloadedManager.listEngines()
        #expect(listed.count == 1)
        #expect(listed.first?.id == importedFromTar.id)

        // Install fake DXMT overlay
        let dxmtSrc = tempRoot.appendingPathComponent("dxmt-0.40", isDirectory: true)
        let dxmtWin = dxmtSrc.appendingPathComponent("x86_64-windows", isDirectory: true)
        let dxmtUnix = dxmtSrc.appendingPathComponent("x86_64-unix", isDirectory: true)
        try fm.createDirectory(at: dxmtWin, withIntermediateDirectories: true)
        try fm.createDirectory(at: dxmtUnix, withIntermediateDirectories: true)
        try Data("d3d11".utf8).write(to: dxmtWin.appendingPathComponent("d3d11.dll"))
        try Data("winemetal".utf8).write(to: dxmtWin.appendingPathComponent("winemetal.dll"))
        try Data("winemetal.so".utf8).write(to: dxmtUnix.appendingPathComponent("winemetal.so"))

        let withDXMT = try await reloadedManager.installDXMT(
            from: dxmtSrc,
            intoEngineID: importedFromTar.id,
            version: "0.40"
        )
        #expect(withDXMT.supportsDXMT)
        #expect(withDXMT.dxmtVersion == "0.40")
        // DXMT is stored as a separate layer; the engine's builtin d3d11 must stay untouched.
        let dxmtLayer = await reloadedManager.dxmtLayerURL(version: "0.40")
        #expect(fm.fileExists(atPath: dxmtLayer.appendingPathComponent("x86_64-windows/d3d11.dll").path))
        #expect(fm.fileExists(atPath: dxmtLayer.appendingPathComponent("x86_64-unix/winemetal.so").path))
        #expect(!fm.fileExists(atPath: withDXMT.libDirectoryURL.appendingPathComponent("wine/x86_64-unix/winemetal.so").path))

        // Import fake D3DMetal.framework
        let gptkSrc = tempRoot.appendingPathComponent("GPTK/redist/lib", isDirectory: true)
        let frameworkDir = gptkSrc.appendingPathComponent("D3DMetal.framework", isDirectory: true)
        try fm.createDirectory(at: frameworkDir, withIntermediateDirectories: true)
        try Data("binary".utf8).write(to: frameworkDir.appendingPathComponent("D3DMetal"))
        try Data("shared".utf8).write(to: gptkSrc.appendingPathComponent("libd3dshared.dylib"))

        for path in ["wine/x86_64-windows/dxgi.dll", "wine/x86_64-windows/d3d12.dll",
                     "wine/x86_64-unix/dxgi.so", "wine/x86_64-unix/d3d12.so"] {
            let file = gptkSrc.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(path.utf8).write(to: file)
        }
        let d3dmetalDest = try await reloadedManager.importD3DMetal(from: tempRoot.appendingPathComponent("GPTK"))
        #expect(fm.fileExists(atPath: d3dmetalDest.appendingPathComponent("D3DMetal.framework").path))
        #expect(fm.fileExists(atPath: d3dmetalDest.appendingPathComponent("libd3dshared.dylib").path))
        #expect(await reloadedManager.installedD3DMetalURL() == d3dmetalDest)
    }
}
