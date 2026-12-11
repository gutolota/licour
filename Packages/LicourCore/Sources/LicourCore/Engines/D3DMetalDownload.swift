import Foundation

/// A pinned archive that contains Apple's D3DMetal redistributable layer.
public struct D3DMetalDownloadSource: Sendable, Equatable {
    public let url: URL
    public let sha256: String
    /// Directory inside the archive that holds `external/D3DMetal.framework` and `wine/`.
    public let archivePath: String
    public let version: String
    public let licenseURL: URL

    /// Top-level Template `.app` inside the archive, e.g. `Template-1.0.30.app`.
    public var templateAppName: String {
        String(archivePath.split(separator: "/").first ?? "")
    }

    public init(url: URL, sha256: String, archivePath: String, version: String, licenseURL: URL) {
        self.url = url
        self.sha256 = sha256
        self.archivePath = archivePath
        self.version = version
        self.licenseURL = licenseURL
    }

    /// D3DMetal 4.0b3 as shipped in the Sikarugir Template 1.0.30 release.
    /// Apple's license allows non-commercial distribution of the framework and redistributables.
    public static let sikarugirTemplate = D3DMetalDownloadSource(
        url: URL(string: "https://github.com/Sikarugir-App/Template/releases/download/v1.0/Template-1.0.30.tar.xz")!,
        sha256: "addfb59e7eebf19a8a5cd119f968c73c6ab81ef0b3f6b47d4ebc74383e920eca",
        archivePath: "Template-1.0.30.app/Contents/SharedSupport/renderer/d3dmetal",
        version: "4.0b3",
        licenseURL: URL(string: "https://github.com/Sikarugir-App/Sikarugir/blob/main/D3DMetal/4.0/License.pdf")!
    )
}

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
