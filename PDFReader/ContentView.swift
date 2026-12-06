import PDFKit
import SwiftUI

struct ContentView: View {
    @Bindable var library: LibraryStore
    var readAloud: ReadAloudController
    @State private var pendingRemoval: LibraryEntry.ID?
    @State private var outlineMemory = OutlineMemory()
    @State private var isAddingBookmark = false
    @State private var bookmarkTitleDraft = ""
    @State private var bookmarkDraftPageIndex = 0
    @State private var bookmarkDraftDocumentID: LibraryEntry.ID?
    @FocusState private var bookmarkTitleFieldFocused: Bool
    @State private var isGoingToPage = false
    @State private var goToPageDraft = ""
    @State private var goToPageMessage: String?
    /// Draft that produced `goToPageMessage`. Editing away from it hides the message.
    @State private var goToPageRejectedDraft: String?
    @FocusState private var goToPageFieldFocused: Bool
    @State private var findModel = PDFTextFindModel()
    @State private var findFocusToken = 0

    var body: some View {
        readerShell
            .onChange(of: activeDocumentIdentity, initial: true) { _, identity in
                readAloud.use(
                    document: library.activePDF,
                    title: library.activeTitle,
                    pageIndex: library.pageIndex
                )
                findModel.resetForDocumentChange()
                if identity == nil {
                    outlineMemory.clear()
                    isGoingToPage = false
                }
            }
            .onChange(of: library.pageIndex) { _, index in
                readAloud.noteVisiblePage(index)
            }
            .onChange(of: readAloud.spokenPage) { _, spoken in
                // Same page change as Previous/Next, bookmarks, and the outline.
                // Nil means follow has stopped, so the visible page stays put.
                // A request for a document that is no longer open is ignored.
                guard let spoken,
                      let pdf = library.activePDF,
                      ObjectIdentifier(pdf) == spoken.documentID else { return }
                library.showReadAloudPage(spoken.pageIndex, in: pdf)
            }
            .onChange(of: library.selectedID) { _, _ in
                isAddingBookmark = false
                isGoingToPage = false
            }
            .onChange(of: library.goToPagePrompt) { _, _ in
                beginGoToPage()
            }
            .onChange(of: library.findPrompt) { _, _ in
                beginFind()
            }
            .onChange(of: library.findNextPrompt) { _, _ in
                beginFindNext()
            }
            .onChange(of: library.findPreviousPrompt) { _, _ in
                beginFindPrevious()
            }
    }

