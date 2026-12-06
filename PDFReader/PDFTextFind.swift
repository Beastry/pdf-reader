import Foundation
import Observation
import PDFKit
import SwiftUI

/// In-memory search of the open PDF's text layer. This is not OCR, and nothing here
/// is written into the PDF or into `library.json`. The query is not stored.
enum PDFTextFind {
    /// Case-insensitive substring search, and nothing else.
    ///
    /// `PDFDocument.findString` is called with `NSString.CompareOptions.caseInsensitive` only.
    /// `PDF` matches `pdf`. This app does not pass `.literal`, `.diacriticInsensitive`,
    /// `.widthInsensitive`, `.regularExpression`, or `.backwards`, and it does not fold
    /// case, diacritics, or width itself. A hit is whatever PDFKit returns for that option.
    /// The match is a substring, not a whole word.
    static let options: NSString.CompareOptions = [.caseInsensitive]

    static func trimmedQuery(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Keeps a very long query from stretching the find bar. The search still uses the full trimmed string.
    static func displayQuery(_ query: String) -> String {
        let limit = 80
        guard query.count > limit else { return query }
        return String(query.prefix(limit)) + "…"
    }

    enum Result {
        case emptyQuery
        case noExtractableText
        case noMatches(query: String)
        case matches(query: String, selections: [PDFSelection])
    }

    /// Searches `document`'s existing text layer. Does not write the file.
    static func evaluate(_ raw: String, in document: PDFDocument) -> Result {
        let query = trimmedQuery(raw)
        guard !query.isEmpty else { return .emptyQuery }
        let found: [PDFSelection] = autoreleasepool {
            document.findString(query, withOptions: options)
        }
        let selections = found.filter { selection in
            pageIndex(of: selection, in: document) != nil
        }
        if !selections.isEmpty {
            return .matches(query: query, selections: selections)
        }
        if !ReadAloudText.containsExtractableText(document) {
            return .noExtractableText
        }
        return .noMatches(query: query)
    }

    /// Zero-based page of a match, or nil when the selection is not in `document`.
    static func pageIndex(of selection: PDFSelection, in document: PDFDocument) -> Int? {
        guard let page = selection.pages.first, page.document === document else { return nil }
        let index = document.index(for: page)
        guard index != NSNotFound, index >= 0, index < document.pageCount else { return nil }
        return index
    }

    /// Moves `offset` steps through `count` matches and wraps. A single match stays put.
    static func wrappedIndex(current: Int, count: Int, offset: Int) -> Int {
        guard count > 0 else { return 0 }
        var value = (current + offset) % count
        if value < 0 {
            value += count
        }
        return value
    }
}

/// Message shown in the find bar. Not written to `library.json`.
enum PDFTextFindNotice: Equatable {
    case emptyQuery
    case noExtractableText
    case noMatches(query: String)

    var title: String {
        switch self {
        case .emptyQuery:
            return "Enter text to find in this PDF."
        case .noExtractableText:
            return "Text could not be extracted from this PDF."
        case .noMatches:
            return "No matches."
        }
    }

    var detail: String {
        switch self {
        case .emptyQuery:
            return "Type a word or phrase, then choose Find. The PDF file is not changed."
        case .noExtractableText:
            return "Find needs selectable text. This document may be a scan or an image-only file. OCR is not used, and the PDF is not sent anywhere."
        case .noMatches(let query):
            let shown = PDFTextFind.displayQuery(query)
            return "No matches for \"\(shown)\". The page stays here. The PDF file is not changed."
        }
    }

    /// Same banner treatment as read-aloud when the PDF has no text layer.
    var usesNoTextBanner: Bool {
        if case .noExtractableText = self { return true }
        return false
    }
}

/// Find UI state for one reader window. The query and matches live only here.
@MainActor
@Observable
final class PDFTextFindModel {
    var isPresented = false
    var draft = ""
    private(set) var notice: PDFTextFindNotice?
    private(set) var matchLabel: String?
    private(set) var highlight: PDFSelection?
    /// Bumped when the PDF selection to show changes, including clearing it.
    private(set) var highlightToken = 0

    private struct Session {
        var documentID: ObjectIdentifier
        var query: String
        var selections: [PDFSelection]
        var index: Int
    }

    private var session: Session?

    func present() {
        isPresented = true
    }

    func close() {
        isPresented = false
        clearMatches()
        notice = nil
    }

    /// Drops the query and matches when the open PDF changes. Does not change the page.
    func resetForDocumentChange() {
        draft = ""
        isPresented = false
        clearMatches()
        notice = nil
    }

    func submit(in document: PDFDocument?, jump: (Int, PDFDocument) -> Void) {
        isPresented = true
        guard let document else { return }
        let query = PDFTextFind.trimmedQuery(draft)
        if sessionMatches(query, in: document) {
            move(by: 1, in: document, jump: jump)
            return
        }
        startFresh(in: document, jump: jump)
    }

    func next(in document: PDFDocument?, jump: (Int, PDFDocument) -> Void) {
        isPresented = true
        guard let document else { return }
        let query = PDFTextFind.trimmedQuery(draft)
        if sessionMatches(query, in: document) {
            move(by: 1, in: document, jump: jump)
            return
        }
        startFresh(in: document, jump: jump)
    }

