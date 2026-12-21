import Foundation
import Testing
@testable import LicourCore

/// Licour's own x86_64 Wine runtime (scripts/build-runtime.sh) replaces the libraries that used to come
/// from the Sikarugir Template release, and exercises optional Apple GPTK installations.
@Suite
struct RuntimeSourcesTests {
    static let x86Header: [UInt8] = [0xcf, 0xfa, 0xed, 0xfe, 0x07, 0x00, 0x00, 0x01]

    /// Writes a runtime laid out like scripts/build-runtime.sh output.
    static func writeFakeRuntime(at root: URL, libraries: [String] = LicourRuntime.requiredLibraries,
                                 header: [UInt8] = x86Header) throws {
        let fm = FileManager.default
        let lib = root.appendingPathComponent("lib", isDirectory: true)
        try fm.createDirectory(at: lib, withIntermediateDirectories: true)
        // mach_header_64: magic and CPU, subtype, MH_DYLIB, then four unused fields.
        let dylib = header + [0, 0, 0, 0, 6, 0, 0, 0] + [UInt8](repeating: 0, count: 16)
        for name in libraries {
            try Data(dylib + Array(name.utf8)).write(to: lib.appendingPathComponent(name))
        }
        for (name, files) in LicourRuntime.licenseFiles {
            let dir = root.appendingPathComponent("licenses/\(name)")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            for file in files {
                try Data("\(name): \(file)".utf8).write(to: dir.appendingPathComponent(file))
            }
        }
        let components = LicourRuntime.licenseFiles.keys.sorted().map { name in
            LicourRuntimeManifest.Component(name: name, version: name == "gnutls" ? "3.8.14" : "1",
                license: "Test license", url: "https://example.org/\(name).tar.gz", sha256: String(repeating: "a", count: 64))
        }
        // Always declare the full set so a missing file exercises the payload check.
        let manifest = LicourRuntimeManifest(name: "licour-runtime", version: "1", architecture: "x86_64",
            minimumMacOS: "11.0", libraries: LicourRuntime.requiredLibraries, components: components)
        try JSONEncoder().encode(manifest).write(to: root.appendingPathComponent("RUNTIME.json"))
    }

    private func tempDir(_ label: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("licour-\(label)-\(UUID().uuidString)", isDirectory: true)
    }

    @Test
    func importsOwnRuntimeIntoFrameworksLayerAndKeepsItOnBadReplacement() async throws {
        let fm = FileManager.default
        let temp = tempDir("runtime-import")
        defer { try? fm.removeItem(at: temp) }
        let paths = LicourPaths(baseDirectory: temp.appendingPathComponent("data"))
        let manager = EngineManager(paths: paths)
        #expect(await manager.installedRuntime() == nil)

        let good = temp.appendingPathComponent("licour-runtime-x86_64-1")
        try Self.writeFakeRuntime(at: good)
        let installed = try await manager.importRuntime(from: good)

        #expect(installed.directory.standardizedFileURL == paths.runtimeDirectory.standardizedFileURL)
        #expect(paths.runtimeDirectory.path.hasSuffix("Engines/Layers/frameworks"))
        #expect(installed.manifest.version == "1")
        #expect(installed.manifest.components.count == 7)
        #expect(installed.manifest.libraries?.count == 8)
        for name in LicourRuntime.requiredLibraries {
            #expect(fm.fileExists(atPath: paths.runtimeDirectory.appendingPathComponent(name).path))
        }
        #expect(fm.fileExists(atPath: paths.runtimeDirectory.appendingPathComponent("licenses/gnutls/COPYING.LESSERv2").path))
        #expect(await manager.installedRuntime()?.manifest.version == "1")

        // Missing libinotify (wineserver hard-links it): refused, the installed runtime stays.
        let incomplete = temp.appendingPathComponent("incomplete")
        try Self.writeFakeRuntime(at: incomplete, libraries: LicourRuntime.requiredLibraries.filter { $0 != "libinotify.0.dylib" })
        await #expect(throws: EngineManagerError.self) { try await manager.importRuntime(from: incomplete) }
        // arm64 libraries cannot be loaded by the x86_64 engines under Rosetta.
        let arm = temp.appendingPathComponent("arm")
        try Self.writeFakeRuntime(at: arm, header: EngineArchitectureTests.arm64Header)
        await #expect(throws: EngineManagerError.self) { try await manager.importRuntime(from: arm) }
        #expect(fm.fileExists(atPath: paths.runtimeDirectory.appendingPathComponent("libinotify.0.dylib").path))
    }

