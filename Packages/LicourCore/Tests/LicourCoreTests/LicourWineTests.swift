import Foundation
import Testing
@testable import LicourCore

@Suite struct LicourWineTests {
    @Test func preferLicourOnlyForNewX86Bottles() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
        func engine(_ id: String, _ catalog: String?, _ arch: EngineArchitecture) -> InstalledEngine {
            InstalledEngine(id: id, name: id, version: id, kind: .wineCX, source: .catalogDownload,
                rootURL: root, wineBinaryURL: root.appendingPathComponent("bin/wine"),
                architecture: arch, catalogID: catalog)
        }
        let old = engine("11", nil, .x86_64)
        let arm = engine("fex", "metalsharp-wine-16-arm64", .arm64)
        let cx = engine("26", "licour-wine-x86_64-cx26", .x86_64)
        let all = [arm, old, cx]
        #expect(InstalledEngine.preferredForNewBottle(in: all) == cx)
        #expect(InstalledEngine.preferredForNewBottle(in: [arm]) == nil)
        #expect(InstalledEngine.preferredForNewBottle(in: [arm, old]) == old)
        #expect(InstalledEngine.implicitDefault(in: all) == old)
        #expect(InstalledEngine.implicitDefault(in: all, architecture: .arm64) == arm)
        // 26.3.0-1 hangs Steam sign-in (BOOLEAN syscall args); new bottles must not pick it.
        func licour(_ version: String) -> InstalledEngine {
            InstalledEngine(id: "lw-" + version, name: "Licour Wine", version: version, kind: .wineCX,
                source: .catalogDownload, rootURL: root, wineBinaryURL: root.appendingPathComponent("bin/wine"),
                architecture: .x86_64, catalogID: InstalledEngine.licourWineID)
        }
        let broken = licour("26.3.0-1"), fixed = licour("26.3.0-2")
        #expect(broken.isKnownBrokenLicourWine && !fixed.isKnownBrokenLicourWine)
        #expect(InstalledEngine.preferredForNewBottle(in: [broken]) == nil)
        #expect(InstalledEngine.preferredForNewBottle(in: [old, broken]) == old)
        #expect(InstalledEngine.preferredForNewBottle(in: [broken, old, fixed]) == fixed)
        #expect(InstalledEngine.shouldDownloadLicourWineForSteam(in: []))
        #expect(InstalledEngine.shouldDownloadLicourWineForSteam(in: [broken]))
        #expect(InstalledEngine.shouldDownloadLicourWineForSteam(in: [old, broken]))
        #expect(!InstalledEngine.shouldDownloadLicourWineForSteam(in: [old]))
        #expect(!InstalledEngine.shouldDownloadLicourWineForSteam(in: [broken, fixed]))
        let request = LaunchRequest(bottle: Bottle(name: "cx", path: root), engine: cx, executable: "cmd")
        let env = WineProcessSupervisor().buildEnvironment(for: request, inheriting: ["CX_REPORT_REAL_USERNAME": "1"])
        #expect(env["CX_REPORT_REAL_USERNAME"] == nil)
        #expect(env["WINEDEBUG"] == "-vulkan")
        let custom = WineProcessSupervisor().buildEnvironment(for: request, inheriting: ["WINEDEBUG": "+msync"])
        #expect(custom["WINEDEBUG"] == "+msync,-vulkan")
        // Existing Sikarugir bottles crash the same way once D3DMetal lengthens the dyld search path.
        let sikarugir = engine("wine-11-sikarugir", nil, .x86_64)
        var bottle = Bottle(name: "old", path: root)
        bottle.configuration.graphicsBackend = .d3dmetal
        let legacy = LaunchRequest(bottle: bottle, engine: sikarugir, executable: "steam.exe")
        #expect(WineProcessSupervisor().buildEnvironment(for: legacy, inheriting: [:])["WINEDEBUG"] == "-vulkan")
        let arm64 = LaunchRequest(bottle: Bottle(name: "arm", path: root), engine: arm, executable: "cmd")
        #expect(WineProcessSupervisor().buildEnvironment(for: arm64, inheriting: [:])["WINEDEBUG"] == "-all")
    }

    @Test func privateLayerMustBeCompleteAndExplicitLayerWins() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let paths = LicourPaths(baseDirectory: root)
        let supervisor = WineProcessSupervisor(paths: paths)
        var engine = InstalledEngine(id: "cx", name: "CX", version: "26", kind: .wineCX, source: .catalogDownload,
            rootURL: root, wineBinaryURL: root.appendingPathComponent("bin/wine"),
            architecture: .x86_64, catalogID: InstalledEngine.licourWineID)
        func place(_ name: String, at dir: URL) throws {
            let file = dir.appendingPathComponent(name)
            try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: file)
        }
        let layer = root.appendingPathComponent("licour-dxmt/v0.80")
        try place("x86_64-windows/d3d11.dll", at: layer)
        #expect(supervisor.resolveDXMTDirectory(for: engine, isSikarugirEngine: false) == nil)
        try place("x86_64-unix/winemetal.so", at: layer)
        for arch in ["i386-windows", "x86_64-windows"] {
            for dll in ["d3d11.dll", "winemetal.dll", "dxgi.dll"] { try place(arch + "/" + dll, at: layer) }
        }
        #expect(supervisor.resolveDXMTDirectory(for: engine, isSikarugirEngine: false)?.path == layer.path)
        engine.dxmtVersion = "override"
        let override = EngineManager(paths: paths).dxmtLayerURL(version: "override")
        try place("x86_64-windows/d3d11.dll", at: override)
        #expect(supervisor.resolveDXMTDirectory(for: engine, isSikarugirEngine: false)?.path == override.path)
    }

    @Test func missingEnginePinRefusedBeforeDownload() async throws {
        let entry = EngineCatalogEntry(id: "licour-wine-x86_64-cx26", name: "Test", version: "26", category: .engine, kind: .wineCX)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = EngineManager(paths: LicourPaths(baseDirectory: root))
        do {
            _ = try await manager.downloadAndInstall(entry: entry)
            Issue.record("Unpinned engine accepted")
        } catch EngineCatalogError.missingChecksum { }
        #expect(try await manager.listEngines().isEmpty)
    }

    @Test func catalogPinsLicourAndKeepsAlternatives() throws {
        let repo = (0..<5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let entries = try EngineCatalogStore(recipesDirectory: repo.appendingPathComponent("Recipes")).loadCatalog().entries
        let cx = try #require(entries.first { $0.id == "licour-wine-x86_64-cx26" })
        #expect(cx.kind == .wineCX && cx.category == .engine)
        #expect(cx.downloadURL?.absoluteString == "https://github.com/gutolota/licour/releases/download/wine-cx26.3.0-2/licour-wine-x86_64-cx26.3.0-2.tar.xz")
        #expect(cx.sha256?.count == 64)
        #expect(cx.sourceURL?.lastPathComponent == "wine-cx26.3.0-2")
        #expect(cx.version == "26.3.0-2")
        #expect(entries.contains { $0.id == "wine-sikarugir-11" })
        #expect(entries.contains { $0.id == "metalsharp-wine-16-arm64" })
    }
}
