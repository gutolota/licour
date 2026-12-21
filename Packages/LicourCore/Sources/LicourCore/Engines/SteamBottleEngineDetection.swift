import Foundation

public enum SteamBottleEngineDetection {
    public static func suggestedEngine(at prefix: URL, among engines: [InstalledEngine]) -> InstalledEngine? {
        let system = prefix.appendingPathComponent("drive_c/windows/system32")
        let matches = engines.filter { engine in
            ["aarch64-windows", "x86_64-windows", "i386-windows"].contains { platform in
                let library = engine.rootURL.appendingPathComponent("lib/wine/\(platform)")
                return ["ntdll.dll", "kernel32.dll"].allSatisfy { name in
                    let source = system.appendingPathComponent(name)
                    let target = library.appendingPathComponent(name).resolvingSymlinksInPath()
                    guard let info = try? target.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                          info.isRegularFile == true, let size = info.fileSize, size > 0,
                          let entry = try? source.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
                    else { return false }
                    // A direct link identifies a specific installation, even for identical builds.
                    if entry.isSymbolicLink == true {
                        return source.resolvingSymlinksInPath().path == target.path
                    }
                    return entry.isRegularFile == true && entry.fileSize == size
                        && FileManager.default.contentsEqual(atPath: source.path, andPath: target.path)
                }
            }
        }
        return matches.count == 1 ? matches.first : nil
    }
}
