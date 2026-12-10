import Foundation

/// Node in a parsed Valve Data Format (VDF / ACF) document.
public enum VDFNode: Sendable, Equatable {
    case string(String)
    case dictionary([String: VDFNode])

    public var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    public var dictionaryValue: [String: VDFNode]? {
        if case .dictionary(let dict) = self { return dict }
        return nil
    }

    /// Case-insensitive dictionary lookup (Steam VDF keys vary in casing across client versions).
    public subscript(caseInsensitive key: String) -> VDFNode? {
        guard case .dictionary(let dict) = self else { return nil }
        if let exact = dict[key] { return exact }
        let target = key.lowercased()
        return dict.first { $0.key.lowercased() == target }?.value
    }
}

/// Errors emitted when parsing invalid VDF/ACF text.
public enum VDFParserError: Error, LocalizedError, Sendable, Equatable {
    case unexpectedEOF(context: String)
    case unexpectedCharacter(Character, offset: Int)
    case expectedOpeningBrace(key: String, offset: Int)
    case expectedValueOrBlock(key: String, offset: Int)
    case unterminatedString(offset: Int)

    public var errorDescription: String? {
        switch self {
        case .unexpectedEOF(let context):
            return "Fim inesperado no arquivo VDF (\(context))."
        case .unexpectedCharacter(let char, let offset):
            return "Caractere inesperado '\(char)' na posição \(offset) do VDF."
        case .expectedOpeningBrace(let key, let offset):
            return "Esperado '{' após a chave '\(key)' na posição \(offset)."
        case .expectedValueOrBlock(let key, let offset):
            return "Esperado valor ou bloco '{...}' para '\(key)' na posição \(offset)."
        case .unterminatedString(let offset):
            return "String VDF não terminada iniciada na posição \(offset)."
        }
    }
}

/// Pure Swift recursive-descent parser for Valve Data Format (`.vdf` / `.acf`).
public struct VDFParser: Sendable {
    public init() {}

    public func parse(_ input: String) throws -> VDFNode {
        var scanner = Scanner(scalars: Array(input.unicodeScalars))
        let root = try parseDictionary(scanner: &scanner, expectingClosingBrace: false)
        return .dictionary(root)
    }

    private func parseDictionary(
        scanner: inout Scanner,
        expectingClosingBrace: Bool
    ) throws -> [String: VDFNode] {
        var dict: [String: VDFNode] = [:]

        while true {
            scanner.skipWhitespaceAndComments()
            guard let peek = scanner.peek() else {
                if expectingClosingBrace {
                    throw VDFParserError.unexpectedEOF(context: "bloco sem '}'")
                }
                break
            }

            if peek == "}" {
                if expectingClosingBrace {
                    scanner.advance()
                    break
                } else {
                    throw VDFParserError.unexpectedCharacter("}", offset: scanner.offset)
                }
            }

            let key = try scanner.readToken()
            scanner.skipWhitespaceAndComments()

            guard let valueStart = scanner.peek() else {
                throw VDFParserError.unexpectedEOF(context: "valor para chave '\(key)'")
            }

            if valueStart == "{" {
                scanner.advance()
                let nested = try parseDictionary(scanner: &scanner, expectingClosingBrace: true)
                dict[key] = .dictionary(nested)
            } else if valueStart == "}" {
                throw VDFParserError.expectedValueOrBlock(key: key, offset: scanner.offset)
            } else {
                let value = try scanner.readToken()
                dict[key] = .string(value)
            }
        }

        return dict
    }

    private struct Scanner {
        let scalars: [UnicodeScalar]
        var index: Int = 0

        var offset: Int { index }

        func peek() -> Character? {
            guard index < scalars.count else { return nil }
            return Character(scalars[index])
        }

        mutating func advance() {
            if index < scalars.count {
                index += 1
            }
        }

