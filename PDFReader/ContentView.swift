import SwiftUI

struct ContentView: View {
    @Bindable var library: LibraryStore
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
                    if pdf.pageCount > 0 {
                        pageBar(pageCount: pdf.pageCount)
                        PDFKitView(document: pdf, pageIndex: $library.pageIndex)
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
    ContentView(library: LibraryStore())
}
