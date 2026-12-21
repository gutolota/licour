import Foundation

/// Licour's own x86_64 Wine runtime libraries, built by `scripts/build-runtime.sh` from pinned
/// official source tarballs and installed into `Engines/Layers/frameworks`.
public enum LicourRuntime {
    /// Libraries the x86_64 engines load by leaf name: libinotify is hard-linked by `wineserver`
    /// and `winebus.so`; FreeType, GnuTLS and SDL2 are opened with `dlopen` by Wine's Unix modules.
    public static let requiredLibraries = [
        "libinotify.0.dylib", "libfreetype.6.dylib", "libgnutls.30.dylib", "libSDL2-2.0.0.dylib",
        "libnettle.8.dylib", "libhogweed.6.dylib", "libgmp.10.dylib", "libtasn1.6.dylib"
    ]
    public static let manifestFileName = "RUNTIME.json"

    // Keep in sync with COMPONENTS in build-runtime.sh. Never derive paths from untrusted JSON.
    static let licenseFiles = [
        "libinotify": ["LICENSE"], "SDL2": ["LICENSE.txt"],
        "freetype": ["LICENSE.TXT", "FTL.TXT", "GPLv2.TXT"],
        "gmp": ["COPYING.LESSERv3", "COPYINGv2", "COPYINGv3"],
        "nettle": ["COPYING.LESSERv3", "COPYINGv2", "COPYINGv3"],
        "libtasn1": ["COPYING.LESSERv2", "COPYING"],
        "gnutls": ["COPYING.LESSERv2", "COPYING"]
    ]

    static func isDirectory(_ url: URL) -> Bool {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return attrs?[.type] as? FileAttributeType == .typeDirectory
    }

    /// Both layouts use plain files (the builder dereferences sonames). Reject even internal
    /// symlinks rather than propagate a link whose meaning changes when lib/ is flattened.
    static func validate(_ root: URL, installed: Bool) throws -> LicourRuntimeManifest {
        func invalid(_ reason: String) -> EngineManagerError { .invalidRuntime(root, reason: reason) }
        func file(_ parent: URL, _ name: String) throws -> URL {
            let url = parent.appendingPathComponent(name)
            guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
                  attrs[.type] as? FileAttributeType == .typeRegular,
                  (attrs[.referenceCount] as? NSNumber)?.intValue == 1,
                  let size = attrs[.size] as? NSNumber, size.intValue > 0,
                  name != manifestFileName || size.intValue <= 1_048_576 else {
                throw invalid("missing or unsafe file: \(name)")
            }
            return url
        }
        guard root.isFileURL, isDirectory(root) else {
            throw invalid("select the build output directory; archives and links are not supported")
        }
        let json = try file(root, manifestFileName)
        guard let data = try? Data(contentsOf: json),
              let manifest = try? JSONDecoder().decode(LicourRuntimeManifest.self, from: data),
              manifest.name == "licour-runtime", manifest.architecture == "x86_64",
              !manifest.version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              manifest.libraries?.sorted() == requiredLibraries.sorted(),
              manifest.components.map(\.name).sorted() == licenseFiles.keys.sorted(),
              manifest.components.allSatisfy({ component in
                  !component.version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                  !component.license.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                  component.sha256.utf8.count == 64 && component.sha256.allSatisfy(\.isHexDigit) &&
                  URL(string: component.url)?.scheme == "https" && URL(string: component.url)?.host?.isEmpty == false
              }) else { throw invalid("invalid RUNTIME.json or incomplete component/library list") }

        let lib = installed ? root : root.appendingPathComponent("lib")
        guard isDirectory(lib) else { throw invalid("missing or unsafe lib directory") }
        for name in requiredLibraries {
            let url = try file(lib, name)
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            guard let header = try handle.read(upToCount: 32), header.count == 32,
                  header.prefix(8).elementsEqual([0xcf, 0xfa, 0xed, 0xfe, 7, 0, 0, 1]),
                  header[12..<16].elementsEqual([6, 0, 0, 0]) else { // MH_DYLIB
                throw invalid("\(name) is not a thin x86_64 Mach-O dylib")
            }
        }
        let licenses = root.appendingPathComponent("licenses")
        guard isDirectory(licenses) else { throw invalid("missing or unsafe licenses directory") }
        for (name, files) in licenseFiles {
            let dir = licenses.appendingPathComponent(name)
            guard isDirectory(dir) else { throw invalid("missing or unsafe licenses/\(name)") }
            for name in files { _ = try file(dir, name) }
        }
        return manifest
    }
}

/// `RUNTIME.json` written by `scripts/build-runtime.sh`.
public struct LicourRuntimeManifest: Codable, Sendable, Equatable {
    public struct Component: Codable, Sendable, Equatable {
        public let name: String
        public let version: String
        public let license: String
        public let url: String
        public let sha256: String
    }

    public let name: String
    public let version: String
    public let architecture: String
    public let minimumMacOS: String?
    public let libraries: [String]?
    public let components: [Component]
}

/// An installed Licour runtime.
public struct InstalledRuntime: Sendable, Equatable {
    public let directory: URL
    public let manifest: LicourRuntimeManifest
}
