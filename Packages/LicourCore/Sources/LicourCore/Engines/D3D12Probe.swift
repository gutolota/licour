import Foundation

/// Minimal Windows x64 program that calls `D3D12CreateDevice(nil, FL12_0)`.
/// It exits 0 and prints `PASS` only when a DirectX 12 device is created and reports a GPU node.
public enum D3D12Probe {
    public static let executableName = "licour-d3d12-probe.exe"

    static let executable = Data(base64Encoded: """
    TVoAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAQAAAAFBFAABkhgEA
    AAAAAAAAAAAAAAAA8AAjAAsCAAAAAgAAAAAAAAAAAAAAEAAAABAAAAAAAEABAAAAABAAAAACAAAGAAAAAAAAAAYAAAAAAAAA
    ACAAAAACAAAAAAAAAwAAAAAAEAAAAAAAABAAAAAAAAAAABAAAAAAAAAQAAAAAAAAAAAAABAAAAAAAAAAAAAAANgQAAA8AAAA
    AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAC50ZXh0AAAAmgEAAAAQAAAAAgAAAAIAAAAAAAAAAAAA
    AAAAACAAAGAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    AAAAAAAAAABIg+w4uwEAAAAxyboAwAAATI0FgwAAAEyNTCQwSMdEJDAAAAAA/xXpAAAAhcB1KEiDfCQwAHQgSItMJDBIiwH/
    UDiFwHQRMdtIjRVbAAAAQbgjAAAA6w1IjRVvAAAAQbgGAAAASInWRInHufX/////Fa8AAABIicFIifJBifhMjUwkLEjHRCQg
    AAAAAP8VmgAAAInZ/xWaAAAA8RmYGLYdV0u+VBghM5uF91BBU1MgRkwxMl8wIGRldmljZSBHZXROb2RlQ291bnQ+MA0KRkFJ
    TA0KDx9EAAAAAAAAAAAAAAAAAABEEQAAFBEAAAAAAAAAAAAAAAAAAE4RAAAkEQAAAAAAAAAAAAAAAAAAAAAAAAAAAABcEQAA
    AAAAAAAAAAAAAAAAcBEAAAAAAACAEQAAAAAAAIwRAAAAAAAAAAAAAAAAAABkM2QxMi5kbGwAa2VybmVsMzIuZGxsAJAAAEQz
    RDEyQ3JlYXRlRGV2aWNlAAAAR2V0U3RkSGFuZGxlAJAAAFdyaXRlRmlsZQAAAEV4aXRQcm9jZXNzAAAAAAAAAAAAAAAAAAAA
    AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
    AAAAAAAAAAAAAAAAAAAAAA==
    """, options: .ignoreUnknownCharacters)!

    /// Runs the probe inside `bottle` with the D3DMetal layer. Returns true only on exit code 0.
    public static func run(
        in bottle: Bottle,
        engine: InstalledEngine,
        layer: URL,
        supervisor: WineProcessSupervisor,
        useRosetta: Bool = true
    ) async -> Bool {
        let dir = bottle.path.appendingPathComponent("drive_c/licour", isDirectory: true)
        let exe = dir.appendingPathComponent(executableName)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try executable.write(to: exe, options: .atomic)
        } catch {
            return false
        }
        defer { try? FileManager.default.removeItem(at: exe) }
        var probeBottle = bottle
        probeBottle.configuration.graphicsBackend = .d3dmetal
        let result = try? await supervisor.launchAndWait(
            LaunchRequest(
                bottle: probeBottle,
                engine: engine,
                executable: exe.path,
                workingDirectory: dir,
                useRosetta: useRosetta,
                // A crashing probe must fail quietly, never open Wine's "Program Error" dialog.
                extraEnvironment: ["WINEDLLOVERRIDES": "winedbg.exe=d"],
                d3dmetalLayerURL: layer
            ),
            timeoutSeconds: 90
        )
        return result?.exitCode == 0
    }
}
