import Foundation

/// Makes Wine run Steam's CEF helper with `--in-process-gpu`, as CrossOver/WineCX does.
///
/// Without it, `steamwebhelper.exe` runs a separate GPU process that falls back to software
/// rendering ~2 minutes after start; the Steam overlay UI then never delivers frames to the
/// game ("10 seconds since last frame from ui process") and Steam stalls.
///
/// Sikarugir Wine 11's `kernelbase.dll` already has a per-executable command-line append table
/// (`hack_append_command_line`) with an unused entry `\Tools\Launcher.exe` → ` --in-process-gpu`.
/// The patch retargets that entry's name to `steamwebhelper.exe` (same or shorter length),
/// in place. Any other layout is refused (fail closed).
public enum SteamWebHelperPatch {
    public enum Outcome: Equatable, Sendable {
        case patched
        case alreadyPatched
        case unsupported
    }

    public enum PatchResult: Equatable, Sendable {
        case patched(Data)
        case alreadyPatched
        case unsupported
    }

    private static func utf16z(_ s: String) -> Data {
        s.data(using: .utf16LittleEndian)! + Data(count: 2)
    }

    static let targetName = "steamwebhelper.exe"
    static let donorName = "\\Tools\\Launcher.exe"
    static let donorArgs = " --in-process-gpu"

    public static func patch(_ data: Data) -> PatchResult {
        // Licour Wine compiles the switch into kernelbase; its literals need not be adjacent.
        // Never retarget a donor when the helper is already referenced but the switch is absent.
        if data.range(of: utf16z(targetName)) != nil {
            return data.range(of: utf16z(donorArgs)) == nil ? .unsupported : .alreadyPatched
        }

        let donor = utf16z(donorName)
        guard let first = data.range(of: donor),
              data.range(of: donor, in: first.upperBound..<data.endIndex) == nil else {
            return .unsupported
        }
        // Skip alignment padding, then the entry's append string must follow.
        var cursor = first.upperBound
        while cursor < data.endIndex, cursor - first.upperBound < 8, data[cursor] == 0 { cursor += 1 }
        if (cursor - data.startIndex) % 2 != 0 { cursor -= 1 }
        let args = utf16z(donorArgs)
        guard cursor + args.count <= data.endIndex,
              data.subdata(in: cursor..<(cursor + args.count)) == args else {
            return .unsupported
        }

        var replacement = utf16z(targetName)
        replacement += Data(count: donor.count - replacement.count)
        var out = data
        out.replaceSubrange(first, with: replacement)
        return .patched(out)
    }

    /// Patches `lib/wine/x86_64-windows/kernelbase.dll` of the engine owning `wineBinaryURL`,
    /// keeping the original as `kernelbase.dll.licour-orig`.
    @discardableResult
    public static func apply(wineBinaryURL: URL) throws -> Outcome {
        let root = wineBinaryURL.deletingLastPathComponent().deletingLastPathComponent()
        let dll = root.appendingPathComponent("lib/wine/x86_64-windows/kernelbase.dll")
        guard FileManager.default.fileExists(atPath: dll.path) else { return .unsupported }
        let original = try Data(contentsOf: dll)
        switch patch(original) {
        case .alreadyPatched: return .alreadyPatched
        case .unsupported: return .unsupported
        case .patched(let out):
            let backup = dll.appendingPathExtension("licour-orig")
            if !FileManager.default.fileExists(atPath: backup.path) {
                try original.write(to: backup)
            }
            try out.write(to: dll, options: .atomic)
            return .patched
        }
    }
}
