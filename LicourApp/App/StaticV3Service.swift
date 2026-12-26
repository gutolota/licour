import Foundation

public struct StaticV3ActionResult: Sendable {
    public let succeeded: Bool
    public let summary: String
    public let rawOutput: String
}

public final class StaticV3Service: Sendable {
    public static let shared = StaticV3Service()

    public var toolchainsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Licour/Toolchains/llvm-mingw", isDirectory: true)
    }

    public func findARM64ECClang() -> URL? {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["LICOUR_ARM64EC_CLANG"], !env.isEmpty {
            let p = URL(fileURLWithPath: (env as NSString).expandingTildeInPath)
            if fm.isExecutableFile(atPath: p.path) { return p }
        }

        let searchRoots = [
            toolchainsDirectory,
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications/lab/llvm-mingw", isDirectory: true),
        ]
        for root in searchRoots where fm.fileExists(atPath: root.path) {
            if let e = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                for case let url as URL in e where url.lastPathComponent == "arm64ec-w64-mingw32-clang" {
                    if fm.isExecutableFile(atPath: url.path) {
                        return url
                    }
                }
            }
        }

        for dir in ["/opt/homebrew/bin", "/usr/local/bin"] {
            let cand = URL(fileURLWithPath: dir).appendingPathComponent("arm64ec-w64-mingw32-clang")
            if fm.isExecutableFile(atPath: cand.path) { return cand }
        }
        return nil
    }

    public func bundledCLIScript() -> URL? {
        let fm = FileManager.default
        if let res = Bundle.main.resourceURL {
            let bundled = res.appendingPathComponent("StaticV3/tools/licour_v3.py")
            if fm.fileExists(atPath: bundled.path) { return bundled }
        }
        let dev = fm.homeDirectoryForCurrentUser.appendingPathComponent("dev/licour-static-v3/tools/licour_v3.py")
        if fm.fileExists(atPath: dev.path) { return dev }
        return nil
    }

    public func findPythonWithCapstone() -> URL? {
        let fm = FileManager.default
        var candidates: [String] = []
        if let env = ProcessInfo.processInfo.environment["LICOUR_AOT_PYTHON"], !env.isEmpty {
            candidates.append(env)
        }
        let home = fm.homeDirectoryForCurrentUser.path
        candidates.append(contentsOf: [
            "\(home)/Library/Application Support/Licour/Python/.venv/bin/python3",
            "\(home)/dev/licour-recompiler/.venv/bin/python3",
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3",
        ])
        for path in candidates where fm.isExecutableFile(atPath: path) {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: path)
            proc.arguments = ["-c", "import capstone"]
            proc.standardOutput = Pipe()
            proc.standardError = Pipe()
            if (try? proc.run()) != nil {
                proc.waitUntilExit()
                if proc.terminationStatus == 0 {
                    return URL(fileURLWithPath: path)
                }
            }
        }
        return nil
    }

    /// Downloads and extracts the official `mstorsjo/llvm-mingw` macOS universal UCRT release
    /// into `~/Library/Application Support/Licour/Toolchains/llvm-mingw/`.
    public func installARM64ECToolchain() async throws -> URL {
        let apiURL = URL(string: "https://api.github.com/repos/mstorsjo/llvm-mingw/releases/latest")!
        var req = URLRequest(url: apiURL)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("Licour/0.5.0-beta.1", forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw NSError(domain: "StaticV3Service", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Could not query mstorsjo/llvm-mingw releases from GitHub."
            ])
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let assets = json["assets"] as? [[String: Any]],
              let asset = assets.first(where: {
                  let name = ($0["name"] as? String) ?? ""
                  return name.hasSuffix("-ucrt-macos-universal.tar.xz")
              }),
              let downloadURLStr = asset["browser_download_url"] as? String else {
            throw NSError(domain: "StaticV3Service", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "No macOS universal UCRT release asset found in mstorsjo/llvm-mingw."
            ])
        }

        let fm = FileManager.default
        let dest = toolchainsDirectory
        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
        let tmpArchive = fm.temporaryDirectory.appendingPathComponent("llvm-mingw-\(UUID().uuidString).tar.xz")
        defer { try? fm.removeItem(at: tmpArchive) }

        let dl = try await runProcess("/usr/bin/curl", arguments: ["-fL", "--retry", "2", "-o", tmpArchive.path, downloadURLStr])
        guard dl.status == 0 else {
            throw NSError(domain: "StaticV3Service", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Download failed: \(dl.stderr.suffix(300))"
            ])
        }

        let extract = try await runProcess("/usr/bin/tar", arguments: ["-xf", tmpArchive.path, "-C", dest.path])
        guard extract.status == 0 else {
            throw NSError(domain: "StaticV3Service", code: 4, userInfo: [
                NSLocalizedDescriptionKey: "Extraction failed: \(extract.stderr.suffix(300))"
            ])
        }

        guard let clang = findARM64ECClang() else {
            throw NSError(domain: "StaticV3Service", code: 5, userInfo: [
                NSLocalizedDescriptionKey: "Toolchain extracted, but arm64ec-w64-mingw32-clang was not found."
            ])
        }
        return clang
    }

    public func applyStaticV3(to peURL: URL, allowFEXFallback: Bool = true) async -> StaticV3ActionResult {
        guard let cli = bundledCLIScript() else {
            return StaticV3ActionResult(succeeded: false, summary: "StaticV3 scripts not bundled.", rawOutput: "")
        }
        guard let py = findPythonWithCapstone() else {
            return StaticV3ActionResult(succeeded: false, summary: "Python 3 with 'capstone' module not found.", rawOutput: "")
        }
        guard let clang = findARM64ECClang() else {
            return StaticV3ActionResult(succeeded: false, summary: "ARM64EC toolchain not installed. Install it in Engines first.", rawOutput: "")
        }

        var args = ["-B", cli.path, "apply", peURL.path]
        if allowFEXFallback {
            args.append("--allow-fex-fallback")
        }
        do {
            let res = try await runProcess(py.path, arguments: args, extraEnv: ["LICOUR_ARM64EC_CLANG": clang.path])
            if res.status == 0 {
                return StaticV3ActionResult(
                    succeeded: true,
                    summary: "Static v3 applied to \(peURL.lastPathComponent) (backup saved as \(peURL.lastPathComponent).licour_orig).",
                    rawOutput: res.stdout
                )
            }
            let detail = res.stderr.isEmpty ? res.stdout : res.stderr
            return StaticV3ActionResult(
                succeeded: false,
                summary: "Recompilation failed (exit \(res.status)).",
                rawOutput: String(detail.suffix(1200))
            )
        } catch {
            return StaticV3ActionResult(succeeded: false, summary: error.localizedDescription, rawOutput: "")
        }
    }

    public func restoreStaticV3(in url: URL) async -> StaticV3ActionResult {
        guard let cli = bundledCLIScript() else {
            return StaticV3ActionResult(succeeded: false, summary: "StaticV3 scripts not bundled.", rawOutput: "")
        }
        guard let py = findPythonWithCapstone() else {
            return StaticV3ActionResult(succeeded: false, summary: "Python 3 with 'capstone' module not found.", rawOutput: "")
        }
        do {
            let res = try await runProcess(py.path, arguments: ["-B", cli.path, "restore", url.path])
            if res.status == 0 {
                return StaticV3ActionResult(
                    succeeded: true,
                    summary: "Original files restored in \(url.lastPathComponent).",
                    rawOutput: res.stdout
                )
            }
            return StaticV3ActionResult(
                succeeded: false,
                summary: "Restore failed (exit \(res.status)).",
                rawOutput: res.stderr
            )
        } catch {
            return StaticV3ActionResult(succeeded: false, summary: error.localizedDescription, rawOutput: "")
        }
    }

    private func runProcess(
        _ executable: String,
        arguments: [String],
        extraEnv: [String: String] = [:]
    ) async throws -> (status: Int32, stdout: String, stderr: String) {
        try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: executable)
                proc.arguments = arguments
                var env = ProcessInfo.processInfo.environment
                for (k, v) in extraEnv { env[k] = v }
                proc.environment = env
                let outPipe = Pipe()
                let errPipe = Pipe()
                proc.standardOutput = outPipe
                proc.standardError = errPipe
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    let outStr = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    cont.resume(returning: (proc.terminationStatus, outStr, errStr))
                } catch {
                    cont.resume(throwing: error)
                }
            }
        }
    }
}