        mutating func skipWhitespaceAndComments() {
            while index < scalars.count {
                let scalar = scalars[index]
                if CharacterSet.whitespacesAndNewlines.contains(scalar) || scalar == "\u{FEFF}" {
                    index += 1
                    continue
                }
                // Single-line `//` comment
                if scalar == "/", index + 1 < scalars.count, scalars[index + 1] == "/" {
                    index += 2
                    while index < scalars.count && scalars[index] != "\n" {
                        index += 1
                    }
                    continue
                }
                break
            }
        }

        mutating func readToken() throws -> String {
            skipWhitespaceAndComments()
            guard let first = peek() else {
                throw VDFParserError.unexpectedEOF(context: "lendo token")
            }
            if first == "\"" {
                return try readQuotedString()
            }
            if first == "{" || first == "}" {
                throw VDFParserError.unexpectedCharacter(first, offset: index)
            }
            var result = ""
            while let ch = peek() {
                let scalar = scalars[index]
                if CharacterSet.whitespacesAndNewlines.contains(scalar) || ch == "{" || ch == "}" || ch == "\"" {
                    break
                }
                result.append(ch)
                advance()
            }
            return result
        }

        mutating func readQuotedString() throws -> String {
            let startOffset = index
            advance() // consume opening `"`
            var output = ""
            while index < scalars.count {
                let ch = Character(scalars[index])
                if ch == "\"" {
                    advance()
                    return output
                }
                if ch == "\\" {
                    advance()
                    guard index < scalars.count else {
                        throw VDFParserError.unterminatedString(offset: startOffset)
                    }
                    let escaped = Character(scalars[index])
                    switch escaped {
                    case "\"": output.append("\"")
                    case "\\": output.append("\\")
                    case "n": output.append("\n")
                    case "t": output.append("\t")
                    case "r": output.append("\r")
                    default:
                        output.append("\\")
                        output.append(escaped)
                    }
                    advance()
                    continue
                }
                output.append(ch)
                advance()
            }
            throw VDFParserError.unterminatedString(offset: startOffset)
        }
    }
}

/// Represents an installed Steam game parsed from `appmanifest_<appid>.acf`.
public struct SteamAppManifest: Codable, Sendable, Equatable, Identifiable {
    public let appID: Int
    public let name: String
    public let installDir: String
    public let stateFlags: Int
    public let sizeOnDisk: UInt64
    public let libraryPath: URL

    public var id: Int { appID }

    /// Full path to the installed game directory inside `steamapps/common`.
    public var installDirectoryURL: URL {
        libraryPath
            .appendingPathComponent("steamapps", isDirectory: true)
            .appendingPathComponent("common", isDirectory: true)
            .appendingPathComponent(installDir, isDirectory: true)
    }

    public init(
        appID: Int,
        name: String,
        installDir: String,
        stateFlags: Int = 4,
        sizeOnDisk: UInt64 = 0,
        libraryPath: URL
    ) {
        self.appID = appID
        self.name = name
        self.installDir = installDir
        self.stateFlags = stateFlags
        self.sizeOnDisk = sizeOnDisk
        self.libraryPath = libraryPath
    }
}

/// Scans Steam libraries and `appmanifest_*.acf` files inside a Wine bottle.
public struct SteamLibraryScanner: Sendable {
    private let parser = VDFParser()

    public init() {}

    /// Maps a Windows path (such as `C:\Program Files (x86)\Steam` or `Z:\Volumes\SSD\Steam`) into a macOS `URL`.
    public static func mapWindowsPath(_ windowsPath: String, inBottle bottleURL: URL) -> URL {
        let normalized = windowsPath.replacingOccurrences(of: "\\", with: "/")
        let lowered = normalized.lowercased()

        if lowered.hasPrefix("c:/") {
            let relative = String(normalized.dropFirst(3))
            return bottleURL
                .appendingPathComponent("drive_c", isDirectory: true)
                .appendingPathComponent(relative, isDirectory: true)
                .standardizedFileURL
        }
        if lowered == "c:" {
            return bottleURL.appendingPathComponent("drive_c", isDirectory: true).standardizedFileURL
        }
        if lowered.hasPrefix("z:/") {
            let absoluteMacPath = "/" + String(normalized.dropFirst(3))
            return URL(fileURLWithPath: absoluteMacPath, isDirectory: true).standardizedFileURL
        }
        if lowered == "z:" {
            return URL(fileURLWithPath: "/", isDirectory: true)
        }
        return URL(fileURLWithPath: normalized, isDirectory: true).standardizedFileURL
    }