    private var readerShell: some View {
        NavigationSplitView {
            libraryList
        } detail: {
            reader
        }
        .frame(minWidth: 1200, minHeight: 520)
        .toolbar {
            readerToolbar
        }
        .alert("PDF Reader", isPresented: errorAlertPresented) {
            Button("OK", role: .cancel) {
                library.clearError()
            }
        } message: {
            Text(library.errorMessage ?? "")
        }
        .confirmationDialog(
            "Remove from Library?",
            isPresented: removalDialogPresented,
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

    @ToolbarContentBuilder
    private var readerToolbar: some ToolbarContent {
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
                library.requestFind()
            } label: {
                Label("Find…", systemImage: "magnifyingglass")
            }
            .disabled(library.pageCount < 1)
            .help("Find text in this PDF")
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

    private var errorAlertPresented: Binding<Bool> {
        Binding(
            get: { library.errorMessage != nil },
            set: { isPresented in
                if !isPresented {
                    library.clearError()
                }
            }
        )
    }

    private var removalDialogPresented: Binding<Bool> {
        Binding(
            get: { pendingRemoval != nil },
            set: { isPresented in
                if !isPresented {
                    pendingRemoval = nil
                }
            }
        )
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
                        HStack(spacing: 0) {
                            // The PDF's own outline. Not the library page-bookmark list.
                            OutlinePanel(
                                document: pdf,
                                nodes: outlineMemory.nodes(in: pdf),
                                currentPageIndex: library.pageIndex,
                                onJump: { library.showOutlinePage($0, in: pdf) }
                            )
                            .id(ObjectIdentifier(pdf))
                            Divider()
                            VStack(spacing: 0) {
                                pageBar(pageCount: pdf.pageCount)
                                if findModel.isPresented {
                                    findBar
                                }
                                PDFKitView(
                                    document: pdf,
                                    pageIndex: library.pageIndex,
                                    highlightedSelection: findHighlight(for: pdf),
                                    highlightToken: findModel.highlightToken,
                                    onPageChange: { document, index in
                                        library.noteVisiblePage(index, in: document)
                                    }
                                )
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            Divider()
                            bookmarkPanel
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    Text(readAloud.noTextBannerMessage)
                        .font(.callout.weight(.semibold))
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                .labelStyle(.titleAndIcon)
                Text(readAloud.noTextBannerDetail)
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
            return readAloud.noTextBannerMessage
        default:
            return "Start read-aloud from the current page with the Mac system voice"
        }
    }

    private var activeDocumentIdentity: ObjectIdentifier? {
        library.activePDF.map { ObjectIdentifier($0) }
    }

    private var bookmarkPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            bookmarkPanelHeader
            Divider()
            if library.activePageBookmarks.isEmpty {
                bookmarkEmptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(library.activePageBookmarks) { bookmark in
                            bookmarkRow(bookmark)
                            Divider()
                        }
                    }
                }
            }
        }
        .frame(width: 240)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(.bar)
        .accessibilityElement(children: .contain)
    }

    private var bookmarkPanelHeader: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Bookmarks")
                .font(.headline)
            Text("On this Mac only. Not written into the PDF.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                beginAddBookmark()
            } label: {
                Label("Add Bookmark", systemImage: "bookmark")
            }
            .disabled(library.pageCount < 1 || library.selectedID == nil)
            .help("Save a named bookmark for this page in the library. The PDF file is not changed.")
            .popover(isPresented: $isAddingBookmark) {
                addBookmarkPopover
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var addBookmarkPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Bookmark page \(bookmarkDraftPageIndex + 1)")
                .font(.headline)
            TextField("Title", text: $bookmarkTitleDraft)
                .textFieldStyle(.roundedBorder)
                .focused($bookmarkTitleFieldFocused)
                .onSubmit { commitBookmark() }
            Text("Saved in the library on this Mac. The PDF file is not changed.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    isAddingBookmark = false
                }
                Button("Add") {
                    commitBookmark()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .frame(width: 260)
        .onAppear {
            bookmarkTitleFieldFocused = true
        }
    }

    private var bookmarkEmptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "bookmark")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("No Bookmarks")
                .font(.callout.weight(.semibold))
            Text("Add a bookmark for the current page. It stays in the library on this Mac and is not written into the PDF.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func bookmarkRow(_ bookmark: PageBookmark) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                library.showPageBookmark(bookmark.id)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(bookmark.title)
                        .font(.callout)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    Text("Page \(bookmark.pageIndex + 1)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .frame(maxWidth: .infinity, alignment: .leading)
            .help("Jump to this page")
            .accessibilityLabel("\(bookmark.title), page \(bookmark.pageIndex + 1)")
            .accessibilityHint("Jump to this page")
            Button(role: .destructive) {
                library.deletePageBookmark(bookmark.id)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete this bookmark. The PDF file is not changed.")
            .accessibilityLabel("Delete \(bookmark.title)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(bookmark.pageIndex == library.pageIndex ? Color.accentColor.opacity(0.14) : Color.clear)
        .contextMenu {
            Button("Go to Page") {
                library.showPageBookmark(bookmark.id)
            }
            Button("Delete Bookmark", role: .destructive) {
                library.deletePageBookmark(bookmark.id)
            }
        }
    }

    private func beginAddBookmark() {
        guard let id = library.selectedID, library.pageCount > 0 else { return }
        isGoingToPage = false
        bookmarkDraftDocumentID = id
        bookmarkDraftPageIndex = library.pageIndex
        bookmarkTitleDraft = "\(library.pageIndex + 1)"
        isAddingBookmark = true
    }

    private func commitBookmark() {
        guard isAddingBookmark, let id = bookmarkDraftDocumentID else { return }
        isAddingBookmark = false
        library.addPageBookmark(title: bookmarkTitleDraft, onPage: bookmarkDraftPageIndex, in: id)
    }

    private var findBar: some View {
        FindBar(
            model: findModel,
            focusToken: findFocusToken,
            onSubmit: submitFind,
            onNext: beginFindNext,
            onPrevious: beginFindPrevious,
            onClose: closeFind
        )
    }

    private func findHighlight(for pdf: PDFDocument) -> PDFSelection? {
        guard let selection = findModel.highlight,
              selection.pages.first?.document === pdf else { return nil }
        return selection
    }

    private func beginFind() {
        guard library.pageCount > 0 else { return }
        isAddingBookmark = false
        isGoingToPage = false
        let alreadyVisible = findModel.isPresented
        findModel.present()
        if alreadyVisible {
            findFocusToken += 1
        }
    }

    private func beginFindNext() {
        guard library.pageCount > 0 else { return }
        isAddingBookmark = false
        isGoingToPage = false
        findModel.next(in: library.activePDF, jump: showFoundPage)
    }

    private func beginFindPrevious() {
        guard library.pageCount > 0 else { return }
        isAddingBookmark = false
        isGoingToPage = false
        findModel.previous(in: library.activePDF, jump: showFoundPage)
    }

    private func submitFind() {
        findModel.submit(in: library.activePDF, jump: showFoundPage)
    }

    private func closeFind() {
        findModel.close()
    }

    private func showFoundPage(_ index: Int, in document: PDFDocument) {
        library.showFoundTextPage(index, in: document)
    }

    private func pageBar(pageCount: Int) -> some View {
        HStack(spacing: 8) {
            Spacer(minLength: 8)
            Button {
                beginGoToPage()
            } label: {
                Text("Page \(library.pageIndex + 1) of \(pageCount)")
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Go to Page…")
            .accessibilityLabel("Page \(library.pageIndex + 1) of \(pageCount)")
            .accessibilityHint("Go to a page by number")
            Spacer(minLength: 8)
            Button("Go to Page…") {
                beginGoToPage()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Enter a page number from 1 to \(pageCount)")
            .popover(isPresented: $isGoingToPage, arrowEdge: .top) {
                goToPagePopover(pageCount: pageCount)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private func goToPagePopover(pageCount: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Go to Page")
                .font(.headline)
            TextField("Page number", text: $goToPageDraft)
                .textFieldStyle(.roundedBorder)
                .focused($goToPageFieldFocused)
                .onSubmit { commitGoToPage() }
            Text("Enter a page from 1 to \(pageCount). Page 1 is the first page.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let goToPageMessage, goToPageDraft == goToPageRejectedDraft {
                Text(goToPageMessage)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(goToPageMessage)
            }
            Text("The PDF file is not changed.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    isGoingToPage = false
                }
                Button("Go") {
                    commitGoToPage()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
        .frame(width: 300)
        .onAppear {
            goToPageFieldFocused = true
        }
    }

    private func beginGoToPage() {
        guard library.pageCount > 0 else { return }
        isAddingBookmark = false
        if isGoingToPage {
            goToPageFieldFocused = true
            return
        }
        goToPageDraft = ""
        goToPageMessage = nil
        goToPageRejectedDraft = nil
        isGoingToPage = true
    }

    private func commitGoToPage() {
        guard isGoingToPage else { return }
        if let message = library.goToDisplayedPage(goToPageDraft) {
            goToPageRejectedDraft = goToPageDraft
            goToPageMessage = message
            goToPageFieldFocused = true
            return
        }
        isGoingToPage = false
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
