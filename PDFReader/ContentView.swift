import SwiftUI

struct ContentView: View {
    @Bindable var library: LibraryStore
    var readAloud: ReadAloudController
    @State private var pendingRemoval: LibraryEntry.ID?

    var body: some View {
        NavigationSplitView {
            libraryList
        } detail: {
            reader
        }
        .frame(minWidth: 760, minHeight: 480)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    library.openPDFsFromPanel()
                } label: {
                    Label("Open PDF…", systemImage: "folder")
                }
                .help("Open a PDF and add it to the library")
            }
            ToolbarItemGroup(placement: .automatic) {
                Button {
                    library.goToPreviousPage()
                } label: {
                    Label("Previous Page", systemImage: "chevron.up")
                }
                .disabled(!library.canGoPrevious)
                .keyboardShortcut(.upArrow, modifiers: .command)
                .help("Previous page")

                Button {
                    library.goToNextPage()
                } label: {
                    Label("Next Page", systemImage: "chevron.down")
                }
                .disabled(!library.canGoNext)
                .keyboardShortcut(.downArrow, modifiers: .command)
                .help("Next page")

                Button(role: .destructive) {
                    pendingRemoval = library.selectedID
                } label: {
                    Label("Remove from Library", systemImage: "trash")
                }
                .disabled(library.selectedID == nil)
                .help("Remove the selected document from the library. The file on disk is not deleted.")
            }
        }
        .alert(
            "PDF Reader",
            isPresented: Binding(
                get: { library.errorMessage != nil },
                set: { isPresented in
                    if !isPresented {
                        library.clearError()
                    }
                }
            )
        ) {
            Button("OK", role: .cancel) {
                library.clearError()
            }
        } message: {
            Text(library.errorMessage ?? "")
        }
        .confirmationDialog(
            "Remove from Library?",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { isPresented in
                    if !isPresented {
                        pendingRemoval = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                if let id = pendingRemoval {
                    library.remove(id: id)
                }
                pendingRemoval = nil
            }
            Button("Cancel", role: .cancel) {
                pendingRemoval = nil
            }
        } message: {
            Text("This removes the document from the library on this Mac. The PDF file is not deleted.")
        }
        .onDeleteCommand {
            if let id = library.selectedID {
                pendingRemoval = id
            }
        }
        .onChange(of: activeDocumentIdentity, initial: true) { _, _ in
            readAloud.use(document: library.activePDF, title: library.activeTitle)
        }
    }

    private var libraryList: some View {
        Group {
            if library.documents.isEmpty {
                ContentUnavailableView {
                    Label("No Documents", systemImage: "books.vertical")
                } description: {
                    Text("Open a PDF to add it to the library on this Mac.")
                } actions: {
                    Button("Open PDF…") {
                        library.openPDFsFromPanel()
                    }
                }
            } else {
                List(selection: selection) {
                    ForEach(library.documents) { entry in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "doc.richtext")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.displayName)
                                    .lineLimit(2)
                                Text(entry.addedAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .tag(Optional(entry.id))
                        .contextMenu {
                            Button("Remove from Library", role: .destructive) {
                                pendingRemoval = entry.id
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Library")
        .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 360)
    }

    private var reader: some View {
        Group {
            if let pdf = library.activePDF {
                VStack(spacing: 0) {
                    readAloudBar
                    if pdf.pageCount > 0 {
                        pageBar(pageCount: pdf.pageCount)
                        PDFKitView(
                            document: pdf,
                            pageIndex: library.pageIndex,
                            onPageChange: { document, index in
                                library.noteVisiblePage(index, in: document)
                            }
                        )
                    } else {
                        ContentUnavailableView(
                            "No Pages",
                            systemImage: "doc",
                            description: Text("This PDF has no pages to display.")
                        )
                    }
                }
                .navigationTitle(library.activeTitle ?? "PDF Reader")
            } else {
                ContentUnavailableView {
                    Label("No PDF Open", systemImage: "doc.richtext")
                } description: {
                    Text("Open a local PDF to see its pages. Opened files are added to the library and stay there after you quit.")
                } actions: {
                    Button("Open PDF…") {
                        library.openPDFsFromPanel()
                    }
                }
                .navigationTitle("PDF Reader")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var readAloudBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label("Read Aloud", systemImage: "speaker.wave.2")
                    .font(.callout.weight(.semibold))
                    .labelStyle(.titleAndIcon)
                Button {
                    readAloud.start()
                } label: {
                    Label("Start", systemImage: "play.fill")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!readAloud.canStart)
                .help(startHelp)
                Button {
                    readAloud.pause()
                } label: {
                    Label("Pause", systemImage: "pause.fill")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.bordered)
                .disabled(!readAloud.canPause)
                .help("Pause read-aloud")
                Button {
                    readAloud.stop()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.bordered)
                .disabled(!readAloud.canStop)
                .help("Stop read-aloud. Speech does not continue.")
                Spacer(minLength: 8)
                if let statusText = readAloud.statusText {
                    Text(statusText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            if readAloud.state == .noExtractableText {
                Label {
                    Text(ReadAloudController.noTextMessage)
                        .font(.callout.weight(.semibold))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .labelStyle(.titleAndIcon)
                Text(ReadAloudController.noTextDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            if readAloud.state == .noExtractableText {
                Color.orange.opacity(0.16)
            } else {
                Rectangle().fill(.bar)
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var startHelp: String {
        switch readAloud.state {
        case .paused:
            return "Resume read-aloud from where it paused"
        case .noExtractableText:
            return ReadAloudController.noTextMessage
        default:
            return "Start read-aloud with the Mac system voice"
        }
    }

    private var activeDocumentIdentity: ObjectIdentifier? {
        library.activePDF.map { ObjectIdentifier($0) }
    }

    private func pageBar(pageCount: Int) -> some View {
        Text("Page \(library.pageIndex + 1) of \(pageCount)")
            .font(.callout)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(.bar)
    }

    private var selection: Binding<LibraryEntry.ID?> {
        Binding(
            get: { library.selectedID },
            set: { library.select($0) }
        )
    }
}

#Preview {
    ContentView(library: LibraryStore(), readAloud: ReadAloudController())
}
