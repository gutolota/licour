import Foundation

/// Reads the CPU type of a thin 64-bit Mach-O. Fat binaries and scripts return nil (caller treats as x86_64).
enum MachOArchitecture {
    static func detect(_ url: URL) -> EngineArchitecture? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 8), data.count == 8 else { return nil }
        let magic = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: UInt32.self) }
        let cpu = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: UInt32.self) }
        guard magic == 0xfeedfacf else { return nil }   // MH_MAGIC_64, little-endian
        switch cpu {
        case 0x0100000c: return .arm64                   // CPU_TYPE_ARM64
        case 0x01000007: return .x86_64                  // CPU_TYPE_X86_64
        default: return nil
        }
    }

    /// Architecture of an engine. Some engines (e.g. the MetalSharp-Wine tarball) ship `bin/wine`
    /// as a shell script that execs a Mach-O loader, so fall back to the loader and `wineserver`
    /// in the same `bin` directory.
    static func detectEngine(wineBinary: URL) -> EngineArchitecture? {
        let bin = wineBinary.deletingLastPathComponent()
        let candidates = [wineBinary] + ["wine-launcher", "wineserver"].map { bin.appendingPathComponent($0) }
        for candidate in candidates {
            if let arch = detect(candidate) { return arch }
        }
        return nil
    }
}
