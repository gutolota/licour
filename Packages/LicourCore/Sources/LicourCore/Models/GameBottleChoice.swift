import Foundation

/// Route Play to an existing Steam installation, never change a prefix's Wine engine.
public enum GameBottleChoice {
    public static func candidates(for game: InstalledGame, in games: [InstalledGame]) -> [InstalledGame] {
        let library = GameLibraryService()
        return games.filter { copy in
            guard copy.manifest.appID == game.manifest.appID,
                  copy.manifest.stateFlags == 4,
                  let exe = library.resolvePrimaryExecutable(for: copy),
                  (try? exe.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  FileManager.default.isReadableFile(atPath: exe.path) else { return false }
            return exe.resolvingSymlinksInPath().path.hasPrefix(copy.manifest.installDirectoryURL.resolvingSymlinksInPath().path + "/")
        }
    }

    public static func resolve(_ game: InstalledGame, preferred: UUID?, in games: [InstalledGame]) -> InstalledGame? {
        let selected = preferred ?? game.bottleID
        return candidates(for: game, in: games.filter { $0.bottleID == selected }).first
    }
}
