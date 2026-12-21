import Foundation

/// Status of an individual host environment diagnostic check.
public enum DoctorCheckStatus: String, Codable, Sendable, Equatable {
    case pass
    case warning
    case fail
}

/// Single diagnostic check item reported by `SystemDoctor`.
public struct DoctorCheckResult: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let status: DoctorCheckStatus
    public let summary: String
    public let remediation: String?

    public init(
        id: String,
        title: String,
        status: DoctorCheckStatus,
        summary: String,
        remediation: String? = nil
    ) {
        self.id = id
        self.title = title
        self.status = status
        self.summary = summary
        self.remediation = remediation
    }
}

/// Aggregated host readiness report.
public struct DoctorReport: Codable, Sendable, Equatable {
    public let generatedAt: Date
    public let checks: [DoctorCheckResult]

    public init(generatedAt: Date = Date(), checks: [DoctorCheckResult]) {
        self.generatedAt = generatedAt
        self.checks = checks
    }

    public var hasFailures: Bool {
        checks.contains { $0.status == .fail }
    }
}

/// Runs read-only host checks for Apple Silicon, macOS version, Rosetta 2, CLI tools, and local layers.
public struct SystemDoctor: Sendable {
    public init() {}

    /// `engines`: installed engines; each arm64 engine gets a FEX check, and x86_64 engines get a
    /// check of the Wine runtime libraries in `paths`.
    public func run(engines: [InstalledEngine] = [], paths: LicourPaths = LicourPaths()) -> DoctorReport {
        var checks = [
            checkArchitecture(),
            checkMacOSVersion(),
            checkRosetta2(),
            checkRequiredTools(),
            checkLocalCompatibilityLayers()
        ] + engines.filter { $0.effectiveArchitecture == .arm64 }.map(checkFEX)
        if engines.contains(where: { $0.effectiveArchitecture == .x86_64 }) {
            checks.append(checkWineRuntime(paths: paths))
        }
        return DoctorReport(checks: checks)
    }

    /// x86_64 engines need libinotify, FreeType, GnuTLS and SDL2 from Licour's own runtime.
    func checkWineRuntime(paths: LicourPaths) -> DoctorCheckResult {
        let title = "Wine runtime (x86_64)"
        if let runtime = EngineManager.installedRuntime(paths: paths) {
            let parts = runtime.manifest.components.map { "\($0.name) \($0.version)" }.joined(separator: ", ")
            return DoctorCheckResult(id: "wine-runtime", title: title, status: .pass,
                                     summary: "Licour runtime \(runtime.manifest.version): \(parts) (\(runtime.directory.path))")
        }
        let remediation = "Build it with scripts/build-runtime.sh, then: licour engine import-runtime build/runtime/licour-runtime-x86_64-<version>"
        let legacy = paths.legacySikarugirTemplateApps()
            .map { $0.appendingPathComponent("Contents/Frameworks/libinotify.0.dylib") }
            .first { FileManager.default.fileExists(atPath: $0.path) }
        if let legacy {
            return DoctorCheckResult(id: "wine-runtime", title: title, status: .warning,
                                     summary: "Using the Sikarugir Template copy left by Licour 0.2.x (\(legacy.deletingLastPathComponent().path)); it is no longer updated.",
                                     remediation: remediation)
        }
        return DoctorCheckResult(id: "wine-runtime", title: title, status: .fail,
                                 summary: "No runtime libraries: wineserver cannot start without libinotify (\(paths.runtimeDirectory.path)).",
                                 remediation: remediation)
    }

    /// arm64 engines run x86-64 Windows code through FEX's ARM64EC module.
    func checkFEX(_ engine: InstalledEngine) -> DoctorCheckResult {
        let dll = engine.libDirectoryURL.appendingPathComponent("wine/aarch64-windows/libarm64ecfex.dll")
        if FileManager.default.fileExists(atPath: dll.path) {
            return DoctorCheckResult(
                id: "fex-\(engine.id)",
                title: "FEX (\(engine.name))",
                status: .pass,
                summary: "FEX: ok (\(dll.path))"
            )
        }
        return DoctorCheckResult(
            id: "fex-\(engine.id)",
            title: "FEX (\(engine.name))",
            status: .fail,
            summary: "FEX: missing (\(dll.path))",
            remediation: "Reinstall the engine: licour engine download metalsharp-wine-16-arm64"
        )
    }

    private func checkArchitecture() -> DoctorCheckResult {
        #if arch(arm64)
        return DoctorCheckResult(
            id: "architecture",
            title: "Apple Silicon architecture",
            status: .pass,
            summary: "Host running natively on arm64 (Apple Silicon)."
        )
        #else
        return DoctorCheckResult(
            id: "architecture",
            title: "Apple Silicon architecture",
            status: .fail,
            summary: "Unsupported primary target architecture (expected arm64).",
            remediation: "Licour v0.1 targets Apple Silicon Macs (M1 or later)."
        )
        #endif
    }

