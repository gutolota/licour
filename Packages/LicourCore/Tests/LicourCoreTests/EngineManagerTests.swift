import Foundation
import Testing
@testable import LicourCore

@Suite
struct EngineManagerTests {
    @Test
    func runtimeImportValidatesBeforeReplacing() async throws {
        let fm = FileManager.default
        let temp = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: temp) }
        let root = temp.appendingPathComponent("package")
        let paths = LicourPaths(baseDirectory: temp.appendingPathComponent("data"))
        let manager = EngineManager(paths: paths)
        let libs = ["libinotify.0", "libfreetype.6", "libgnutls.30", "libSDL2-2.0.0",
                    "libnettle.8", "libhogweed.6", "libgmp.10", "libtasn1.6"].map { $0 + ".dylib" }
        let header = Data([0xcf, 0xfa, 0xed, 0xfe, 7, 0, 0, 1, 3, 0, 0, 0, 6, 0, 0, 0]) + Data(count: 16)
        try fm.createDirectory(at: root.appendingPathComponent("lib"), withIntermediateDirectories: true)
        for lib in libs { try header.write(to: root.appendingPathComponent("lib/" + lib)) }
        let components = try LicourRuntime.licenseFiles.map { name, files in
            let dir = root.appendingPathComponent("licenses/" + name)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for file in files { try Data(name.utf8).write(to: dir.appendingPathComponent(file)) }
            return ["name": name, "version": "1", "license": "MIT", "url": "https://example.org/src",
                    "sha256": String(repeating: "a", count: 64)]
        }
        let manifest = root.appendingPathComponent("RUNTIME.json")
        let json: [String: Any] = ["name": "licour-runtime", "architecture": "x86_64", "version": "1",
                                   "libraries": libs, "components": components]
        let data = try JSONSerialization.data(withJSONObject: json)
        try data.write(to: manifest)
        let first = try await manager.importRuntime(from: root)
        let second = try await manager.importRuntime(from: root)
        #expect(first == second)
        #expect(await manager.installedRuntime() == first)
        let marker = first.directory.appendingPathComponent("marker")
        try data.write(to: marker)
        let nested = first.directory.appendingPathComponent("nested")
        try fm.copyItem(at: root, to: nested)
        await #expect(throws: EngineManagerError.self) { try await manager.importRuntime(from: nested) }
        #expect(fm.fileExists(atPath: nested.path))
        for path in libs.map({ "lib/" + $0 }) + ["licenses/SDL2/LICENSE.txt"] {
            let file = root.appendingPathComponent(path)
            let original = try Data(contentsOf: file)
            try fm.removeItem(at: file)
            await #expect(throws: EngineManagerError.self) { try await manager.importRuntime(from: root) }
            try original.write(to: file)
        }
        try Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "x86_64", with: "arm64").utf8).write(to: manifest)
        await #expect(throws: EngineManagerError.self) { try await manager.importRuntime(from: root) }
        try data.write(to: manifest)
        await #expect(throws: EngineManagerError.self) { try await manager.importRuntime(from: manifest) }
        let file = root.appendingPathComponent("lib/libgmp.10.dylib")
        var arm = header
        arm[4] = 12
        try arm.write(to: file)
        await #expect(throws: EngineManagerError.self) { try await manager.importRuntime(from: root) }
        let outside = temp.appendingPathComponent("outside")
        try header.write(to: outside)
        try fm.removeItem(at: file)
        try fm.createSymbolicLink(at: file, withDestinationURL: outside)
        await #expect(throws: EngineManagerError.self) { try await manager.importRuntime(from: root) }
        #expect(try Data(contentsOf: outside) == header)
        try fm.removeItem(at: file)
        try header.write(to: file)
        await #expect(throws: CocoaError.self) {
            try await manager.importRuntime(from: root, copy: { source, destination in
                if source.lastPathComponent == "libgmp.10.dylib" { throw CocoaError(.fileWriteUnknown) }
                try FileManager.default.copyItem(at: source, to: destination)
            })
        }
        #expect(try Data(contentsOf: marker) == data)
        #expect(try fm.contentsOfDirectory(atPath: paths.layersDirectory.path) == ["frameworks"])
    }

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

    /// Isolated acceptance test using the actual release resources and a downloaded engine.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["LICOUR_VERIFY_BUNDLE"] != nil))
    func realBundledSteamEvaluation() async throws {
        let env = ProcessInfo.processInfo.environment
        let resources = URL(fileURLWithPath: try #require(env["LICOUR_VERIFY_BUNDLE"]))
        let paths = LicourPaths(baseDirectory: URL(fileURLWithPath: try #require(env["LICOUR_VERIFY_LAB"])))
        let manager = EngineManager(paths: paths)
        let bottles = BottleManager(paths: paths)
        try #require(try await bottles.listBottles().isEmpty)
        try #require(await manager.installedD3DMetalURL() == nil)
        try #require(await manager.installedRuntime() == nil)
        let engine = try #require(try await manager.listEngines().first { $0.isLicourWine })
        _ = try await manager.importRuntime(from: resources.appendingPathComponent("Runtime/licour-runtime-x86_64-1"))
        _ = try await manager.installBundledD3DMetal(from: resources.appendingPathComponent("D3DMetal"))
        let data = try Data(contentsOf: resources.appendingPathComponent("Recipes/bottles/steam.json"))
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "installer") // Never install or launch Steam in this test.
        let steam = try JSONDecoder().decode(BottleRecipe.self, from: JSONSerialization.data(withJSONObject: json))
        try #require(steam.installer == nil)
        let bottle = try await RecipeEngine(paths: paths).provisionBottle(from: steam, engine: engine)
        #expect(bottle.configuration.graphicsBackend == .d3dmetal)
        #expect(try await bottles.listBottles().first?.configuration.graphicsBackend == .d3dmetal)
        let empty = paths.baseDirectory.appendingPathComponent("empty-layer")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: false)
        #expect(!(await D3D12Probe.run(in: bottle, engine: engine, layer: empty,
                                      supervisor: WineProcessSupervisor(paths: paths))))
    }

    @Test
    func loadsRealEnginesCatalog() throws {
        let recipesDir = try repoRecipesDirectory()
        let catalog = try EngineCatalogStore(recipesDirectory: recipesDir).loadCatalog()
        #expect(catalog.schemaVersion == 1)
        let ids = Set(catalog.entries.map(\.id))
        #expect(ids.contains("winecx-sikarugir-latest"))
        #expect(ids.contains("dxmt-latest"))

        // The arm64 MetalSharp-Wine entry is present again, re-opened as a native-Steam enabler.
        let ms = try #require(catalog.entries.first { $0.id == "metalsharp-wine-16-arm64" })
        #expect(ms.sha256 == "df8a2f93ec853f5a87065ced30041900238e8be8a7bac155476d0621c8bd9dc1")
        #expect(ms.downloadURL?.absoluteString
            == "https://github.com/metalsharp/MetalSharp-Wine/releases/download/v16.0/MetalSharp-Wine-16.0-arm64.zip")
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

    /// Imports the MetalSharp-Wine `.app` bundle from a `.zip`, and rejects a zip whose entry escapes
    /// the destination (zip-slip) before extracting anything.
    @Test
    func importsZipAppBundleAndRejectsZipSlip() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("licour-zip-import-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }
        let paths = LicourPaths(baseDirectory: tempRoot.appendingPathComponent("LicourData", isDirectory: true))
        let manager = EngineManager(paths: paths)

        // A fake MetalSharp-Wine.app with a `bin/wine` arm64 Mach-O.
        let wineBin = tempRoot.appendingPathComponent("MetalSharp-Wine.app/Contents/SharedSupport/wine/bin/wine", isDirectory: false)
        try fm.createDirectory(at: wineBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(EngineArchitectureTests.arm64Header).write(to: wineBin)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: wineBin.path)

        let zipURL = tempRoot.appendingPathComponent("MetalSharp-Wine-16.0-arm64.zip", isDirectory: false)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--keepParent", tempRoot.appendingPathComponent("MetalSharp-Wine.app").path, zipURL.path]
        try ditto.run()
        ditto.waitUntilExit()
        #expect(ditto.terminationStatus == 0)

        let imported = try await manager.importEngine(from: zipURL, name: "MetalSharp-Wine", version: "16.0", kind: .wineUpstream)
        #expect(fm.isExecutableFile(atPath: imported.wineBinaryURL.path))
        #expect(imported.architecture == .arm64)

        // A zip with an entry that escapes the destination is rejected before anything is extracted.
        let slipWork = tempRoot.appendingPathComponent("slip", isDirectory: true)
        try fm.createDirectory(at: slipWork, withIntermediateDirectories: true)
        let slipZip = tempRoot.appendingPathComponent("slip.zip", isDirectory: false)
        let evilMarker = tempRoot.appendingPathComponent("evil.txt")
        try Data("evil".utf8).write(to: evilMarker)
        let zipProc = Process()
        zipProc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zipProc.arguments = ["-q", slipZip.path, "../evil.txt"]
        zipProc.currentDirectoryURL = slipWork
        try zipProc.run()
        zipProc.waitUntilExit()
        #expect(zipProc.terminationStatus == 0)

        await #expect(throws: EngineManagerError.self) {
            try await manager.importEngine(from: slipZip, name: "Slip", version: "1", kind: .wineUpstream)
        }
        // Only the successful import remains; the marker outside was never written through.
        #expect(try await manager.listEngines().count == 1)
        #expect(try Data(contentsOf: evilMarker) == Data("evil".utf8))
    }
}
