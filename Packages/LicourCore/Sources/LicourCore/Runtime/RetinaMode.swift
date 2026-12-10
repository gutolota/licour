import Foundation

/// Wine Mac driver "Retina mode": expose the display's real pixels instead of points (half resolution).
/// Read when the driver starts, so changing it requires restarting the bottle's wineserver.
public enum RetinaMode {
    public static let registryKey = "HKCU\\Software\\Wine\\Mac Driver"

    public static func regArguments(enabled: Bool) -> [String] {
        ["add", registryKey, "/v", "RetinaMode", "/t", "REG_SZ", "/d", enabled ? "y" : "n", "/f"]
    }
}
