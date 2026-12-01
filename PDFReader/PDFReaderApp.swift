import SwiftUI

@main
struct PDFReaderApp: App {
    @State private var library = LibraryStore()

    var body: some Scene {
        WindowGroup {
            ContentView(library: library)
        }
        .defaultSize(width: 1000, height: 700)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Open PDF…") {
                    library.openPDFsFromPanel()
                }
                .keyboardShortcut("o", modifiers: .command)
            }
        }
    }
}
