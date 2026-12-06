import SwiftUI

@main
struct PDFReaderApp: App {
    @State private var library = LibraryStore()
    @State private var readAloud = ReadAloudController()

    var body: some Scene {
        WindowGroup {
            ContentView(library: library, readAloud: readAloud)
        }
        .defaultSize(width: 1240, height: 700)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Open PDF…") {
                    library.openPDFsFromPanel()
                }
                .keyboardShortcut("o", modifiers: .command)
            }
            CommandMenu("Go") {
                Button("Go to Page…") {
                    library.requestGoToPage()
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])
                .disabled(library.pageCount < 1)
            }
            CommandMenu("Find") {
                Button("Find…") {
                    library.requestFind()
                }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(library.pageCount < 1)
                Button("Find Next") {
                    library.requestFindNext()
                }
                .keyboardShortcut("g", modifiers: .command)
                .disabled(library.pageCount < 1)
                Button("Find Previous") {
                    library.requestFindPrevious()
                }
                .keyboardShortcut("g", modifiers: [.command, .option])
                .disabled(library.pageCount < 1)
            }
            CommandMenu("Read Aloud") {
                Button("Start") {
                    readAloud.start()
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!readAloud.canStart)
                Button("Pause") {
                    readAloud.pause()
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(!readAloud.canPause)
                Button("Stop") {
                    readAloud.stop()
                }
                .keyboardShortcut(".", modifiers: [.command, .shift])
                .disabled(!readAloud.canStop)
            }
        }
    }
}
