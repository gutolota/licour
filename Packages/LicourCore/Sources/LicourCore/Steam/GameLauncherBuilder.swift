import CoreGraphics
import Darwin
import Foundation
import ImageIO

/// Locally generated, opt-in app bundles. The display name is not an ownership key.
public struct GameLauncherBuilder: Sendable {
    public enum Failure: LocalizedError {
        case invalidIdentity, unsafeDirectory, signingFailed

        public var errorDescription: String? {
            switch self {
            case .invalidIdentity: "Invalid game shortcut identity."
            case .unsafeDirectory: "The shortcut folder is not a regular directory."
            case .signingFailed: "Could not sign the game shortcut."
            }
        }
    }

    public static var defaultDestination: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/Licour Games", isDirectory: true)
    }

    private let destination: URL
    private var fm: FileManager { .default }

    public init(destination: URL = Self.defaultDestination) { self.destination = destination }

    public func existing(bottleID: UUID, appID: Int) -> URL? {
        guard let playURL = LicourURL.play(bottleID: bottleID, appID: appID), isDirectory(destination),
              let entries = try? fm.contentsOfDirectory(at: destination, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        else { return nil }
        return entries.first { owns($0, bottleID: bottleID, appID: appID, playURL: playURL) }
            .map { destination.appendingPathComponent($0.lastPathComponent, isDirectory: true) }
    }

    @discardableResult
    public func remove(bottleID: UUID, appID: Int) throws -> Bool {
        guard let playURL = LicourURL.play(bottleID: bottleID, appID: appID),
              let item = existing(bottleID: bottleID, appID: appID) else { return false }
        let staging = destination.appendingPathComponent(".licour-remove-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        // Only remove the empty staging directory on failure, never an unknown item inside it.
        defer { _ = rmdir(staging.path) }
        let held = staging.appendingPathComponent(item.lastPathComponent, isDirectory: true)
        try moveExclusively(item, to: held)
        guard owns(held, bottleID: bottleID, appID: appID, playURL: playURL) else {
            try moveExclusively(held, to: item)
            return false
        }
        try fm.removeItem(at: held)
        return true
    }

    private func moveExclusively(_ source: URL, to target: URL) throws {
        guard renamex_np(source.path, target.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    @discardableResult
    public func build(name: String, bottleID: UUID, appID: Int, artwork: [URL] = [], fallbackIcon: URL? = nil) throws -> URL {
        guard let playURL = LicourURL.play(bottleID: bottleID, appID: appID) else { throw Failure.invalidIdentity }
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        guard isDirectory(destination) else { throw Failure.unsafeDirectory }
        if let existing = existing(bottleID: bottleID, appID: appID) { return existing }

        let staging = destination.appendingPathComponent(".licour-\(UUID())", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        let bundle = staging.appendingPathComponent("Shortcut.app", isDirectory: true)
        let contents = bundle.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
        let executable = macOS.appendingPathComponent("launcher")
        try script(playURL).write(to: executable, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let info: [String: Any] = [
            "CFBundleExecutable": "launcher", "CFBundlePackageType": "APPL",
            "CFBundleIdentifier": identifier(bottleID, appID), "CFBundleName": name,
            "CFBundleDisplayName": name, "CFBundleVersion": "1", "CFBundleShortVersionString": "1.0",
            "CFBundleIconFile": "AppIcon.icns",
            "LSUIElement": true, "LSApplicationCategoryType": "public.app-category.games"
        ]
        let resources = contents.appendingPathComponent("Resources", isDirectory: true)
        try fm.createDirectory(at: resources, withIntermediateDirectories: false)
        let icon = resources.appendingPathComponent("AppIcon.icns")
        if !makeIcon(from: artwork, staging: staging, output: icon) {
            let generic = URL(fileURLWithPath: "/System/Library/CoreServices/CoreTypes.bundle/Contents/Resources/GenericApplicationIcon.icns")
            if let fallbackIcon, (try? fm.copyItem(at: fallbackIcon, to: icon)) != nil {
                // Use the enclosing Licour app's icon when available.
            } else {
                try fm.copyItem(at: generic, to: icon)
            }
        }
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            .write(to: contents.appendingPathComponent("Info.plist"))
        let signing = Process()
        signing.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        signing.arguments = ["--sign", "-", bundle.path]
        try signing.run()
        signing.waitUntilExit()
        guard signing.terminationStatus == 0 else { throw Failure.signingFailed }

        let allowed = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "/:"))
        let clean = name.components(separatedBy: allowed).joined(separator: "-")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        let stem = clean.isEmpty ? "Game" : String(clean.unicodeScalars.prefix(40))
        for candidate in [stem, "\(stem) - \(appID) - \(bottleID.uuidString.lowercased())"] {
            let target = destination.appendingPathComponent(candidate + ".app", isDirectory: true)
            // Exclusive rename is atomic and cannot replace even an empty directory or dangling symlink.
            do { try moveExclusively(bundle, to: target); return target }
            catch let error as POSIXError where error.code == .EEXIST { /* Try the identity suffix. */ }
            if owns(target, bottleID: bottleID, appID: appID, playURL: playURL) { return target }
        }
        throw POSIXError(.EEXIST)
    }

    private func makeIcon(from artwork: [URL], staging: URL, output: URL) -> Bool {
        for url in artwork where url.isFileURL && fm.fileExists(atPath: url.path) {
            guard let image = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(image, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1024
                  ] as CFDictionary) else { continue }
            let side = min(thumbnail.width, thumbnail.height)
            guard let square = thumbnail.cropping(to: CGRect(x: (thumbnail.width - side) / 2,
                y: (thumbnail.height - side) / 2, width: side, height: side)),
                  let context = CGContext(data: nil, width: 512, height: 512, bitsPerComponent: 8,
                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            context.interpolationQuality = .high
            context.draw(square, in: CGRect(x: 0, y: 0, width: 512, height: 512))
            let set = staging.appendingPathComponent("\(UUID()).iconset", isDirectory: true)
            guard (try? fm.createDirectory(at: set, withIntermediateDirectories: false)) != nil,
                  let rendered = context.makeImage(),
                  let png = CGImageDestinationCreateWithURL(set.appendingPathComponent("icon_512x512.png") as CFURL,
                    "public.png" as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(png, rendered, nil)
            guard CGImageDestinationFinalize(png) else { continue }
            let tempIcon = set.appendingPathExtension("icns")
            let converter = Process()
            converter.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
            converter.arguments = ["-c", "icns", set.path, "-o", tempIcon.path]
            converter.standardError = FileHandle.nullDevice
            guard (try? converter.run()) != nil else { continue }
            converter.waitUntilExit()
            if converter.terminationStatus == 0, (try? fm.moveItem(at: tempIcon, to: output)) != nil { return true }
        }
        return false
    }

    private func isDirectory(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink == false
    }

    private func owns(_ url: URL, bottleID: UUID, appID: Int, playURL: URL) -> Bool {
        let contents = url.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        guard url.pathExtension == "app", isDirectory(url), isDirectory(contents), isDirectory(macOS) else { return false }
        let plist = contents.appendingPathComponent("Info.plist")
        let executable = macOS.appendingPathComponent("launcher")
        for file in [plist, executable] {
            guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  values.isRegularFile == true, values.isSymbolicLink == false, (values.fileSize ?? .max) < 16384 else { return false }
        }
        guard let data = try? Data(contentsOf: plist),
              let info = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
              info["CFBundleIdentifier"] as? String == identifier(bottleID, appID),
              info["CFBundleExecutable"] as? String == "launcher" else { return false }
        return (try? String(contentsOf: executable, encoding: .utf8)) == script(playURL)
    }

    private func identifier(_ bottleID: UUID, _ appID: Int) -> String {
        "dev.licour.game.\(bottleID.uuidString.lowercased()).\(appID)"
    }

    private func script(_ playURL: URL) -> String {
        "#!/bin/sh\nexec /usr/bin/open '\(playURL.absoluteString)'\n"
    }
}
