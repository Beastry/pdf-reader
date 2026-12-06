import AVFoundation
import Foundation
import Observation
import PDFKit

/// Text taken from a PDF's existing text layer. This is not OCR.
enum ReadAloudText {
    /// Short utterances so pause and stop apply promptly.
    static let maximumUtteranceLength = 400

    /// True when at least one page has selectable text. This is not OCR.
    /// Image placeholders alone do not count, matching read-aloud.
    static func containsExtractableText(_ document: PDFDocument) -> Bool {
        for index in 0..<document.pageCount {
            let hasText: Bool = autoreleasepool {
                guard let page = document.page(at: index) else { return false }
                return !pageText(page).isEmpty
            }
            if hasText {
                return true
            }
        }
        return false
    }

    /// Normalized text of each page, in order. An empty string means that page has no selectable text.
    static func pageTexts(from document: PDFDocument) -> [String] {
        var pages: [String] = []
        pages.reserveCapacity(document.pageCount)
        for index in 0..<document.pageCount {
            let piece: String = autoreleasepool {
                guard let page = document.page(at: index) else { return "" }
                return pageText(page)
            }
            pages.append(piece)
        }
        return pages
    }

    /// One spoken piece and the page it was taken from.
    /// `pageIndex` is zero-based. A chunk never mixes two pages.
    struct Chunk: Equatable {
        var text: String
        var pageIndex: Int
    }

    /// Utterances from `startPageIndex` through the last page.
    /// Empty pages are skipped, and pages before the start are not included.
    /// Each chunk stays on one page so the page being spoken is the page to show.
    static func chunks(from pages: [String], startingAt startPageIndex: Int) -> [Chunk] {
        guard !pages.isEmpty else { return [] }
        let start = min(max(startPageIndex, 0), pages.count)
        guard start < pages.count else { return [] }
        var result: [Chunk] = []
        for index in start..<pages.count {
            let page = pages[index]
            guard !page.isEmpty else { continue }
            for text in chunks(from: page) {
                result.append(Chunk(text: text, pageIndex: index))
            }
        }
        return result
    }

    /// Extractable text from `startPageIndex` through the last page, in order.
    /// Empty pages are skipped. An index at or past the end yields an empty string.
    static func joined(_ pages: [String], startingAt startPageIndex: Int) -> String {
        guard !pages.isEmpty else { return "" }
        let start = min(max(startPageIndex, 0), pages.count)
        guard start < pages.count else { return "" }
        var parts: [String] = []
        parts.reserveCapacity(pages.count - start)
        for page in pages[start...] where !page.isEmpty {
            parts.append(page)
        }
        return parts.joined(separator: "\n")
    }

    static func chunks(from text: String) -> [String] {
        let normalized = normalize(text)
        guard !normalized.isEmpty else { return [] }

        var chunks: [String] = []
        var current = ""
        for sentence in sentences(in: normalized) {
            if sentence.count > maximumUtteranceLength {
                appendCurrent(&current, to: &chunks)
                chunks.append(contentsOf: hardWrap(sentence, limit: maximumUtteranceLength))
                continue
            }
            if current.isEmpty {
                current = sentence
            } else if current.count + 1 + sentence.count <= maximumUtteranceLength {
                current += " " + sentence
            } else {
                appendCurrent(&current, to: &chunks)
                current = sentence
            }
        }
        appendCurrent(&current, to: &chunks)
        return chunks
    }

    /// PDFKit exposes the text layer through more than one accessor. Some files fill only one of them.
    private static func pageText(_ page: PDFPage) -> String {
        let crop = page.bounds(for: .cropBox)
        let candidates = [
            page.string ?? "",
            page.attributedString?.string ?? "",
            page.selection(for: crop)?.string ?? "",
        ]
        return candidates.map(normalize).max(by: { $0.count < $1.count }) ?? ""
    }

