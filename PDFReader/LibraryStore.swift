import AppKit
import Foundation
import Observation
import PDFKit
import UniformTypeIdentifiers

/// A named page in one library document. Stored only in `library.json`.
/// This is not an app-scoped security-scoped file bookmark, and it is not a PDF outline item.
struct PageBookmark: Identifiable, Codable, Equatable {
    var id: UUID
    var title: String
    /// Zero-based page. Page 1 is 0. Never written into the PDF.
    var pageIndex: Int
    var createdAt: Date
}

private enum PageBookmarkTitle {
    static let maxLength = 80

    /// Empty text becomes the 1-based page number. Extra whitespace is collapsed.
    static func normalized(_ raw: String, pageIndex: Int) -> String {
        let collapsed = raw
            .split { $0.isWhitespace }
            .joined(separator: " ")
        let resolved = collapsed.isEmpty ? "\(pageIndex + 1)" : collapsed
        return String(resolved.prefix(maxLength))
    }
}

/// One page bookmark, decoded so a bad element does not fail the rest of `library.json`.
private struct LossyPageBookmark: Decodable {
    var bookmark: PageBookmark?

    init(from decoder: Decoder) throws {
        bookmark = Self.make(from: decoder)
    }

    private static func make(from decoder: Decoder) -> PageBookmark? {
        guard let container = try? decoder.container(keyedBy: CodingKeys.self) else { return nil }
        guard let id = try? container.decode(UUID.self, forKey: .id) else { return nil }
        guard let pageIndex = try? container.decode(Int.self, forKey: .pageIndex), pageIndex >= 0 else { return nil }
        let rawTitle = (try? container.decode(String.self, forKey: .title)) ?? ""
        let createdAt = (try? container.decode(Date.self, forKey: .createdAt)) ?? .distantPast
        return PageBookmark(
            id: id,
            title: PageBookmarkTitle.normalized(rawTitle, pageIndex: pageIndex),
            pageIndex: pageIndex,
            createdAt: createdAt
        )
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case pageIndex
        case createdAt
    }
}

/// One library row. `bookmarkData` is an app-scoped security-scoped bookmark, not a path.
/// `lastPageIndex` is the zero-based page last shown in the reader. It is stored only in
/// `library.json` and is never written into the PDF. Nil means this document still opens on page 1.
/// `pageBookmarks` are named pages for this document only. They are not written into the PDF.
struct LibraryEntry: Identifiable, Codable, Equatable {
    var id: UUID
    var displayName: String
    var bookmarkData: Data
    var addedAt: Date
    var lastPageIndex: Int?
    var pageBookmarks: [PageBookmark]

    init(
        id: UUID,
        displayName: String,
        bookmarkData: Data,
        addedAt: Date,
        lastPageIndex: Int? = nil,
        pageBookmarks: [PageBookmark] = []
    ) {
        self.id = id
        self.displayName = displayName
        self.bookmarkData = bookmarkData
        self.addedAt = addedAt
        self.lastPageIndex = lastPageIndex
        self.pageBookmarks = pageBookmarks
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case displayName
        case bookmarkData
        case addedAt
        case lastPageIndex
        case pageBookmarks
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        displayName = try container.decode(String.self, forKey: .displayName)
        bookmarkData = try container.decode(Data.self, forKey: .bookmarkData)
        addedAt = try container.decode(Date.self, forKey: .addedAt)
        // Older library.json files have no page field. A bad value must not fail the whole file.
        if container.contains(.lastPageIndex) {
            lastPageIndex = try? container.decode(Int.self, forKey: .lastPageIndex)
        } else {
            lastPageIndex = nil
        }
        pageBookmarks = Self.decodePageBookmarks(from: container)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(displayName, forKey: .displayName)
        try container.encode(bookmarkData, forKey: .bookmarkData)
        try container.encode(addedAt, forKey: .addedAt)
        try container.encodeIfPresent(lastPageIndex, forKey: .lastPageIndex)
        try container.encode(pageBookmarks, forKey: .pageBookmarks)
    }

    /// Missing or unreadable bookmark data becomes an empty list. Other library rows still load.
    private static func decodePageBookmarks(from container: KeyedDecodingContainer<CodingKeys>) -> [PageBookmark] {
        guard container.contains(.pageBookmarks) else { return [] }
        guard let decoded = try? container.decode([LossyPageBookmark].self, forKey: .pageBookmarks) else {
            return []
        }
        return decoded.compactMap(\.bookmark)
    }
}