    @Test
    func refusesRuntimeArchiveButAcceptsItsExtractedFolder() async throws {
        let fm = FileManager.default
        let temp = tempDir("runtime-tar")
        defer { try? fm.removeItem(at: temp) }
        let folder = temp.appendingPathComponent("src/licour-runtime-x86_64-1")
        try Self.writeFakeRuntime(at: folder)
        let archive = temp.appendingPathComponent("licour-runtime-x86_64-1.tar.gz")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-czf", archive.path, "-C", folder.deletingLastPathComponent().path, folder.lastPathComponent]
        try tar.run()
        tar.waitUntilExit()
        try #require(tar.terminationStatus == 0)
        let manager = EngineManager(paths: LicourPaths(baseDirectory: temp.appendingPathComponent("data")))
        await #expect(throws: EngineManagerError.self) { try await manager.importRuntime(from: archive) }
        #expect(await manager.installedRuntime() == nil)
        let installed = try await manager.importRuntime(from: folder)
        #expect(fm.fileExists(atPath: installed.directory.appendingPathComponent("libgnutls.30.dylib").path))
    }

    private func fakeEngine(in temp: URL) throws -> InstalledEngine {
        let root = temp.appendingPathComponent("engine/wswine.bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try Data("wine sikarugir 11.0 (revision 1)\n".utf8).write(to: root.appendingPathComponent("version"))
        return InstalledEngine(id: "sik", name: "Sik", version: "11", kind: .wineCX, source: .localImport,
                               rootURL: root, wineBinaryURL: root.appendingPathComponent("bin/wine"))
    }

    @Test
    func ownRuntimeComesBeforeALegacySikarugirCopyInTheLibraryPath() async throws {
        let fm = FileManager.default
        let temp = tempDir("runtime-env")
        defer { try? fm.removeItem(at: temp) }
        let paths = LicourPaths(baseDirectory: temp.appendingPathComponent("data"))
        try Self.writeFakeRuntime(at: temp.appendingPathComponent("rt"))
        _ = try await EngineManager(paths: paths).importRuntime(from: temp.appendingPathComponent("rt"))
        // What Licour 0.2.1/0.2.2 left behind: still read, never refreshed.
        let legacy = paths.legacySikarugirRuntimeDirectory.appendingPathComponent("Template-1.0.27.app/Contents")
        for file in ["Frameworks/libinotify.0.dylib", "SharedSupport/renderer/dxmt/wine/x86_64-windows/d3d11.dll"] {
            let url = legacy.appendingPathComponent(file)
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.utf8).write(to: url)
        }
        let engine = try fakeEngine(in: temp)
        let bottle = Bottle(name: "b", path: temp.appendingPathComponent("bottle"))
        let env = WineProcessSupervisor(paths: paths).buildEnvironment(
            for: LaunchRequest(bottle: bottle, engine: engine, executable: "wineboot"), inheriting: ["PATH": "/usr/bin"])

        // Directory listings spell the temp root as /private/var, so compare resolved paths.
        func resolved(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().path }
        let dirs = try #require(env["DYLD_FALLBACK_LIBRARY_PATH"]).split(separator: ":").map { resolved(String($0)) }
        let own = try #require(dirs.firstIndex(of: resolved(paths.runtimeDirectory.path)))
        let old = try #require(dirs.firstIndex(of: resolved(legacy.appendingPathComponent("Frameworks").path)))
        #expect(own < old)
        #expect(!dirs.contains { $0.contains("Application Support/Sikarugir") })
        #expect(env["SikarugirAppWine11"] == "1")
        // The matching DXMT of an existing 0.2.x install keeps working.
        #expect(WineProcessSupervisor(paths: paths).resolveDXMTDirectory(for: engine, isSikarugirEngine: true)
            .map { resolved($0.path) } == resolved(legacy.appendingPathComponent("SharedSupport/renderer/dxmt/wine").path))
    }

    @Test
    func sikarugirEngineDownloadNoLongerFetchesTheTemplate() async throws {
        let fm = FileManager.default
        let temp = tempDir("no-template")
        defer { try? fm.removeItem(at: temp) }
        let bin = temp.appendingPathComponent("src/wswine.bundle/bin")
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        try "#!/bin/sh\necho fake-wine\n".write(to: bin.appendingPathComponent("wine"), atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.appendingPathComponent("wine").path)
        let archive = temp.appendingPathComponent("WS12WineSikarugir11.0_1.tar.xz")
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-cJf", archive.path, "-C", temp.appendingPathComponent("src").path, "wswine.bundle"]
        try tar.run()
        tar.waitUntilExit()
        let paths = LicourPaths(baseDirectory: temp.appendingPathComponent("data"))
        let manager = EngineManager(paths: paths)
        let entry = EngineCatalogEntry(id: "wine-sikarugir-11", name: "Wine 11", version: "11.0_1", category: .engine,
                                       kind: .wineCX, downloadURL: archive, githubRepo: "Sikarugir-App/Engines")

        _ = try await manager.downloadAndInstall(entry: entry, catalogStore: EngineCatalogStore(catalogURL: temp.appendingPathComponent("x.json")))

        #expect(!fm.fileExists(atPath: paths.legacySikarugirRuntimeDirectory.path))
        #expect(!fm.fileExists(atPath: paths.cacheDirectory.appendingPathComponent("Template-1.0.30.tar.xz").path))
    }

    /// Regression guard: no source file may point at assets of the Sikarugir Template release again.
    @Test
    func noSourceReferencesSikarugirTemplateAssets() throws {
        let repo = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let roots = ["Packages/LicourCore/Sources", "LicourApp", "Recipes", "scripts"].map { repo.appendingPathComponent($0) }
        var offenders: [String] = []
        for root in roots {
            let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
            while let url = walker?.nextObject() as? URL {
                guard ["swift", "json", "sh", "strings"].contains(url.pathExtension),
                      let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                if text.contains("Sikarugir-App/Template") || text.contains("Sikarugir/Template") {
                    offenders.append(url.path)
                }
            }
        }
        #expect(offenders.isEmpty)
    }

    @Test
    func doctorReportsWhichRuntimeTheX86EnginesUse() async throws {
        let fm = FileManager.default
        let temp = tempDir("doctor-runtime")
        defer { try? fm.removeItem(at: temp) }
        let paths = LicourPaths(baseDirectory: temp.appendingPathComponent("data"))
        let engine = try fakeEngine(in: temp)
        func runtimeCheck() -> DoctorCheckResult? {
            SystemDoctor().run(engines: [engine], paths: paths).checks.first { $0.id == "wine-runtime" }
        }
        #expect(SystemDoctor().run(engines: [], paths: paths).checks.allSatisfy { $0.id != "wine-runtime" })
        #expect(runtimeCheck()?.status == .fail)
        #expect(runtimeCheck()?.remediation?.contains("build-runtime.sh") == true)

        let legacy = paths.legacySikarugirRuntimeDirectory.appendingPathComponent("Template-1.0.27.app/Contents/Frameworks")
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data().write(to: legacy.appendingPathComponent("libinotify.0.dylib"))
        #expect(runtimeCheck()?.status == .warning)

        try Self.writeFakeRuntime(at: temp.appendingPathComponent("rt"))
        _ = try await EngineManager(paths: paths).importRuntime(from: temp.appendingPathComponent("rt"))
        #expect(runtimeCheck()?.status == .pass)
        #expect(runtimeCheck()?.summary.contains("gnutls 3.8.14") == true)
    }

    @Test
    func d3d12ProbeIsATinyPE() {
        #expect(D3D12Probe.executable.count == 1024)
        #expect(D3D12Probe.executable.prefix(2) == Data("MZ".utf8))
    }

    @Test func bundledD3DMetalRequiresNoticesAndNeverReplacesImports() async throws {
        let root = tempDir("bundled-d3dmetal")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }
        let paths = LicourPaths(baseDirectory: root.appendingPathComponent("data"))
        let manager = EngineManager(paths: paths)
        let renderer = root.appendingPathComponent("D3DMetal")
        try SteamIntegrationTests.writeFakeD3DMetalRenderer(at: renderer)
        let notices = renderer.appendingPathComponent("Acknowledgements.rtf")
        await #expect(throws: EngineManagerError.self) { try await manager.installBundledD3DMetal(from: renderer) }
        #expect(await manager.installedD3DMetalURL() == nil)
        try Data("notice".utf8).write(to: notices)
        let layer = try await manager.installBundledD3DMetal(from: renderer)
        #expect(await manager.installedD3DMetalURL() == layer)
        let installed = layer.appendingPathComponent("Acknowledgements.rtf")
        #expect(try Data(contentsOf: installed) == Data("notice".utf8))
        try Data("user copy".utf8).write(to: installed)
        _ = try await manager.installBundledD3DMetal(from: renderer)
        #expect(try Data(contentsOf: installed) == Data("user copy".utf8))
        try fm.removeItem(at: layer.appendingPathComponent("wine/x86_64-windows/dxgi.dll"))
        await #expect(throws: EngineManagerError.self) { try await manager.installBundledD3DMetal(from: renderer) }
        #expect(try Data(contentsOf: installed) == Data("user copy".utf8))
    }

    /// Disk image with the original nested GPTK layout.
    @Test
    func importsD3DMetalFromTheUsersGPTKDiskImage() async throws {
        let fm = FileManager.default
        let temp = tempDir("gptk-dmg")
        defer { try? fm.removeItem(at: temp) }
        let lib = temp.appendingPathComponent("src/Game Porting Toolkit/redist/lib")
        for path in ["external/D3DMetal.framework/D3DMetal", "external/libd3dshared.dylib",
                     "wine/x86_64-unix/dxgi.so", "wine/x86_64-unix/d3d12.so",
                     "wine/x86_64-windows/dxgi.dll", "wine/x86_64-windows/d3d12.dll"] {
            let file = lib.appendingPathComponent(path)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(path.utf8).write(to: file)
        }
        try Data("Apple licence".utf8).write(to: temp.appendingPathComponent("src/Game Porting Toolkit/License.rtf"))
        let dmg = temp.appendingPathComponent("Game_Porting_Toolkit_3.0.dmg")
        let hdiutil = Process()
        hdiutil.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        hdiutil.arguments = ["create", "-quiet", "-fs", "HFS+", "-volname", "GPTK", "-srcfolder",
                             temp.appendingPathComponent("src").path, "-format", "UDZO", dmg.path]
        try hdiutil.run()
        hdiutil.waitUntilExit()
        try #require(hdiutil.terminationStatus == 0)

        let manager = EngineManager(paths: LicourPaths(baseDirectory: temp.appendingPathComponent("data")))
        let layer = try await manager.importD3DMetal(from: dmg)

        #expect(await manager.installedD3DMetalURL() == layer)
        #expect(EngineManager.hasD3DMetalPayload(at: layer))
        #expect(fm.fileExists(atPath: layer.appendingPathComponent("License.rtf").path))
        // The disk image is detached again.
        let info = Process()
        info.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
        info.arguments = ["info"]
        let out = Pipe()
        info.standardOutput = out
        try info.run()
        let text = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        info.waitUntilExit()
        #expect(!text.contains(dmg.path))
    }
}
