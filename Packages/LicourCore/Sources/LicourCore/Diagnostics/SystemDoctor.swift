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

    public func run() -> DoctorReport {
        let checks = [
            checkArchitecture(),
            checkMacOSVersion(),
            checkRosetta2(),
            checkRequiredTools(),
            checkLocalCompatibilityLayers()
        ]
        return DoctorReport(checks: checks)
    }

    private func checkArchitecture() -> DoctorCheckResult {
        #if arch(arm64)
        return DoctorCheckResult(
            id: "architecture",
            title: "Arquitetura Apple Silicon",
            status: .pass,
            summary: "Host executando nativamente em arm64 (Apple Silicon)."
        )
        #else
        return DoctorCheckResult(
            id: "architecture",
            title: "Arquitetura Apple Silicon",
            status: .fail,
            summary: "Arquitetura não suportada como alvo principal (esperado arm64).",
            remediation: "O Licour v0.1 tem como alvo Macs Apple Silicon (M1 ou superior)."
        )
        #endif
    }

    private func checkMacOSVersion() -> DoctorCheckResult {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let versionText = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        if version.majorVersion >= 14 {
            return DoctorCheckResult(
                id: "macos-version",
                title: "Versão do macOS",
                status: .pass,
                summary: "macOS \(versionText) detectado (mínimo recomendado: 14.0+)."
            )
        }
        return DoctorCheckResult(
            id: "macos-version",
            title: "Versão do macOS",
            status: .fail,
            summary: "macOS \(versionText) está abaixo do requisito mínimo 14.0.",
            remediation: "Atualize o sistema para macOS 14 Sonoma ou mais recente."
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
                    summary: "Rosetta 2 ativa e operacional (arch -x86_64 OK)."
                )
            }
            return DoctorCheckResult(
                id: "rosetta2",
                title: "Rosetta 2",
                status: .fail,
                summary: "Rosetta 2 não respondeu com sucesso (código \(process.terminationStatus)).",
                remediation: "Instale com: softwareupdate --install-rosetta --agree-to-license"
            )
        } catch {
            return DoctorCheckResult(
                id: "rosetta2",
                title: "Rosetta 2",
                status: .fail,
                summary: "Erro ao verificar Rosetta 2: \(error.localizedDescription)",
                remediation: "Instale com: softwareupdate --install-rosetta --agree-to-license"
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
                title: "Ferramentas de Sistema",
                status: .pass,
                summary: "tar, curl e xz (\(xzFound ?? "xz")) disponíveis."
            )
        }

        let status: DoctorCheckStatus = (missing == ["xz"]) ? .warning : .fail
        return DoctorCheckResult(
            id: "cli-tools",
            title: "Ferramentas de Sistema",
            status: status,
            summary: "Ferramentas ausentes: \(missing.joined(separator: ", ")).",
            remediation: missing.contains("xz") ? "Instale xz via Homebrew: brew install xz" : nil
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
                title: "Camadas Locais Detectadas",
                status: .warning,
                summary: "Nenhuma instalação local de Sikarugir, CrossOver ou GPTK/D3DMetal detectada (opcional).",
                remediation: "Na Fase 2 o Licour baixará WineCX + DXMT automaticamente e permitirá importar D3DMetal manualmente."
            )
        }

        return DoctorCheckResult(
            id: "local-layers",
            title: "Camadas Locais Detectadas",
            status: .pass,
            summary: "Detectado: \(detected.joined(separator: ", "))."
        )
    }
}
