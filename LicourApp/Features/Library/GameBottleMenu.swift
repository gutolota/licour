import SwiftUI
import LicourCore

struct GameBottleMenu: View {
    @Bindable var appState: LicourAppState
    let game: InstalledGame

    var body: some View {
        Menu("Play Engine") {
            let preferred = appState.preferredBottle(for: game)
            Button {
                appState.setPreferredBottle(nil, for: game)
            } label: {
                Label("Use the selected installation", systemImage: preferred == nil ? "checkmark" : "circle")
            }
            Divider()
            ForEach(GameBottleChoice.candidates(for: game, in: appState.installedGames)) { copy in
                if let bottle = appState.bottleStatuses.first(where: { $0.bottle.id == copy.bottleID })?.bottle,
                   let engine = appState.installedEngines.first(where: { $0.id == bottle.configuration.engineID }) {
                    Button {
                        appState.setPreferredBottle(copy.bottleID, for: game)
                    } label: {
                        Label("\(engine.name) \(engine.version) · \(engine.effectiveArchitecture.displayName) — \(copy.bottleName)",
                              systemImage: preferred == copy.bottleID ? "checkmark" : "circle")
                    }
                }
            }
            Divider()
            Text("Only bottles with this game installed. Applies to Play, not shortcuts.")
        }
    }
}
