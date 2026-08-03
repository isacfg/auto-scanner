import SwiftUI

@main
struct AutoScannerApp: App {
    @State private var setup: (LocalLibraryStore, AssetFileStore)?

    init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("AutoScanner")
        _setup = State(initialValue: try? (LocalLibraryStore(fileURL: support.appendingPathComponent("library.json")), AssetFileStore(rootURL: support.appendingPathComponent("assets"))))
    }

    var body: some Scene {
        WindowGroup {
            if let setup { ScannerView(controller: CameraCaptureController(store: setup.0, files: setup.1)) }
            else { ContentUnavailableView("Armazenamento indisponível", systemImage: "externaldrive.badge.xmark") }
        }
    }
}
