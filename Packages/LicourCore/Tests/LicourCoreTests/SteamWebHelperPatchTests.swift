import Foundation
import Testing
@testable import LicourCore

@Suite
struct SteamWebHelperPatchTests {
    private func utf16(_ s: String) -> Data { s.data(using: .utf16LittleEndian)! }

    /// Mimics the Sikarugir Wine 11 kernelbase hack table layout.
    private func wine11Table() -> Data {
        var d = Data(repeating: 0xAB, count: 64)
        d += utf16("\\Tools\\Launcher.exe") + Data(count: 2)
        d += Data(count: 2) // alignment padding
        d += utf16(" --in-process-gpu") + Data(count: 2)
        d += utf16("Anno1800.exe") + Data(count: 2)
        d += Data(repeating: 0xCD, count: 32)
        return d
    }

    @Test func patchesWine11TableToTargetSteamWebHelper() throws {
        let result = SteamWebHelperPatch.patch(wine11Table())
        guard case .patched(let out) = result else { Issue.record("expected .patched, got \(result)"); return }
        #expect(out.count == wine11Table().count)
        #expect(out.range(of: utf16("steamwebhelper.exe") + Data(count: 2)) != nil)
        #expect(out.range(of: utf16("\\Tools\\Launcher.exe")) == nil)
        #expect(out.range(of: utf16(" --in-process-gpu")) != nil)
    }

    @Test func reportsAlreadyPatchedWhenSteamWebHelperEntryExists() {
        var d = wine11Table()
        d += utf16("steamwebhelper.exe") + Data(count: 2) + utf16(" --no-sandbox --in-process-gpu") + Data(count: 2)
        #expect(SteamWebHelperPatch.patch(d) == .alreadyPatched)
    }

    @Test func requiresGPUFlagForBuiltinHelper() {
        let helper = utf16("steamwebhelper.exe") + Data(count: 2)
        #expect(SteamWebHelperPatch.patch(helper) == .unsupported)
        let builtin = utf16(" --in-process-gpu") + Data(count: 512) + helper
        #expect(SteamWebHelperPatch.patch(builtin) == .alreadyPatched)
    }

    @Test func refusesUnknownLayout() {
        var d = Data(repeating: 0, count: 64)
        d += utf16("\\Tools\\Launcher.exe") + Data(count: 4) + utf16(" --something-else") + Data(count: 2)
        #expect(SteamWebHelperPatch.patch(d) == .unsupported)
        #expect(SteamWebHelperPatch.patch(Data(repeating: 0, count: 128)) == .unsupported)
    }

    @Test func steamEngineResolutionPatchesEngineKernelbase() async throws {
        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("swh-int-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: tmp) }
        let paths = LicourPaths(baseDirectory: tmp.appendingPathComponent("data"))
        let engineManager = EngineManager(paths: paths)
        let bottleManager = BottleManager(paths: paths)
        let service = SteamIntegrationService(paths: paths, engineManager: engineManager,
                                              bottleManager: bottleManager, supervisor: WineProcessSupervisor(paths: paths))
        let src = tmp.appendingPathComponent("Eng")
        try fm.createDirectory(at: src.appendingPathComponent("bin"), withIntermediateDirectories: true)
        try fm.createDirectory(at: src.appendingPathComponent("lib/wine/x86_64-windows"), withIntermediateDirectories: true)
        try "#!/bin/sh\nexit 0\n".write(to: src.appendingPathComponent("bin/wine"), atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: src.appendingPathComponent("bin/wine").path)
        try wine11Table().write(to: src.appendingPathComponent("lib/wine/x86_64-windows/kernelbase.dll"))
        let engine = try await engineManager.importEngine(from: src, name: "W11", version: "11", kind: .wineCX)
        let bottle = try await bottleManager.createBottle(name: "S", recipe: nil, engineID: engine.id)

        let resolved = try await service.resolveEngine(for: bottle)
        let kb = resolved.wineBinaryURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("lib/wine/x86_64-windows/kernelbase.dll")
        #expect(SteamWebHelperPatch.patch(try Data(contentsOf: kb)) == .alreadyPatched)
    }

    @Test func appliesToEngineFileKeepingBackupAndIsIdempotent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("swh-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let bin = root.appendingPathComponent("bin"); let dll = root.appendingPathComponent("lib/wine/x86_64-windows")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dll, withIntermediateDirectories: true)
        let kb = dll.appendingPathComponent("kernelbase.dll")
        try wine11Table().write(to: kb)

        #expect(try SteamWebHelperPatch.apply(wineBinaryURL: bin.appendingPathComponent("wine")) == .patched)
        #expect(try Data(contentsOf: kb.appendingPathExtension("licour-orig")) == wine11Table())
        #expect(try SteamWebHelperPatch.apply(wineBinaryURL: bin.appendingPathComponent("wine")) == .alreadyPatched)
    }
}
