import Foundation

/// Where Steam games live across Licour bottles.
public enum GameStorageMode: String, Codable, Sendable, CaseIterable {
    /// One Licour-owned Steam library registered in every Steam bottle.
    case shared
    /// Each bottle keeps its own copy (optionally APFS-cloned between bottles).
    case isolated
}

extension LicourPaths {
    /// Steam library shared by every bottle in `.shared` mode.
    public var sharedSteamLibraryDirectory: URL {
        baseDirectory.appendingPathComponent("SharedSteamLibrary", isDirectory: true)
    }
}

/// Conservative text edits of Steam's `libraryfolders.vdf`.
///
/// Steam stores per-library data (`contentid`, `totalsize`, `apps`, ...) that a parse/re-serialise
/// round trip could drop or reorder, so entries are only ever appended or removed as whole blocks and
/// all other bytes are left untouched. Steam writes its own `steamapps/libraryfolder.vdf` marker into a
/// library the first time it uses it, so Licour does not create one.
enum LibraryFoldersEditor {
    static let defaultWindowsPath = "C:\\Program Files (x86)\\Steam"

    struct Entry {
        let key: String
        let path: String?
        let lineRange: Range<Int> // whole lines covering the entry (character offsets)
    }

    struct Document {
        let chars: [Character]
        let entries: [Entry]
        let closingBrace: Int // offset of the container's `}`
    }

    static func windowsPath(for url: URL) -> String {
        "Z:" + url.standardizedFileURL.path.replacingOccurrences(of: "/", with: "\\")
    }

    static func fresh() -> String {
        "\"libraryfolders\"\n{\n" + block(key: "0", path: defaultWindowsPath, label: "", indent: "\t") + "}\n"
    }

    /// Adds `url` unless an entry already maps to it. Returns nil when nothing changes.
    static func adding(_ url: URL, label: String, to text: String?, bottleURL: URL) throws -> String? {
        let original = text
        let text = text ?? fresh()
        let doc = try parse(text)
        if doc.entries.contains(where: { maps($0, to: url, bottleURL: bottleURL) }) { return original == nil ? text : nil }
        let used = Set(doc.entries.compactMap { Int($0.key) })
        let key = String((0...).first { !used.contains($0) }!)
        // Insert at the start of the closing brace's line, matching the indentation of existing entries.
        var lineStart = doc.closingBrace
        while lineStart > 0, doc.chars[lineStart - 1] != "\n" { lineStart -= 1 }
        let onOwnLine = doc.chars[lineStart..<doc.closingBrace].allSatisfy { $0 == " " || $0 == "\t" }
        let insertAt = onOwnLine ? lineStart : doc.closingBrace
        let prefix = onOwnLine ? "" : "\n"
        let new = prefix + block(key: key, path: windowsPath(for: url), label: label, indent: "\t")
        var chars = doc.chars
        chars.insert(contentsOf: Array(new), at: insertAt)
        return String(chars)
    }

    /// Removes every entry mapping to `url` (whole lines only). Returns nil when nothing changes.
    static func removing(_ url: URL, from text: String, bottleURL: URL) throws -> String? {
        let doc = try parse(text)
        let ranges = doc.entries.filter { maps($0, to: url, bottleURL: bottleURL) }.map(\.lineRange)
        guard !ranges.isEmpty else { return nil }
        var chars = doc.chars
        for range in ranges.sorted(by: { $0.lowerBound > $1.lowerBound }) { chars.removeSubrange(range) }
        return String(chars)
    }

