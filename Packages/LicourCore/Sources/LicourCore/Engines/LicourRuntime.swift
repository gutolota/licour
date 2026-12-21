import Foundation

/// Licour's own x86_64 Wine runtime libraries, built by `scripts/build-runtime.sh` from pinned
/// official source tarballs and installed into `Engines/Layers/frameworks`.
public enum LicourRuntime {
    /// Libraries the x86_64 engines load by leaf name: libinotify is hard-linked by `wineserver`
    /// and `winebus.so`; FreeType, GnuTLS and SDL2 are opened with `dlopen` by Wine's Unix modules.
    public static let requiredLibraries = [
        "libinotify.0.dylib", "libfreetype.6.dylib", "libgnutls.30.dylib", "libSDL2-2.0.0.dylib"
    ]
    public static let manifestFileName = "RUNTIME.json"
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
    public let components: [Component]
}

/// An installed Licour runtime.
public struct InstalledRuntime: Sendable, Equatable {
    public let directory: URL
    public let manifest: LicourRuntimeManifest
}