    /// Drops image placeholders and control characters. Collapses whitespace.
    /// A page that only marked images does not count as extractable text.
    private static func normalize(_ text: String) -> String {
        var scalars: [Unicode.Scalar] = []
        scalars.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars {
            if ignoredScalars.contains(scalar) {
                continue
            }
            if CharacterSet.whitespacesAndNewlines.contains(scalar) || CharacterSet.controlCharacters.contains(scalar) {
                scalars.append(" ")
            } else {
                scalars.append(scalar)
            }
        }
        return String(String.UnicodeScalarView(scalars))
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private static let ignoredScalars: Set<Unicode.Scalar> = [
        "\u{FFFC}", // object replacement, often an inline image
        "\u{FFFD}",
        "\u{200B}",
        "\u{200C}",
        "\u{200D}",
        "\u{FEFF}",
    ]

    /// Splits on sentence boundaries. ASCII punctuation splits only when a break follows, so "3.14" stays intact.
    private static func sentences(in text: String) -> [String] {
        var parts: [String] = []
        var current = ""
        let characters = Array(text)
        for index in characters.indices {
            let character = characters[index]
            current.append(character)
            let nextIsBreak = index + 1 >= characters.count || characters[index + 1].isWhitespace
            // Fullwidth punctuation ends a sentence even when the next character is not a space.
            // ASCII punctuation splits only at a break, so decimals such as "3.14" stay intact.
            let splitsHere = "。！？\n".contains(character) || (".!?".contains(character) && nextIsBreak)
            if splitsHere {
                let piece = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty {
                    parts.append(piece)
                }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty {
            parts.append(tail)
        }
        return parts
    }

    private static func appendCurrent(_ current: inout String, to chunks: inout [String]) {
        let piece = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !piece.isEmpty {
            chunks.append(piece)
        }
        current = ""
    }

    private static func hardWrap(_ text: String, limit: Int) -> [String] {
        var parts: [String] = []
        var remainder = Substring(text)
        while !remainder.isEmpty {
            if remainder.count <= limit {
                let piece = remainder.trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty {
                    parts.append(String(piece))
                }
                break
            }
            let windowEnd = remainder.index(remainder.startIndex, offsetBy: limit)
            let window = remainder[..<windowEnd]
            if let space = window.lastIndex(where: { $0.isWhitespace }), space > remainder.startIndex {
                let piece = remainder[..<space].trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty {
                    parts.append(String(piece))
                }
                remainder = remainder[remainder.index(after: space)...]
            } else {
                let piece = window.trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty {
                    parts.append(String(piece))
                }
                remainder = remainder[windowEnd...]
            }
            remainder = remainder.drop(while: { $0.isWhitespace })
        }
        return parts
    }
}

/// A page read-aloud has started speaking, for one open PDF.
/// `id` changes when the reader should turn. Later utterances on that same page keep the previous value.
struct ReadAloudSpokenPage: Equatable {
    var pageIndex: Int
    var documentID: ObjectIdentifier
    var id: Int
}

enum ReadAloudState: Equatable {
    case noDocument
    case noExtractableText
    case ready
    case speaking
    case paused
    case stopped
}

/// Speaks the open PDF with the system voice. `AVSpeechSynthesizer` runs on device.
/// No cloud TTS account, no upload, and no extra entitlement.
/// While a session is speaking or paused, `spokenPage` is the page whose text
/// has started. The reader turns to that page. Stop and a natural finish clear it.
@MainActor
@Observable
final class ReadAloudController {
    static let noTextMessage = "Text could not be extracted from this PDF."
    static let noTextDetail = "Read-aloud needs selectable text. This document may be a scan or an image-only file. Nothing is spoken. OCR is not used, and the PDF is not sent anywhere."
    static let noTextFromHereMessage = "Text could not be extracted from this page or later pages."
    static let noTextFromHereDetail = "Read-aloud starts at the current page and needs selectable text on this page or a later page. Nothing is spoken. OCR is not used, and the PDF is not sent anywhere."

    private(set) var state: ReadAloudState = .noDocument
    private(set) var statusText: String?
    /// Page of the utterance that just started, while this session is following.
    /// Nil when speech is stopped or has not started. Unchanged for later utterances on the same page.
    private(set) var spokenPage: ReadAloudSpokenPage?

    private let synthesizer = AVSpeechSynthesizer()
    private let callbacks = SpeechCallbacks()
    private var documentIdentity: ObjectIdentifier?
    private var documentTitle: String?
    /// Normalized text for every page of the open document. Empty entries have no selectable text.
    private var pageTexts: [String] = []
    /// Zero-based page the reader is showing. A new Start speaks from here onward.
    private var currentPageIndex = 0
    /// Page captured when a new Start is requested, including a start that waits for cancel.
    private var pendingStartPage: Int?
    private var pendingChunks: [ReadAloudText.Chunk] = []
    private var nextChunkIndex = 0
    private var session = UUID()
    /// Session whose page is already published. Same-page utterances in this session do not publish again.
    private var followedSession: UUID?
    private var spokenPageID = 0
    /// Utterances already handed to the synthesizer and not yet finished. Keeps the next sentence queued so playback does not wait on the delegate.
    private var inFlight = 0
    private var selectedVoice: AVSpeechSynthesisVoice?
    private var announcedStart = false
    /// `stopSpeaking` finishes asynchronously. Don't enqueue new speech until it has cancelled.
    private var awaitingCancel = false
    private var resumeAfterCancel = false

    init() {
        callbacks.onStart = { [weak self] token, pageIndex in
            Task { @MainActor in
                self?.speechStarted(token, pageIndex: pageIndex)
            }
        }
        callbacks.onFinish = { [weak self] token in
            Task { @MainActor in
                self?.speechFinished(token)
            }
        }
        callbacks.onCancel = { [weak self] token in
            Task { @MainActor in
                self?.speechCancelled(token)
            }
        }
        synthesizer.delegate = callbacks
    }

    /// Banner title when `state` is `.noExtractableText`.
    /// A document with no text layer keeps the original wording. A later page with no text from here on uses the same style with a page-range wording.
    var noTextBannerMessage: String {
        hasExtractableTextBeforeCurrentPage ? Self.noTextFromHereMessage : Self.noTextMessage
    }

    var noTextBannerDetail: String {
        hasExtractableTextBeforeCurrentPage ? Self.noTextFromHereDetail : Self.noTextDetail
    }

    var canStart: Bool {
        switch state {
        case .paused:
            // Resume does not depend on the page now on screen.
            return documentIdentity != nil
        case .ready, .stopped:
            return documentIdentity != nil && !speakableText(from: currentPageIndex).isEmpty
        case .speaking, .noDocument, .noExtractableText:
            return false
        }
    }

    var canPause: Bool {
        state == .speaking
    }

    var canStop: Bool {
        state == .speaking || state == .paused
    }

    /// Call when the open document changes. The same document does not restart speech.
    /// `pageIndex` is the reader's current page (zero-based). A new Start begins there.
    func use(document: PDFDocument?, title: String?, pageIndex: Int) {
        let identity = document.map { ObjectIdentifier($0) }
        guard identity != documentIdentity else { return }

        let interrupt = synthesizer.isSpeaking || synthesizer.isPaused || state == .speaking || state == .paused
        documentIdentity = identity
        documentTitle = title
        resumeAfterCancel = false
        pendingStartPage = nil
        currentPageIndex = clamped(pageIndex, count: document?.pageCount ?? 0)
        if interrupt {
            haltAudio(reason: "document changed")
            print("PDF Reader: read-aloud stopped because the open document changed")
        }
        prepare(document)
    }

    /// The page the reader is showing. A new Start begins on this page.
    /// Speaking and paused sessions keep the utterances they already queued.
    func noteVisiblePage(_ index: Int) {
        let page = clamped(index, count: pageTexts.count)
        guard page != currentPageIndex else { return }
        currentPageIndex = page
        guard !holdsSpeakingSession else {
            print("PDF Reader: read-aloud page is now \(page + 1) state=\(stateLabel) session unchanged")
            return
        }
        refreshIdleText()
    }

    func start() {
        guard documentIdentity != nil else {
            print("PDF Reader: read-aloud start ignored (no document open)")
            return
        }
        if state == .paused {
            // Continue the paused queue. Do not slice from the current page.
            state = .speaking
            statusText = "Speaking"
            if synthesizer.isPaused {
                synthesizer.continueSpeaking()
                print("PDF Reader: read-aloud resume")
            } else {
                print("PDF Reader: read-aloud resume between utterances")
            }
            fillQueue()
            return
        }
        if state == .speaking {
            print("PDF Reader: read-aloud start ignored (already speaking)")
            return
        }
        let text = speakableText(from: currentPageIndex)
        guard !text.isEmpty else {
            pendingStartPage = nil
            state = .noExtractableText
            statusText = nil
            print("PDF Reader: read-aloud cannot start from page \(currentPageIndex + 1) characters=0")
            return
        }
        pendingStartPage = currentPageIndex
        if awaitingCancel {
            resumeAfterCancel = true
            print("PDF Reader: read-aloud start will begin after the previous speech stops page=\(currentPageIndex + 1)")
            return
        }
        beginSpeaking()
    }

    func pause() {
        guard state == .speaking else {
            print("PDF Reader: read-aloud pause ignored (not speaking)")
            return
        }
        state = .paused
        statusText = "Paused"
        if synthesizer.isSpeaking && !synthesizer.isPaused {
            synthesizer.pauseSpeaking(at: .immediate)
        }
        print("PDF Reader: read-aloud pause")
    }

    func stop() {
        let wasActive = state == .speaking || state == .paused
        resumeAfterCancel = false
        pendingStartPage = nil
        haltAudio(reason: "stop")
        if wasActive {
            state = .stopped
            statusText = "Stopped"
        }
        revealNoTextIfIdleRangeEmpty()
        print("PDF Reader: read-aloud stop active=\(wasActive) state=\(stateLabel)")
    }

    private func speechStarted(_ token: UUID, pageIndex: Int) {
        guard token == session else { return }
        if !announcedStart {
            announcedStart = true
            print("PDF Reader: read-aloud synthesizer started")
        }
        if state == .speaking {
            statusText = "Speaking"
        }
        followSpokenPage(pageIndex)
    }

    /// Asks the reader to show `pageIndex` when speech of that page begins.
    /// A paused utterance can still report its start; that is the page pause stays on.
    /// Later utterances on the same page in this session do not ask again.
    private func followSpokenPage(_ pageIndex: Int) {
        guard state == .speaking || state == .paused else { return }
        guard let documentID = documentIdentity else { return }
        guard pageTexts.indices.contains(pageIndex) else { return }
        if followedSession == session,
           spokenPage?.documentID == documentID,
           spokenPage?.pageIndex == pageIndex {
            return
        }
        followedSession = session
        spokenPageID += 1
        spokenPage = ReadAloudSpokenPage(pageIndex: pageIndex, documentID: documentID, id: spokenPageID)
        print("PDF Reader: read-aloud follow page=\(pageIndex + 1)")
    }

    /// Stops automatic page turns. Does not move the reader.
    private func endPageFollow() {
        followedSession = nil
        guard spokenPage != nil else { return }
        spokenPage = nil
    }

    private func speechFinished(_ token: UUID) {
        guard token == session else {
            print("PDF Reader: read-aloud ignored a finished utterance from an older session")
            return
        }
        inFlight = max(0, inFlight - 1)
        if state == .paused && inFlight == 0 && nextChunkIndex >= pendingChunks.count {
            pendingChunks = []
            nextChunkIndex = 0
            state = .stopped
            statusText = "Finished"
            endPageFollow()
            print("PDF Reader: read-aloud finished while paused")
            revealNoTextIfIdleRangeEmpty()
            return
        }
        guard state == .speaking else {
            print("PDF Reader: read-aloud not advancing state=\(stateLabel) inFlight=\(inFlight)")
            return
        }
        fillQueue()
    }

    private func speechCancelled(_ token: UUID) {
        let matchesSession = token == session
        print("PDF Reader: read-aloud synthesizer cancelled matchesSession=\(matchesSession) awaiting=\(awaitingCancel) resume=\(resumeAfterCancel)")
        if matchesSession {
            pendingChunks = []
            nextChunkIndex = 0
            inFlight = 0
            endPageFollow()
            if state == .speaking || state == .paused {
                state = .stopped
                statusText = "Stopped"
            }
        }
        let shouldResume = resumeAfterCancel
        resumeAfterCancel = false
        awaitingCancel = false
        if shouldResume {
            beginSpeaking()
        }
    }

    private func prepare(_ document: PDFDocument?) {
        guard let document else {
            pageTexts = []
            pendingChunks = []
            currentPageIndex = 0
            endPageFollow()
            state = .noDocument
            statusText = nil
            print("PDF Reader: read-aloud cleared (no document open)")
            return
        }
        let started = Date()
        pageTexts = ReadAloudText.pageTexts(from: document)
        currentPageIndex = clamped(currentPageIndex, count: pageTexts.count)
        let seconds = String(format: "%.3f", Date().timeIntervalSince(started))
        let text = speakableText(from: currentPageIndex)
        if text.isEmpty {
            state = .noExtractableText
            statusText = nil
            if hasExtractableTextBeforeCurrentPage {
                print("PDF Reader: read-aloud has no extractable text from page \(currentPageIndex + 1) of \(document.pageCount) seconds=\(seconds)")
            } else {
                let title = documentTitle ?? "untitled"
                print("PDF Reader: text could not be extracted title=\(title) pages=\(document.pageCount) seconds=\(seconds)")
            }
        } else {
            state = .ready
            statusText = "Ready"
            let title = documentTitle ?? "untitled"
            print("PDF Reader: read-aloud ready title=\(title) pages=\(document.pageCount) startPage=\(currentPageIndex + 1) characters=\(text.count) seconds=\(seconds)")
        }
    }

    /// Updates the idle message when the visible page changes. Does not run during speech or pause.
    private func refreshIdleText() {
        let text = speakableText(from: currentPageIndex)
        if text.isEmpty {
            let becameEmpty = state != .noExtractableText
            state = .noExtractableText
            statusText = nil
            if becameEmpty {
                print("PDF Reader: read-aloud has no extractable text from page \(currentPageIndex + 1)")
            }
            return
        }
        if state == .noExtractableText || state == .noDocument {
            state = .ready
            statusText = "Ready"
            print("PDF Reader: read-aloud ready from page \(currentPageIndex + 1) characters=\(text.count)")
        }
    }

    private func beginSpeaking() {
        guard documentIdentity != nil else {
            pendingStartPage = nil
            print("PDF Reader: read-aloud start aborted (no document)")
            return
        }
        let page = pendingStartPage ?? currentPageIndex
        pendingStartPage = nil
        let text = speakableText(from: page)
        let chunks = ReadAloudText.chunks(from: pageTexts, startingAt: page)
        guard !chunks.isEmpty else {
            state = .noExtractableText
            statusText = nil
            print("PDF Reader: read-aloud start aborted from page \(page + 1) characters=0")
            return
        }
        session = UUID()
        announcedStart = false
        inFlight = 0
        pendingChunks = chunks
        nextChunkIndex = 0
        // Drop the previous session's page before the first utterance of this one.
        endPageFollow()
        let language = AVSpeechSynthesisVoice.currentLanguageCode()
        selectedVoice = AVSpeechSynthesisVoice(language: language)
        print("PDF Reader: read-aloud start title=\(documentTitle ?? "untitled") page=\(page + 1) chunks=\(chunks.count) characters=\(text.count) voice=\(voiceDescription(selectedVoice))")
        state = .speaking
        statusText = "Speaking"
        fillQueue()
    }

    private func speakableText(from pageIndex: Int) -> String {
        ReadAloudText.joined(pageTexts, startingAt: pageIndex)
    }

    /// After speech ends, a new Start uses the visible page. If that range has no text,
    /// show the no-text banner. Stopped or Finished stays when a later Start still has text.
    private func revealNoTextIfIdleRangeEmpty() {
        guard !holdsSpeakingSession else { return }
        guard state == .stopped || state == .ready else { return }
        guard speakableText(from: currentPageIndex).isEmpty else { return }
        state = .noExtractableText
        statusText = nil
        print("PDF Reader: read-aloud has no extractable text from page \(currentPageIndex + 1)")
    }

    /// True while a Start must not rebuild the utterance queue from the visible page.
    private var holdsSpeakingSession: Bool {
        state == .speaking || state == .paused || resumeAfterCancel
    }

    /// Selectable text on a page before the one a new Start would use.
    private var hasExtractableTextBeforeCurrentPage: Bool {
        guard currentPageIndex > 0 else { return false }
        let end = min(currentPageIndex, pageTexts.count)
        guard end > 0 else { return false }
        return pageTexts[..<end].contains { !$0.isEmpty }
    }

    private func clamped(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(index, 0), count - 1)
    }

    /// Keeps up to two utterances queued. Pause holds the queue; stop cancels it.
    private func fillQueue() {
        guard state == .speaking else { return }
        while inFlight < 2 && nextChunkIndex < pendingChunks.count {
            let chunk = pendingChunks[nextChunkIndex]
            let position = nextChunkIndex + 1
            let total = pendingChunks.count
            nextChunkIndex += 1
            inFlight += 1
            let utterance = AVSpeechUtterance(string: chunk.text)
            utterance.voice = selectedVoice
            UtteranceSession.stamp(session, pageIndex: chunk.pageIndex, on: utterance)
            print("PDF Reader: read-aloud queue chunk \(position)/\(total) characters=\(chunk.text.count) page=\(chunk.pageIndex + 1)")
            synthesizer.speak(utterance)
        }
        if inFlight == 0 {
            pendingChunks = []
            nextChunkIndex = 0
            state = .stopped
            statusText = "Finished"
            endPageFollow()
            print("PDF Reader: read-aloud finished")
            revealNoTextIfIdleRangeEmpty()
        }
    }

    private func haltAudio(reason: String) {
        pendingChunks = []
        nextChunkIndex = 0
        inFlight = 0
        announcedStart = false
        session = UUID()
        endPageFollow()
        if synthesizer.isSpeaking || synthesizer.isPaused {
            awaitingCancel = true
            synthesizer.stopSpeaking(at: .immediate)
            print("PDF Reader: read-aloud stopSpeaking reason=\(reason)")
        } else {
            awaitingCancel = false
            print("PDF Reader: read-aloud already silent reason=\(reason)")
        }
    }

    private func voiceDescription(_ voice: AVSpeechSynthesisVoice?) -> String {
        guard let voice else {
            return "system default (voice unresolved for \(AVSpeechSynthesisVoice.currentLanguageCode()))"
        }
        return "\(voice.name) id=\(voice.identifier) language=\(voice.language) quality=\(voice.quality.rawValue)"
    }

    private var stateLabel: String {
        switch state {
        case .noDocument: return "noDocument"
        case .noExtractableText: return "noExtractableText"
        case .ready: return "ready"
        case .speaking: return "speaking"
        case .paused: return "paused"
        case .stopped: return "stopped"
        }
    }
}

/// Retained by `ReadAloudController` because `AVSpeechSynthesizer.delegate` is weak.
/// The session id is read here, while the utterance is still alive, and then applied on the main actor.
private final class SpeechCallbacks: NSObject, AVSpeechSynthesizerDelegate {
    var onStart: ((UUID, Int) -> Void)?
    var onFinish: ((UUID) -> Void)?
    var onCancel: ((UUID) -> Void)?

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        guard let stamped = UtteranceSession.stamped(utterance) else { return }
        onStart?(stamped.session, stamped.pageIndex)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard let stamped = UtteranceSession.stamped(utterance) else { return }
        onFinish?(stamped.session)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        guard let stamped = UtteranceSession.stamped(utterance) else { return }
        onCancel?(stamped.session)
    }
}

/// Stamps the speech session onto an utterance without using the object's address.
/// `AVSpeechUtterance` has no user-info field; an associated object travels with the instance the delegate receives.
private enum UtteranceSession {
    struct Stamp {
        var session: UUID
        var pageIndex: Int
    }

    static func stamp(_ session: UUID, pageIndex: Int, on utterance: AVSpeechUtterance) {
        objc_setAssociatedObject(
            utterance,
            tokenKey,
            ReadAloudUtteranceToken(session: session, pageIndex: pageIndex),
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
    }

    static func stamped(_ utterance: AVSpeechUtterance) -> Stamp? {
        guard let token = objc_getAssociatedObject(utterance, tokenKey) as? ReadAloudUtteranceToken else {
            return nil
        }
        return Stamp(session: token.session, pageIndex: token.pageIndex)
    }

    /// Kept alive for the process so `tokenKey` never dangles.
    private static let keyObject = ReadAloudUtteranceTokenKey()
    private static let tokenKey = Unmanaged.passUnretained(keyObject).toOpaque()
}

private final class ReadAloudUtteranceToken: NSObject {
    let session: UUID
    let pageIndex: Int
    init(session: UUID, pageIndex: Int) {
        self.session = session
        self.pageIndex = pageIndex
    }
}

private final class ReadAloudUtteranceTokenKey: NSObject {}
