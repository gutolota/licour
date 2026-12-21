import Foundation

/// Runs a short-lived helper tool and collects its output.
///
/// Output goes to unlinked temporary files, never to a `Pipe`: reading a pipe only after
/// `waitUntilExit()` deadlocks once the child writes more than the pipe buffer (~64 KB) —
/// `zipinfo -1` on a 1.5 GB engine zip hung Licour forever — and draining pipes on helper
/// threads can starve when many tools run concurrently. A file never blocks the writer.
struct ProcessRunner {
    struct Result {
        let status: Int32
        let stdout: Data
        let stderr: Data
        var stderrText: String { String(data: stderr, encoding: .utf8) ?? "" }
        var stdoutText: String { String(data: stdout, encoding: .utf8) ?? "" }
    }

    static func run(_ executable: String, _ arguments: [String], environment: [String: String]? = nil) throws -> Result {
        let outHandle = try temporaryHandle()
        let errHandle = try temporaryHandle()
        defer {
            try? outHandle.close()
            try? errHandle.close()
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if let environment { process.environment = environment }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outHandle
        process.standardError = errHandle
        try process.run()
        process.waitUntilExit()
        return Result(status: process.terminationStatus, stdout: try readAll(outHandle), stderr: try readAll(errHandle))
    }

    /// Opens a read/write file and unlinks it immediately, so nothing is left behind on any exit path.
    private static func temporaryHandle() throws -> FileHandle {
        var template = Array(FileManager.default.temporaryDirectory
            .appendingPathComponent("licour-process.XXXXXX").path.utf8CString)
        let fd = template.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        template.withUnsafeBufferPointer { _ = unlink($0.baseAddress!) }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    private static func readAll(_ handle: FileHandle) throws -> Data {
        try handle.seek(toOffset: 0)
        return try handle.readToEnd() ?? Data()
    }
}