    static func maps(_ entry: Entry, to url: URL, bottleURL: URL) -> Bool {
        guard let path = entry.path else { return false }
        return SteamLibraryScanner.mapWindowsPath(path, inBottle: bottleURL).standardizedFileURL.path
            == url.standardizedFileURL.path
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func block(key: String, path: String, label: String, indent: String) -> String {
        "\(indent)\"\(key)\"\n\(indent){\n\(indent)\t\"path\"\t\t\"\(escape(path))\"\n"
            + "\(indent)\t\"label\"\t\t\"\(escape(label))\"\n\(indent)\t\"contentid\"\t\t\"0\"\n"
            + "\(indent)\t\"totalsize\"\t\t\"0\"\n\(indent)\t\"apps\"\n\(indent)\t{\n\(indent)\t}\n\(indent)}\n"
    }

    // MARK: - Span scanner

    static func parse(_ text: String) throws -> Document {
        let c = Array(text)
        var i = 0
        func skip() {
            while i < c.count {
                if c[i].isWhitespace || c[i] == "\u{FEFF}" { i += 1; continue }
                if c[i] == "/", i + 1 < c.count, c[i + 1] == "/" {
                    while i < c.count, c[i] != "\n" { i += 1 }
                    continue
                }
                break
            }
        }
        func token() throws -> String {
            skip()
            guard i < c.count, c[i] != "{", c[i] != "}" else { throw VDFParserError.unexpectedEOF(context: "token") }
            var out = ""
            if c[i] == "\"" {
                i += 1
                while i < c.count, c[i] != "\"" {
                    if c[i] == "\\", i + 1 < c.count, c[i + 1] == "\\" || c[i + 1] == "\"" { i += 1 }
                    out.append(c[i])
                    i += 1
                }
                guard i < c.count else { throw VDFParserError.unterminatedString(offset: i) }
                i += 1
            } else {
                while i < c.count, !c[i].isWhitespace, !"{}\"".contains(c[i]) { out.append(c[i]); i += 1 }
            }
            return out
        }
        func skipBlock() throws { // i at "{"
            i += 1
            while true {
                skip()
                guard i < c.count else { throw VDFParserError.unexpectedEOF(context: "block missing '}'") }
                if c[i] == "}" { i += 1; return }
                _ = try token(); skip()
                guard i < c.count else { throw VDFParserError.unexpectedEOF(context: "value") }
                if c[i] == "{" { try skipBlock() } else { _ = try token() }
            }
        }
        // Find top-level "libraryfolders" block.
        while true {
            skip()
            guard i < c.count else { throw VDFParserError.unexpectedEOF(context: "libraryfolders") }
            let key = try token(); skip()
            guard i < c.count else { throw VDFParserError.unexpectedEOF(context: "value") }
            if c[i] == "{" {
                if key.lowercased() == "libraryfolders" { break }
                try skipBlock()
            } else { _ = try token() }
        }
        i += 1
        var entries: [Entry] = []
        while true {
            skip()
            guard i < c.count else { throw VDFParserError.unexpectedEOF(context: "block missing '}'") }
            if c[i] == "}" { break }
            var start = i
            let key = try token(); skip()
            guard i < c.count else { throw VDFParserError.unexpectedEOF(context: "value") }
            var path: String?
            if c[i] == "{" {
                let blockStart = i
                try skipBlock()
                let node = try VDFParser().parse("\"x\"" + String(c[blockStart..<i]))
                path = node[caseInsensitive: "x"]?[caseInsensitive: "path"]?.stringValue
            } else {
                path = try token()
            }
            var end = i
            // Expand to whole lines when the entry sits on its own lines.
            var s = start
            while s > 0, c[s - 1] == " " || c[s - 1] == "\t" { s -= 1 }
            if s == 0 || c[s - 1] == "\n" {
                var e = end
                while e < c.count, c[e] == " " || c[e] == "\t" || c[e] == "\r" { e += 1 }
                if e < c.count, c[e] == "\n" { start = s; end = e + 1 }
            }
            entries.append(Entry(key: key, path: Int(key) == nil ? nil : path, lineRange: start..<end))
        }
        return Document(chars: c, entries: entries, closingBrace: i)
    }

    /// Backs up the current file (once per change) and replaces it atomically.
    static func write(_ text: String, to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if fm.fileExists(atPath: url.path) {
            let backup = url.appendingPathExtension("licour-bak")
            try? fm.removeItem(at: backup)
            try fm.copyItem(at: url, to: backup)
        }
        try Data(text.utf8).write(to: url, options: .atomic)
    }
}
