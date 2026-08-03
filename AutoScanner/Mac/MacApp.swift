import SwiftUI

@main
struct AutoScannerMacApp: App {
    @StateObject private var model = MacLibraryModel()

    var body: some Scene {
        WindowGroup("Auto Scanner") { MacLibraryView(model: model) }
            .commands {
                CommandGroup(after: .newItem) {
                    Button("Atualizar biblioteca") { model.reload() }.keyboardShortcut("r")
                }
            }
    }
}