private struct LibraryFile: Codable {
    var documents: [LibraryEntry]
}

private enum Bookmarking {
    static let creation: URL.BookmarkCreationOptions = [.withSecurityScope, .securityScopeAllowOnlyReadAccess]
    static let resolution: URL.BookmarkResolutionOptions = [.withSecurityScope]
}

private struct ResolvedBookmark {
    var url: URL
    var isStale: Bool
}

/// A 1-based page the user typed. Invalid text is rejected and is never clamped
/// onto the first or last page. Only `.jump` may be passed to `setVisiblePage`.
private enum GoToPageDecision: Equatable {
    case jump(zeroBasedIndex: Int)
    case reject(message: String, reason: RejectionReason)

    enum RejectionReason: String {
        case noDocument = "no-document"
        case empty = "empty"
        case notAWholeNumber = "not-a-whole-number"
        case outOfRange = "out-of-range"
    }

    static func decide(raw: String, pageCount: Int) -> GoToPageDecision {
        guard pageCount > 0 else {
            return .reject(
                message: "Open a PDF before going to a page.",
                reason: .noDocument
            )
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return .reject(
                message: "Enter a page number from 1 to \(pageCount).",
                reason: .empty
            )
        }
        switch parseDigits(trimmed) {
        case .notWholeNumber:
            return .reject(
                message: "Enter a whole page number from 1 to \(pageCount). Use digits only.",
                reason: .notAWholeNumber
            )
        case .doesNotFit:
            return outOfRange(pageCount: pageCount)
        case .value(let number):
            guard number >= 1, number <= pageCount else {
                return outOfRange(pageCount: pageCount)
            }
            // Page 1 in the `Page N of M` label is PDFKit index 0.
            return .jump(zeroBasedIndex: number - 1)
        }
    }

    private static func outOfRange(pageCount: Int) -> GoToPageDecision {
        .reject(
            message: "That page is outside this PDF. Enter a page from 1 to \(pageCount).",
            reason: .outOfRange
        )
    }

    /// ASCII digits only. Leading zeros are the same integer (`04` is page 4).
    /// A digit string that does not fit in `Int` is out of range, not a crash.
    private static func parseDigits(_ text: String) -> ParsedDigits {
        guard !text.isEmpty else { return .notWholeNumber }
        for scalar in text.unicodeScalars {
            if scalar.value < 48 || scalar.value > 57 {
                return .notWholeNumber
            }
        }
        guard let value = Int(text) else { return .doesNotFit }
        return .value(value)
    }

    private enum ParsedDigits {
        case value(Int)
        case notWholeNumber
        case doesNotFit
    }
}

/// Keeps a resolved bookmark's security scope alive while a PDF is on screen.
private final class SecurityScopedAccess {
    let url: URL
    let started: Bool
    private var stopped = false

    init(url: URL) {
        self.url = url
        started = url.startAccessingSecurityScopedResource()
        print("PDF Reader: startAccessing \(url.path) granted=\(started)")
    }

    func stop() {
        guard started, !stopped else { return }
        stopped = true
        url.stopAccessingSecurityScopedResource()
        print("PDF Reader: stopAccessing \(url.path)")
    }

    deinit {
        stop()
    }
}

@MainActor
@Observable
final class LibraryStore {
    private(set) var documents: [LibraryEntry] = []
    private(set) var selectedID: UUID?
    private(set) var activePDF: PDFDocument?
    private(set) var activeTitle: String?
    private(set) var errorMessage: String?
    /// Zero-based page shown for `activePDF`. Page 1 is 0.
    private(set) var pageIndex: Int = 0
    /// Bumped when the Go menu asks the reader to show Go to Page.
    /// Not written to library.json.
    private(set) var goToPagePrompt = 0
    /// Bumped when Find asks the reader to show the find bar, or to move among matches.
    /// Not written to library.json. The query is not stored.
    private(set) var findPrompt = 0
    private(set) var findNextPrompt = 0
    private(set) var findPreviousPrompt = 0

    /// When false, page changes are not written to library.json.
    /// Opening, closing, and a failed bookmark resolve leave saved pages untouched.
    private var acceptsPagePersistence = false
    /// True after the reader moves off the page this document opened on.
    /// Closing without that move does not rewrite the stored page.
    private var visiblePageDirty = false

