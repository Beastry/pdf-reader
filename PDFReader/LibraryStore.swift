import AppKit
import Foundation
import Observation
import PDFKit
import UniformTypeIdentifiers

/// One library row. `bookmarkData` is an app-scoped security-scoped bookmark, not a path.
struct LibraryEntry: Identifiable, Codable, Equatable {
    var id: UUID
    var displayName: String
    var bookmarkData: Data
    var addedAt: Date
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
    var pageIndex: Int = 0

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
        pageIndex -= 1
    }

    func goToNextPage() {
        guard canGoNext else { return }
        pageIndex += 1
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

            pageIndex = 0
            activeAccess = access
            activePDF = pdf
            activeTitle = documents[index].displayName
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

    private func closeActive() {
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