    /// Parses `libraryfolders.vdf` and returns all Steam library root URLs on macOS.
    public func parseLibraryFolders(vdfURL: URL, bottleURL: URL) throws -> [URL] {
        let content = try String(contentsOf: vdfURL, encoding: .utf8)
        let root = try parser.parse(content)
        let container = root[caseInsensitive: "libraryfolders"] ?? root
        guard let entries = container.dictionaryValue else { return [] }

        var urls: [URL] = []
        let sortedKeys = entries.keys.sorted()
        for key in sortedKeys {
            guard Int(key) != nil, let node = entries[key] else { continue }
            if let legacyPath = node.stringValue {
                urls.append(Self.mapWindowsPath(legacyPath, inBottle: bottleURL))
            } else if let pathValue = node[caseInsensitive: "path"]?.stringValue {
                urls.append(Self.mapWindowsPath(pathValue, inBottle: bottleURL))
            }
        }
        return urls
    }

    /// Parses a single `appmanifest_<appid>.acf` file.
    public func parseAppManifest(acfURL: URL, libraryPath: URL) throws -> SteamAppManifest? {
        let content = try String(contentsOf: acfURL, encoding: .utf8)
        let root = try parser.parse(content)
        let appState = root[caseInsensitive: "AppState"] ?? root

        guard
            let appIDString = appState[caseInsensitive: "appid"]?.stringValue,
            let appID = Int(appIDString),
            let name = appState[caseInsensitive: "name"]?.stringValue,
            let installDir = appState[caseInsensitive: "installdir"]?.stringValue
        else {
            return nil
        }

        let stateFlags = Int(appState[caseInsensitive: "StateFlags"]?.stringValue ?? "0") ?? 0
        let sizeOnDisk = UInt64(appState[caseInsensitive: "SizeOnDisk"]?.stringValue ?? "0") ?? 0

        return SteamAppManifest(
            appID: appID,
            name: name,
            installDir: installDir,
            stateFlags: stateFlags,
            sizeOnDisk: sizeOnDisk,
            libraryPath: libraryPath
        )
    }

    /// Scans all configured Steam libraries in a bottle and returns discovered installed apps.
    public func scanInstalledGames(inBottle bottleURL: URL) throws -> [SteamAppManifest] {
        let fm = FileManager.default
        let primarySteam = bottleURL
            .appendingPathComponent("drive_c", isDirectory: true)
            .appendingPathComponent("Program Files (x86)", isDirectory: true)
            .appendingPathComponent("Steam", isDirectory: true)
        let libraryVDF = primarySteam
            .appendingPathComponent("steamapps", isDirectory: true)
            .appendingPathComponent("libraryfolders.vdf", isDirectory: false)

        var libraryRoots: [URL] = []
        if fm.fileExists(atPath: libraryVDF.path) {
            libraryRoots = try parseLibraryFolders(vdfURL: libraryVDF, bottleURL: bottleURL)
        }
        if !libraryRoots.contains(where: { $0.standardizedFileURL == primarySteam.standardizedFileURL }) {
            libraryRoots.insert(primarySteam.standardizedFileURL, at: 0)
        }

        var manifestsByAppID: [Int: SteamAppManifest] = [:]
        for library in libraryRoots {
            let steamappsDir = library.appendingPathComponent("steamapps", isDirectory: true)
            guard fm.fileExists(atPath: steamappsDir.path) else { continue }
            let files = try fm.contentsOfDirectory(
                at: steamappsDir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            )
            for file in files where file.lastPathComponent.hasPrefix("appmanifest_") && file.pathExtension == "acf" {
                if let manifest = try parseAppManifest(acfURL: file, libraryPath: library) {
                    manifestsByAppID[manifest.appID] = manifest
                }
            }
        }

        return manifestsByAppID.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }
}