    func previous(in document: PDFDocument?, jump: (Int, PDFDocument) -> Void) {
        isPresented = true
        guard let document else { return }
        let query = PDFTextFind.trimmedQuery(draft)
        if sessionMatches(query, in: document) {
            move(by: -1, in: document, jump: jump)
            return
        }
        startFresh(in: document, jump: jump)
    }

    private func sessionMatches(_ query: String, in document: PDFDocument) -> Bool {
        guard let session, !query.isEmpty else { return false }
        return session.documentID == ObjectIdentifier(document)
            && session.query == query
            && !session.selections.isEmpty
    }

    private func startFresh(in document: PDFDocument, jump: (Int, PDFDocument) -> Void) {
        switch PDFTextFind.evaluate(draft, in: document) {
        case .emptyQuery:
            reject(.emptyQuery, reason: "empty")
        case .noExtractableText:
            reject(.noExtractableText, reason: "no-extractable-text")
        case .noMatches(let query):
            reject(.noMatches(query: query), reason: "no-matches")
        case .matches(let query, let selections):
            session = Session(
                documentID: ObjectIdentifier(document),
                query: query,
                selections: selections,
                index: 0
            )
            notice = nil
            reveal(
                selections[0],
                matchIndex: 0,
                count: selections.count,
                reason: "search",
                in: document,
                jump: jump
            )
        }
    }

    private func move(by offset: Int, in document: PDFDocument, jump: (Int, PDFDocument) -> Void) {
        guard var session, session.documentID == ObjectIdentifier(document), !session.selections.isEmpty else {
            return
        }
        let index = PDFTextFind.wrappedIndex(current: session.index, count: session.selections.count, offset: offset)
        session.index = index
        self.session = session
        notice = nil
        let reason = offset < 0 ? "previous" : "next"
        reveal(
            session.selections[index],
            matchIndex: index,
            count: session.selections.count,
            reason: reason,
            in: document,
            jump: jump
        )
    }

    /// Highlights one match and asks the library to show its page.
    /// No call is made when the match has no page, so a failed lookup cannot rewrite `library.json`.
    private func reveal(
        _ selection: PDFSelection,
        matchIndex: Int,
        count: Int,
        reason: String,
        in document: PDFDocument,
        jump: (Int, PDFDocument) -> Void
    ) {
        guard let pageIndex = PDFTextFind.pageIndex(of: selection, in: document) else {
            print("PDF Reader: find match has no page")
            return
        }
        highlight = selection
        highlightToken += 1
        matchLabel = "Match \(matchIndex + 1) of \(count) on page \(pageIndex + 1)"
        print("PDF Reader: find \(reason) match=\(matchIndex + 1) of \(count) page=\(pageIndex + 1)")
        jump(pageIndex, document)
    }

    /// Clears matches and the selection. Does not change the visible page.
    private func reject(_ notice: PDFTextFindNotice, reason: String) {
        clearMatches()
        self.notice = notice
        print("PDF Reader: find rejected (\(reason))")
    }

    private func clearMatches() {
        session = nil
        matchLabel = nil
        let hadHighlight = highlight != nil
        highlight = nil
        if hadHighlight {
            highlightToken += 1
        }
    }
}

/// Find bar under the page label. The no-text case uses the read-aloud banner style.
struct FindBar: View {
    @Bindable var model: PDFTextFindModel
    var focusToken: Int
    var onSubmit: () -> Void
    var onNext: () -> Void
    var onPrevious: () -> Void
    var onClose: () -> Void
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            findControls
            findStatus
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { findBackground }
        .accessibilityElement(children: .contain)
        .onAppear {
            fieldFocused = true
        }
        .onChange(of: focusToken) { _, _ in
            fieldFocused = true
        }
    }

    private var findControls: some View {
        HStack(spacing: 8) {
            Label("Find", systemImage: "magnifyingglass")
                .font(.callout.weight(.semibold))
                .labelStyle(.titleAndIcon)
            TextField("Find in this PDF", text: $model.draft)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 280)
                .focused($fieldFocused)
                .onSubmit(onSubmit)
            Button("Find", action: onSubmit)
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .help("Find this text in the open PDF")
            Button("Find Next", action: onNext)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Find Next (⌘G)")
            Button("Find Previous", action: onPrevious)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Find Previous (⌥⌘G)")
            Spacer(minLength: 8)
            Button(action: onClose) {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.cancelAction)
            .help("Close Find. The page stays here, and the query is not saved.")
            .accessibilityLabel("Close Find")
        }
    }

    @ViewBuilder
    private var findStatus: some View {
        if let notice = model.notice {
            findNotice(notice)
        } else if let matchLabel = model.matchLabel {
            Text(matchLabel)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .accessibilityLabel(matchLabel)
        } else {
            Text("Searches selectable text in this PDF. Not OCR. The PDF is not uploaded or edited.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func findNotice(_ notice: PDFTextFindNotice) -> some View {
        if notice.usesNoTextBanner {
            Label {
                Text(notice.title)
                    .font(.callout.weight(.semibold))
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            }
            .labelStyle(.titleAndIcon)
            Text(notice.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(notice.title)
                .font(.callout.weight(.semibold))
                .foregroundStyle(.red)
                .accessibilityLabel(notice.title)
            Text(notice.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var findBackground: some View {
        if model.notice?.usesNoTextBanner == true {
            Color.orange.opacity(0.16)
        } else {
            Rectangle().fill(.bar)
        }
    }
}