    private func checkMacOSVersion() -> DoctorCheckResult {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let versionText = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        if version.majorVersion >= 14 {
            return DoctorCheckResult(
                id: "macos-version",
                title: "macOS version",
                status: .pass,
                summary: "macOS \(versionText) detected (recommended minimum: 14.0+)."
            )
        }
        return DoctorCheckResult(
            id: "macos-version",
            title: "macOS version",
            status: .fail,
            summary: "macOS \(versionText) is below the 14.0 minimum requirement.",
            remediation: "Update to macOS 14 Sonoma or later."
        )
    }

    private func checkRosetta2() -> DoctorCheckResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/arch")
        process.arguments = ["-x86_64", "/usr/bin/true"]
        process.standardOutput = Pipe()
        process.standardError = Pipe()

        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                return DoctorCheckResult(
                    id: "rosetta2",
                    title: "Rosetta 2",
                    status: .pass,
                    summary: "Rosetta 2 active and working (arch -x86_64 OK)."
                )
            }
            return DoctorCheckResult(
                id: "rosetta2",
                title: "Rosetta 2",
                status: .fail,
                summary: "Rosetta 2 did not respond successfully (code \(process.terminationStatus)).",
                remediation: "Install with: softwareupdate --install-rosetta --agree-to-license"
            )
        } catch {
            return DoctorCheckResult(
                id: "rosetta2",
                title: "Rosetta 2",
                status: .fail,
                summary: "Error checking Rosetta 2: \(error.localizedDescription)",
                remediation: "Install with: softwareupdate --install-rosetta --agree-to-license"
            )
        }
    }

    private func checkRequiredTools() -> DoctorCheckResult {
        let fm = FileManager.default
        let tarOK = fm.isExecutableFile(atPath: "/usr/bin/tar")
        let curlOK = fm.isExecutableFile(atPath: "/usr/bin/curl")
        let xzPaths = ["/usr/bin/xz", "/opt/homebrew/bin/xz", "/usr/local/bin/xz"]
        let xzFound = xzPaths.first { fm.isExecutableFile(atPath: $0) }

        var missing: [String] = []
        if !tarOK { missing.append("tar") }
        if !curlOK { missing.append("curl") }
        if xzFound == nil { missing.append("xz") }

        if missing.isEmpty {
            return DoctorCheckResult(
                id: "cli-tools",
                title: "System tools",
                status: .pass,
                summary: "tar, curl and xz (\(xzFound ?? "xz")) available."
            )
        }

        let status: DoctorCheckStatus = (missing == ["xz"]) ? .warning : .fail
        return DoctorCheckResult(
            id: "cli-tools",
            title: "System tools",
            status: status,
            summary: "Missing tools: \(missing.joined(separator: ", ")).",
            remediation: missing.contains("xz") ? "Install xz via Homebrew: brew install xz" : nil
        )
    }

    private func checkLocalCompatibilityLayers() -> DoctorCheckResult {
        let fm = FileManager.default
        let home = NSHomeDirectory()
        let candidates: [(label: String, path: String)] = [
            ("CrossOver", "/Applications/CrossOver.app"),
            ("CrossOver (User)", "\(home)/Applications/CrossOver.app"),
            ("Sikarugir", "/Applications/Sikarugir.app"),
            ("Sikarugir (User)", "\(home)/Applications/Sikarugir.app"),
            ("Sikarugir Creator", "/Applications/Sikarugir Creator.app"),
            ("Sikarugir Creator (User)", "\(home)/Applications/Sikarugir Creator.app"),
            ("Sikarugir Engines", "\(home)/Library/Application Support/Sikarugir/Engines"),
            ("Game Porting Toolkit", "/Applications/Game Porting Toolkit.app"),
            ("D3DMetal Framework", "/Library/Developer/CommandLineTools/usr/lib/D3DMetal.framework")
        ]

        var detected = candidates.filter { fm.fileExists(atPath: $0.path) }.map { "\($0.label) (\($0.path))" }

        // Check Sikarugir wrapper apps for embedded D3DMetal.framework
        let sikarugirWrappersDir = URL(fileURLWithPath: "\(home)/Applications/Sikarugir", isDirectory: true)
        if let wrappers = try? fm.contentsOfDirectory(
            at: sikarugirWrappersDir,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for wrapper in wrappers where wrapper.pathExtension == "app" {
                let embeddedD3DMetal = wrapper.appendingPathComponent("Contents/SharedSupport/renderer/d3dmetal/external/D3DMetal.framework")
                if fm.fileExists(atPath: embeddedD3DMetal.path) {
                    detected.append("D3DMetal (\(wrapper.lastPathComponent))")
                }
            }
        }

        if detected.isEmpty {
            return DoctorCheckResult(
                id: "local-layers",
                title: "Detected local layers",
                status: .warning,
                summary: "No local Sikarugir, CrossOver or GPTK/D3DMetal installation detected (optional).",
                remediation: "In Phase 2 Licour will download WineCX + DXMT automatically and allow importing D3DMetal manually."
            )
        }

        return DoctorCheckResult(
            id: "local-layers",
            title: "Detected local layers",
            status: .pass,
            summary: "Detected: \(detected.joined(separator: ", "))."
        )
    }
}
