import Foundation

/// Display-only path anonymization.
///
/// When the environment variable `LICOUR_DISPLAY_USER` is set (for example `maverick`),
/// any occurrence of the real home directory (`/Users/<real-user>`) or the bare user name in
/// strings shown by the UI is replaced with `/Users/<display-user>`. Used for screenshots and
/// screen sharing; it never changes paths used for real file operations.
enum DisplayAnonymizer {
    static let displayUser: String? = {
        let value = ProcessInfo.processInfo.environment["LICOUR_DISPLAY_USER"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty == false) ? value : nil
    }()

    static func anonymize(_ text: String) -> String {
        guard let displayUser else { return text }
        let realHome = NSHomeDirectory()
        let realUser = NSUserName()
        var result = text.replacingOccurrences(of: realHome, with: "/Users/\(displayUser)")
        if !realUser.isEmpty, realUser != displayUser {
            result = result.replacingOccurrences(of: realUser, with: displayUser)
        }
        return result
    }
}

extension String {
    /// The string as it should be shown in the UI (anonymized when `LICOUR_DISPLAY_USER` is set).
    var forDisplay: String { DisplayAnonymizer.anonymize(self) }
}

extension URL {
    /// The file-system path as it should be shown in the UI.
    var displayPath: String { DisplayAnonymizer.anonymize(path) }
}
