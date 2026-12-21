import CryptoKit
import Foundation

/// One atomic record per identity, so unrelated writes cannot clobber each other.
public struct CompatibilityStore: Sendable {
    public struct Key: Hashable, Sendable {
        fileprivate let digest: String
    }

    private struct Record: Codable {
        let key: String
        let action: Compatibility.Action
    }

    private let directory: URL
    private let write: @Sendable (Data, URL) throws -> Void

    public init(paths: LicourPaths) {
        self.init(paths: paths, write: { try $0.write(to: $1, options: .atomic) })
    }

    init(paths: LicourPaths, write: @escaping @Sendable (Data, URL) throws -> Void) {
        directory = paths.baseDirectory.appendingPathComponent("Compatibility", isDirectory: true)
        self.write = write
    }

    /// Compute off the main actor. The fixed-size binary digest separates the
    /// variable-length executable from the versioned context unambiguously.
    public static func key(executable: URL, engineVersion: String, bottleID: UUID) throws -> Key {
        let file = try FileHandle(forReadingFrom: executable)
        defer { try? file.close() }
        var binary = SHA256()
        while let chunk = try file.read(upToCount: 1_048_576), !chunk.isEmpty {
            binary.update(data: chunk)
        }
        var identity = SHA256()
        identity.update(data: Data(binary.finalize()))
        identity.update(data: Data("licour:1:\(bottleID.uuidString):\(engineVersion)".utf8))
        return Key(digest: identity.finalize().map { String(format: "%02x", $0) }.joined())
    }

    func file(for key: Key) -> URL {
        directory.appendingPathComponent(key.digest + ".json")
    }

    public func load(_ key: Key) throws -> Compatibility.Action? {
        let data: Data
        do { data = try Data(contentsOf: file(for: key)) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        guard let record = try? JSONDecoder().decode(Record.self, from: data),
              record.key == key.digest, record.action.isOverride else { return nil }
        return record.action
    }

    public func save(_ action: Compatibility.Action, for key: Key, confirmed: Bool) throws {
        guard confirmed, action.isOverride else { return }
        let data = try JSONEncoder().encode(Record(key: key.digest, action: action))
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try write(data, file(for: key))
    }

    public func forget(_ key: Key) throws {
        do { try FileManager.default.removeItem(at: file(for: key)) }
        catch CocoaError.fileNoSuchFile { return }
    }
}
