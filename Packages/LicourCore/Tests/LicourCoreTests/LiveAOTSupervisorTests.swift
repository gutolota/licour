import Foundation
import Testing
@testable import LicourCore

@Suite
struct LiveAOTSupervisorTests {
    @Test
    func bottleConfigurationBackwardCompatDefaultsLiveAOTFalse() throws {
        let legacyJSON = """
        {
          "windowsVersion": "win10",
          "graphicsBackend": "dxmt",
          "syncMode": "msync"
        }
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(BottleConfiguration.self, from: legacyJSON)
        #expect(decoded.liveAOTEnabled == false)

        var enabled = decoded
        enabled.liveAOTEnabled = true
        let reencoded = try JSONEncoder().encode(enabled)
        let roundTrip = try JSONDecoder().decode(BottleConfiguration.self, from: reencoded)
        #expect(roundTrip.liveAOTEnabled == true)
    }

    @Test
    func daemonStatusDecodingMatchesPythonSchema() throws {
        let sample = """
        {
          "schema": 1,
          "daemon_pid": 4242,
          "state": "watching",
          "prefix": "/tmp/bottle",
          "cache_dir": "/tmp/cache",
          "updated_at": "2026-12-22T01:00:00",
          "sessions": [
            {
              "mac_pid": 9001,
              "exe": "Spider-Man.exe",
              "module": "Spider-Man.exe",
              "state": "active",
              "active_functions": 2779,
              "patched_entries": 2770,
              "loaded_shards": 2,
              "session_compiled_shards": 1,
              "quarantined_count": 0,
              "skip_reason": null
            }
          ]
        }
        """.data(using: .utf8)!
        let status = try JSONDecoder().decode(LiveAOTDaemonStatus.self, from: sample)
        #expect(status.daemonPID == 4242)
        #expect(status.sessions.count == 1)
        #expect(status.sessions[0].module == "Spider-Man.exe")
        #expect(status.sessions[0].activeFunctions == 2779)
        #expect(status.sessions[0].loadedShards == 2)
        #expect(status.sessions[0].skipReason == nil)
    }

    @Test
    func buildDaemonArgumentsAndCacheListAndClear() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("licour-aot-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let paths = LicourPaths(baseDirectory: tmp)
        let tc = LiveAOTToolchain(
            pythonURL: URL(fileURLWithPath: "/usr/bin/python3"),
            daemonScriptURL: URL(fileURLWithPath: "/opt/licour/licour_aotd.py")
        )
        let sup = LiveAOTSupervisor(paths: paths, toolchain: tc)

        let bottle = Bottle(
            name: "ARM64 Steam",
            path: tmp.appendingPathComponent("prefix", isDirectory: true),
            configuration: BottleConfiguration(engineArchitecture: .arm64, liveAOTEnabled: true)
        )
        let engine = InstalledEngine(
            id: "ms-arm64",
            name: "MetalSharp",
            version: "16.0",
            kind: .custom,
            source: .catalogDownload,
            rootURL: tmp.appendingPathComponent("engine", isDirectory: true),
            wineBinaryURL: tmp.appendingPathComponent("engine/bin/wine"),
            architecture: .arm64
        )
        let args = sup.buildDaemonArguments(bottle: bottle, engine: engine, toolchain: tc)
        #expect(args.contains("run"))
        #expect(args.contains("--prefix"))
        #expect(args.contains(bottle.path.path))
        #expect(args.contains("--cache-dir"))
        #expect(args.contains(paths.aotCacheDirectory.path))

        let baseDir = paths.aotCacheDirectory.appendingPathComponent("base", isDirectory: true)
        try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
        let fakeBase = baseDir.appendingPathComponent("sm-base-lean.dll")
        try Data("stub".utf8).write(to: fakeBase)

        let cache1 = """
        {
          "module_name": "Spider-Man.exe",
          "pe_sha256": "11112222333344445555666677778888",
          "compiled_rvas": ["0x1000", "0x2000", "0x3000"],
          "quarantined_rvas": {},
          "base_dll": "\(fakeBase.path)"
        }
        """
        let cache2 = """
        {
          "module_name": "UnityPlayer.dll",
          "pe_sha256": "aaaabbbbccccddddeeeeffff00001111",
          "compiled_rvas": ["0x4000"],
          "quarantined_rvas": {"0x5000": "crash"},
          "base_dll": "/nonexistent/repo.dll"
        }
        """
        try Data(cache1.utf8).write(to: paths.aotCacheDirectory.appendingPathComponent("1111222233334444.licourcache.json"))
        try Data(cache2.utf8).write(to: paths.aotCacheDirectory.appendingPathComponent("aaaabbbbccccdddd.licourcache.json"))

        let entries = sup.listCacheEntries()
        #expect(entries.count == 2)
        let sm = try #require(entries.first { $0.moduleName == "Spider-Man.exe" })
        #expect(sm.compiledFunctions == 3)
        #expect(sm.baseDLLExists == true)
        let up = try #require(entries.first { $0.moduleName == "UnityPlayer.dll" })
        #expect(up.quarantinedFunctions == 1)
        #expect(up.baseDLLExists == false)

        let clearedOne = try sup.clearCache(module: "Spider-Man.exe")
        #expect(clearedOne == 1)
        #expect(!FileManager.default.fileExists(atPath: fakeBase.path))
        #expect(sup.listCacheEntries().count == 1)

        _ = try sup.clearCache(module: nil)
        #expect(sup.listCacheEntries().isEmpty)
    }

    @Test
    func ensureRunningIgnoresX86OrDisabledBottles() async {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("licour-aot-guard-\(UUID().uuidString)", isDirectory: true)
        let paths = LicourPaths(baseDirectory: tmp)
        let tc = LiveAOTToolchain(
            pythonURL: URL(fileURLWithPath: "/usr/bin/python3"),
            daemonScriptURL: URL(fileURLWithPath: "/opt/licour/licour_aotd.py")
        )
        let sup = LiveAOTSupervisor(paths: paths, toolchain: tc)

        let disabledBottle = Bottle(
            name: "Disabled",
            path: tmp,
            configuration: BottleConfiguration(engineArchitecture: .arm64, liveAOTEnabled: false)
        )
        let arm64Engine = InstalledEngine(
            id: "ms", name: "MS", version: "16", kind: .custom, source: .catalogDownload,
            rootURL: tmp, wineBinaryURL: tmp.appendingPathComponent("wine"), architecture: .arm64
        )
        let startedDisabled = await sup.ensureRunning(for: disabledBottle, engine: arm64Engine)
        #expect(startedDisabled == false)

        let x86Bottle = Bottle(
            name: "x86",
            path: tmp,
            configuration: BottleConfiguration(engineArchitecture: .x86_64, liveAOTEnabled: true)
        )
        let x86Engine = InstalledEngine(
            id: "lw", name: "LW", version: "11", kind: .wineUpstream, source: .catalogDownload,
            rootURL: tmp, wineBinaryURL: tmp.appendingPathComponent("wine"), architecture: .x86_64
        )
        let startedX86 = await sup.ensureRunning(for: x86Bottle, engine: x86Engine)
        #expect(startedX86 == false)
    }

    @Test
    func arm64EngineWithBundledD3DMetalAndDXVKIsSupported() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("licour-arm64-be-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let fm = FileManager.default
        let wineBin = tmp.appendingPathComponent("Contents/bin/wine")
        try fm.createDirectory(at: wineBin.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: wineBin)

        let engine = InstalledEngine(
            id: "ms-16", name: "MetalSharp", version: "16.0", kind: .custom, source: .catalogDownload,
            rootURL: tmp, wineBinaryURL: wineBin, architecture: .arm64
        )
        #expect(!WineProcessSupervisor.arm64SupportsBackend(.d3dmetal, engine: engine))
        #expect(!WineProcessSupervisor.arm64SupportsBackend(.dxvk, engine: engine))

        let d3d12 = tmp.appendingPathComponent("Contents/share/metalsharp/runtime/d3dmetal-gptk4-beta4/wine/aarch64-windows/d3d12.dll")
        let d3d9 = tmp.appendingPathComponent("Contents/lib/dxvk/x86_64-windows/d3d9.dll")
        try fm.createDirectory(at: d3d12.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createDirectory(at: d3d9.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: d3d12)
        try Data().write(to: d3d9)

        #expect(WineProcessSupervisor.arm64SupportsBackend(.d3dmetal, engine: engine))
        #expect(WineProcessSupervisor.arm64SupportsBackend(.dxvk, engine: engine))

        let sup = WineProcessSupervisor(paths: LicourPaths(baseDirectory: tmp))
        let smBottle = Bottle(
            name: "SM", path: tmp,
            configuration: BottleConfiguration(graphicsBackend: .d3dmetal, engineArchitecture: .arm64, liveAOTEnabled: true)
        )
        let env = sup.buildEnvironment(for: LaunchRequest(bottle: smBottle, engine: engine, executable: "Spider-Man.exe"), inheriting: [:])
        #expect(env["GRAPHICS_BACKEND"] == "d3dmetal")
    }
}