    private let fileManager = FileManager.default
    private var activeAccess: SecurityScopedAccess?
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    init() {
        load()
    }

    var pageCount: Int {
        activePDF?.pageCount ?? 0
    }

    /// Page to show for a stored index. Missing history opens on page 1.
    /// An index past the end opens on the last page. An empty PDF stays at 0.
    private static func restoredPageIndex(stored: Int?, pageCount: Int) -> Int {
        guard pageCount > 0 else { return 0 }
        return min(max(stored ?? 0, 0), pageCount - 1)
    }

    var canGoPrevious: Bool {
        activePDF != nil && pageIndex > 0
    }

    var canGoNext: Bool {
        guard let count = activePDF?.pageCount else { return false }
        return pageIndex + 1 < count
    }

    func clearError() {
        errorMessage = nil
    }

    func openPDFsFromPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.pdf]
        panel.prompt = "Open"
        panel.message = "Choose PDF files to read. They are added to the library on this Mac."

        guard panel.runModal() == .OK else {
            print("PDF Reader: open panel cancelled")
            return
        }

        errorMessage = nil
        var failures: [String] = []
        var idsInOrder: [UUID] = []
        var newEntries: [LibraryEntry] = []
        for url in panel.urls {
            switch intake(url) {
            case .existing(let id):
                idsInOrder.append(id)
            case .created(let entry):
                newEntries.append(entry)
                idsInOrder.append(entry.id)
            case .failed(let message):
                failures.append(message)
            }
        }

        if !newEntries.isEmpty {
            documents.insert(contentsOf: newEntries, at: 0)
            save()
            print("PDF Reader: library now has \(documents.count) document(s)")
        }
        let saveError = takeError()

        if let id = idsInOrder.first {
            // Always reopen through the stored bookmark so the scope used for display
            // is the same one used after a restart.
            reopen(id, force: true)
        }
        let openError = takeError()

        let messages = [saveError, openError].compactMap { $0 } + failures
        if !messages.isEmpty {
            errorMessage = messages.joined(separator: "\n")
        }
    }

    func select(_ id: UUID?) {
        reopen(id, force: false)
    }

    private func reopen(_ id: UUID?, force: Bool) {
        if !force, id == selectedID, activePDF != nil {
            return
        }
        // Flush the outgoing document before `selectedID` changes, so its page
        // cannot be written onto the document we are about to open.
        persistVisiblePage()
        selectedID = id
        closeActive()
        guard let id else { return }
        guard let index = documents.firstIndex(where: { $0.id == id }) else {
            print("PDF Reader: selection \(id) is not in the library")
            return
        }
        openResolvedDocument(at: index)
    }

    func remove(id: UUID) {
        let name = documents.first(where: { $0.id == id })?.displayName ?? id.uuidString
        documents.removeAll { $0.id == id }
        print("PDF Reader: removed \(name) from the library")
        if selectedID == id {
            select(nil)
        }
        save()
    }

    func goToPreviousPage() {
        guard canGoPrevious else { return }
        setVisiblePage(pageIndex - 1)
    }

    func goToNextPage() {
        guard canGoNext else { return }
        setVisiblePage(pageIndex + 1)
    }

    /// Asks the open reader to show Go to Page. Ignored when no PDF is open.
    func requestGoToPage() {
        guard pageCount > 0 else { return }
        goToPagePrompt += 1
    }

    /// Jumps to a 1-based page number matching the `Page N of M` label.
    /// Whitespace around a whole number is ignored. An empty value, anything that
    /// is not digits, and a number outside 1...page count are rejected: the visible
    /// page stays unchanged, and nothing is clamped to the first or last page.
    /// A valid page calls `setVisiblePage`, the same path as Previous Page, Next Page,
    /// a page bookmark, an outline jump, and read-aloud page follow, so the last-read
    /// page is written to `library.json`. The PDF file is not modified.
    /// Returns nil when the jump is accepted, or a message to show when it is rejected.
    func goToDisplayedPage(_ raw: String) -> String? {
        switch GoToPageDecision.decide(raw: raw, pageCount: pageCount) {
        case .jump(let index):
            guard activePDF != nil else {
                print("PDF Reader: go-to-page rejected (no-document)")
                return "Open a PDF before going to a page."
            }
            setVisiblePage(index)
            print("PDF Reader: go-to-page \(index + 1) of \(pageCount)")
            return nil
        case .reject(let message, let reason):
            print("PDF Reader: go-to-page rejected (\(reason.rawValue))")
            return message
        }
    }

    /// Named page bookmarks for the open library document, ordered by page.
    var activePageBookmarks: [PageBookmark] {
        guard let id = selectedID,
              let entry = documents.first(where: { $0.id == id }) else { return [] }
        return entry.pageBookmarks.sorted { lhs, rhs in
            if lhs.pageIndex != rhs.pageIndex { return lhs.pageIndex < rhs.pageIndex }
            if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    /// Saves a page bookmark on `documentID` only. The PDF file is not modified.
    /// A blank title is stored as the 1-based page number.
    func addPageBookmark(title: String, onPage index: Int, in documentID: UUID) {
        guard documentID == selectedID, activePDF != nil, pageCount > 0 else { return }
        guard let entryIndex = documents.firstIndex(where: { $0.id == documentID }) else { return }
        let storedPage = Self.restoredPageIndex(stored: index, pageCount: pageCount)
        let bookmark = PageBookmark(
            id: UUID(),
            title: PageBookmarkTitle.normalized(title, pageIndex: storedPage),
            pageIndex: storedPage,
            createdAt: Date()
        )
        var updated = documents
        updated[entryIndex].pageBookmarks.append(bookmark)
        documents = updated
        print("PDF Reader: added page bookmark document=\(documentID) pageIndex=\(storedPage) count=\(updated[entryIndex].pageBookmarks.count)")
        save()
    }

    /// Removes one page bookmark from the open document only. The PDF file is not modified.
    func deletePageBookmark(_ bookmarkID: UUID) {
        guard let id = selectedID else { return }
        guard let entryIndex = documents.firstIndex(where: { $0.id == id }) else { return }
        guard documents[entryIndex].pageBookmarks.contains(where: { $0.id == bookmarkID }) else { return }
        var updated = documents
        updated[entryIndex].pageBookmarks.removeAll { $0.id == bookmarkID }
        documents = updated
        print("PDF Reader: deleted page bookmark document=\(id) count=\(updated[entryIndex].pageBookmarks.count)")
        save()
    }

    /// Jumps to a page bookmark that belongs to the open document.
    func showPageBookmark(_ bookmarkID: UUID) {
        guard let id = selectedID,
              let entry = documents.first(where: { $0.id == id }),
              let bookmark = entry.pageBookmarks.first(where: { $0.id == bookmarkID }) else { return }
        setVisiblePage(bookmark.pageIndex)
    }

    /// Jumps to a page from `document`'s outline.
    /// Ignored when `document` is no longer the open PDF, so one file's outline
    /// cannot change another file's last-read page. Does not read or write
    /// `pageBookmarks`, and does not modify the PDF. The page goes through
    /// `setVisiblePage`, the same path as Previous Page, Next Page, and a
    /// page-bookmark jump, so the last-read page updates.
    func showOutlinePage(_ index: Int, in document: PDFDocument) {
        guard document === activePDF else { return }
        setVisiblePage(index)
    }

    /// Turns to the page read-aloud is speaking.
    /// Ignored when `document` is no longer the open PDF, so one file's speech
    /// cannot change another file's last-read page. Does not read or write
    /// `pageBookmarks`, and does not modify the PDF. The page goes through
    /// `setVisiblePage`, the same path as Previous Page, Next Page, a page-bookmark
    /// jump, and an outline jump, so the last-read page updates.
    func showReadAloudPage(_ index: Int, in document: PDFDocument) {
        guard document === activePDF else { return }
        setVisiblePage(index)
    }

    /// Asks the open reader to show Find. Ignored when no PDF is open.
    /// Does not store a query and does not write `library.json`.
    func requestFind() {
        guard pageCount > 0 else { return }
        findPrompt += 1
    }

    /// Asks the open reader to move to the next text match, or to search if there is none yet.
    func requestFindNext() {
        guard pageCount > 0 else { return }
        findNextPrompt += 1
    }

    /// Asks the open reader to move to the previous text match, or to search if there is none yet.
    func requestFindPrevious() {
        guard pageCount > 0 else { return }
        findPreviousPrompt += 1
    }

    /// Jumps to the page of a text-layer match in the open PDF.
    /// Ignored when `document` is no longer the open PDF, or when `index` is outside
    /// this file, so a bad match cannot clamp onto another page or another file.
    /// Does not read or write `pageBookmarks`, does not store the query, and does not
    /// modify the PDF. The page goes through `setVisiblePage`, the same path as
    /// Previous Page, Next Page, a page bookmark, an outline jump, go-to-page, and
    /// read-aloud page follow. When `index` is already the visible page, `setVisiblePage`
    /// returns without rewriting `library.json`.
    func showFoundTextPage(_ index: Int, in document: PDFDocument) {
        guard document === activePDF else {
            print("PDF Reader: find page ignored (document is not the open PDF)")
            return
        }
        guard pageCount > 0, index >= 0, index < pageCount else {
            print("PDF Reader: find page ignored (page out of range)")
            return
        }
        let before = pageIndex
        setVisiblePage(index)
        print("PDF Reader: find page requested=\(index + 1) visible=\(pageIndex + 1) pageChanged=\(pageIndex != before)")
    }

    /// Records a page the reader is actually showing for `document`.
    /// A callback from a PDF that is no longer on screen is ignored, so one
    /// document cannot overwrite another document's saved page.
    func noteVisiblePage(_ index: Int, in document: PDFDocument) {
        guard acceptsPagePersistence, document === activePDF else { return }
        setVisiblePage(index)
    }

    private enum Intake {
        case existing(UUID)
        case created(LibraryEntry)
        case failed(String)
    }

    /// Reads a panel URL while the system-started security scope is still active, then ends that scope.
    private func intake(_ url: URL) -> Intake {
        // Drain PDFKit autoreleases before ending the open-panel scope.
        let result = autoreleasepool { readForLibrary(url) }
        // The open panel already started security-scoped access for this URL.
        url.stopAccessingSecurityScopedResource()
        print("PDF Reader: ended open-panel access for \(url.lastPathComponent)")
        return result
    }

    private func readForLibrary(_ url: URL) -> Intake {
        if let existing = existingEntry(for: url) {
            print("PDF Reader: \(url.lastPathComponent) is already in the library (\(existing.id))")
            return .existing(existing.id)
        }

        guard let pdf = PDFDocument(url: url) else {
            let message = "Could not read \(url.lastPathComponent) as a PDF."
            print("PDF Reader: \(message) path=\(url.path)")
            return .failed(message)
        }
        if pdf.isLocked {
            let message = "\(url.lastPathComponent) is password-protected and was not added."
            print("PDF Reader: \(message) path=\(url.path)")
            return .failed(message)
        }

        let pageCount = pdf.pageCount
        do {
            let bookmark = try url.bookmarkData(
                options: Bookmarking.creation,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            let entry = LibraryEntry(
                id: UUID(),
                displayName: url.lastPathComponent,
                bookmarkData: bookmark,
                addedAt: Date()
            )
            print("PDF Reader: created bookmark for \(entry.displayName) pages=\(pageCount) bytes=\(bookmark.count)")
            return .created(entry)
        } catch {
            let message = "Could not save access to \(url.lastPathComponent). \(error.localizedDescription)"
            print("PDF Reader: bookmark failed for \(url.path): \(error)")
            return .failed(message)
        }
    }

    private func openResolvedDocument(at index: Int) {
        let entry = documents[index]
        do {
            let resolved = try resolve(entry.bookmarkData)
            print("PDF Reader: resolved \(entry.displayName) stale=\(resolved.isStale) path=\(resolved.url.path)")
            let access = SecurityScopedAccess(url: resolved.url)
            guard access.started else {
                print("PDF Reader: security scope denied for \(entry.displayName)")
                errorMessage = "macOS did not allow access to \(entry.displayName). Choose the file again with Open PDF."
                return
            }
            guard let pdf = PDFDocument(url: resolved.url) else {
                print("PDF Reader: PDFDocument returned nil for \(resolved.url.path)")
                errorMessage = "Could not read \(entry.displayName) as a PDF."
                return
            }
            if pdf.isLocked {
                print("PDF Reader: \(entry.displayName) is locked")
                errorMessage = "\(entry.displayName) is password-protected and cannot be displayed."
                return
            }

            var didChange = false
            if resolved.isStale {
                do {
                    documents[index].bookmarkData = try resolved.url.bookmarkData(
                        options: Bookmarking.creation,
                        includingResourceValuesForKeys: nil,
                        relativeTo: nil
                    )
                    didChange = true
                    print("PDF Reader: renewed stale bookmark for \(entry.displayName)")
                } catch {
                    print("PDF Reader: could not renew stale bookmark for \(entry.displayName): \(error)")
                }
            }
            let currentName = resolved.url.lastPathComponent
            if documents[index].displayName != currentName {
                documents[index].displayName = currentName
                didChange = true
                print("PDF Reader: updated display name to \(currentName)")
            }
            errorMessage = nil
            if didChange {
                save()
            }

            // Restore from library metadata only. Nothing here writes the PDF.
            acceptsPagePersistence = false
            visiblePageDirty = false
            pageIndex = Self.restoredPageIndex(stored: documents[index].lastPageIndex, pageCount: pdf.pageCount)
            activeAccess = access
            activePDF = pdf
            activeTitle = documents[index].displayName
            acceptsPagePersistence = true
            print("PDF Reader: opened \(documents[index].displayName) pages=\(pdf.pageCount)")
        } catch {
            print("PDF Reader: failed to open \(entry.displayName): \(error)")
            errorMessage = "Could not open \(entry.displayName). It may have been moved or deleted. \(error.localizedDescription)"
        }
    }

    private func existingEntry(for url: URL) -> LibraryEntry? {
        let target = canonicalPath(url)
        for entry in documents {
            guard let resolved = try? resolve(entry.bookmarkData) else { continue }
            if canonicalPath(resolved.url) == target {
                return entry
            }
        }
        return nil
    }

    private func resolve(_ data: Data) throws -> ResolvedBookmark {
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: data,
            options: Bookmarking.resolution,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        return ResolvedBookmark(url: url, isStale: isStale)
    }

    private func canonicalPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private func takeError() -> String? {
        let message = errorMessage
        errorMessage = nil
        return message
    }

    private func setVisiblePage(_ index: Int) {
        guard activePDF != nil else { return }
        let next = Self.restoredPageIndex(stored: index, pageCount: pageCount)
        guard next != pageIndex else { return }
        pageIndex = next
        visiblePageDirty = true
        persistVisiblePage()
    }

    /// Writes `pageIndex` onto the selected library row only.
    /// The PDF file is not modified. Other rows are not modified.
    private func persistVisiblePage() {
        guard acceptsPagePersistence, visiblePageDirty, activePDF != nil, let id = selectedID else { return }
        guard pageCount > 0 else { return }
        guard let entryIndex = documents.firstIndex(where: { $0.id == id }) else { return }
        let index = Self.restoredPageIndex(stored: pageIndex, pageCount: pageCount)
        guard documents[entryIndex].lastPageIndex != index else { return }
        documents[entryIndex].lastPageIndex = index
        save()
    }

    private func closeActive() {
        acceptsPagePersistence = false
        visiblePageDirty = false
        activePDF = nil
        activeTitle = nil
        pageIndex = 0
        activeAccess?.stop()
        activeAccess = nil
    }

    private func libraryFileURL() throws -> URL {
        guard let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw CocoaError(.fileNoSuchFile)
        }
        return base
            .appendingPathComponent("app.beastry.pdfreader", isDirectory: true)
            .appendingPathComponent("library.json")
    }

    private func load() {
        do {
            let url = try libraryFileURL()
            guard fileManager.fileExists(atPath: url.path) else {
                print("PDF Reader: no library file yet at \(url.path)")
                return
            }
            let data = try Data(contentsOf: url)
            let decoded = try decoder.decode(LibraryFile.self, from: data)
            documents = decoded.documents
            print("PDF Reader: loaded \(documents.count) library document(s) from \(url.path)")
        } catch {
            print("PDF Reader: could not read the library: \(error)")
            errorMessage = "The saved library could not be read. \(error.localizedDescription)"
        }
    }

    private func save() {
        do {
            let url = try libraryFileURL()
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try encoder.encode(LibraryFile(documents: documents))
            try data.write(to: url, options: .atomic)
            print("PDF Reader: saved \(documents.count) document(s) to \(url.path)")
        } catch {
            print("PDF Reader: failed to save the library: \(error)")
            errorMessage = "Could not save the library. \(error.localizedDescription)"
        }
    }
}
