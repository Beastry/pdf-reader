import AVFoundation
import Foundation
import Observation
import PDFKit

/// Text taken from a PDF's existing text layer. This is not OCR.
enum ReadAloudText {
    /// Short utterances so pause and stop apply promptly.
    static let maximumUtteranceLength = 400

    /// Extractable text for the whole document, pages in order.
    /// Empty when every page has no selectable text (a scan or image-only PDF).
    static func extract(from document: PDFDocument) -> String {
        var parts: [String] = []
        parts.reserveCapacity(document.pageCount)
        for index in 0..<document.pageCount {
            let piece: String = autoreleasepool {
                guard let page = document.page(at: index) else { return "" }
                return pageText(page)
            }
            if !piece.isEmpty {
                parts.append(piece)
            }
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
@MainActor
@Observable
final class ReadAloudController {
    static let noTextMessage = "Text could not be extracted from this PDF."
    static let noTextDetail = "Read-aloud needs selectable text. This document may be a scan or an image-only file. Nothing is spoken. OCR is not used, and the PDF is not sent anywhere."

    private(set) var state: ReadAloudState = .noDocument
    private(set) var statusText: String?

    private let synthesizer = AVSpeechSynthesizer()
    private let callbacks = SpeechCallbacks()
    private var documentIdentity: ObjectIdentifier?
    private var documentTitle: String?
    private var cachedText = ""
    private var pendingChunks: [String] = []
    private var nextChunkIndex = 0
    private var session = UUID()
    /// Utterances already handed to the synthesizer and not yet finished. Keeps the next sentence queued so playback does not wait on the delegate.
    private var inFlight = 0
    private var selectedVoice: AVSpeechSynthesisVoice?
    private var announcedStart = false
    /// `stopSpeaking` finishes asynchronously. Don't enqueue new speech until it has cancelled.
    private var awaitingCancel = false
    private var resumeAfterCancel = false

    init() {
        callbacks.onStart = { [weak self] token in
            Task { @MainActor in
                self?.speechStarted(token)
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

    var canStart: Bool {
        switch state {
        case .ready, .stopped, .paused:
            return !cachedText.isEmpty && documentIdentity != nil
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
    func use(document: PDFDocument?, title: String?) {
        let identity = document.map { ObjectIdentifier($0) }
        guard identity != documentIdentity else { return }

        let interrupt = synthesizer.isSpeaking || synthesizer.isPaused || state == .speaking || state == .paused
        documentIdentity = identity
        documentTitle = title
        resumeAfterCancel = false
        if interrupt {
            haltAudio(reason: "document changed")
            print("PDF Reader: read-aloud stopped because the open document changed")
        }
        prepare(document)
    }

    func start() {
        guard documentIdentity != nil else {
            print("PDF Reader: read-aloud start ignored (no document open)")
            return
        }
        guard state != .noExtractableText, !cachedText.isEmpty else {
            state = .noExtractableText
            statusText = nil
            print("PDF Reader: read-aloud cannot start. \(Self.noTextMessage)")
            return
        }
        if state == .paused {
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
        if awaitingCancel {
            resumeAfterCancel = true
            print("PDF Reader: read-aloud start will begin after the previous speech stops")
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
        haltAudio(reason: "stop")
        if wasActive {
            state = .stopped
            statusText = "Stopped"
        }
        print("PDF Reader: read-aloud stop active=\(wasActive) state=\(stateLabel)")
    }

    private func speechStarted(_ token: UUID) {
        guard token == session else { return }
        if !announcedStart {
            announcedStart = true
            print("PDF Reader: read-aloud synthesizer started")
        }
        if state == .speaking {
            statusText = "Speaking"
        }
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
            print("PDF Reader: read-aloud finished while paused")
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
            cachedText = ""
            pendingChunks = []
            state = .noDocument
            statusText = nil
            print("PDF Reader: read-aloud cleared (no document open)")
            return
        }
        let started = Date()
        let text = ReadAloudText.extract(from: document)
        cachedText = text
        let seconds = String(format: "%.3f", Date().timeIntervalSince(started))
        let title = documentTitle ?? "untitled"
        if text.isEmpty {
            state = .noExtractableText
            statusText = nil
            print("PDF Reader: text could not be extracted title=\(title) pages=\(document.pageCount) seconds=\(seconds)")
        } else {
            state = .ready
            statusText = "Ready"
            print("PDF Reader: read-aloud ready title=\(title) pages=\(document.pageCount) characters=\(text.count) seconds=\(seconds)")
        }
    }

    private func beginSpeaking() {
        guard documentIdentity != nil else {
            print("PDF Reader: read-aloud start aborted (no document)")
            return
        }
        let chunks = ReadAloudText.chunks(from: cachedText)
        guard !chunks.isEmpty else {
            state = .noExtractableText
            statusText = nil
            print("PDF Reader: read-aloud start aborted. \(Self.noTextMessage)")
            return
        }
        session = UUID()
        announcedStart = false
        inFlight = 0
        pendingChunks = chunks
        nextChunkIndex = 0
        let language = AVSpeechSynthesisVoice.currentLanguageCode()
        selectedVoice = AVSpeechSynthesisVoice(language: language)
        print("PDF Reader: read-aloud start title=\(documentTitle ?? "untitled") chunks=\(chunks.count) characters=\(cachedText.count) voice=\(voiceDescription(selectedVoice))")
        state = .speaking
        statusText = "Speaking"
        fillQueue()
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
            let utterance = AVSpeechUtterance(string: chunk)
            utterance.voice = selectedVoice
            UtteranceSession.stamp(session, on: utterance)
            print("PDF Reader: read-aloud queue chunk \(position)/\(total) characters=\(chunk.count)")
            synthesizer.speak(utterance)
        }
        if inFlight == 0 {
            pendingChunks = []
            nextChunkIndex = 0
            state = .stopped
            statusText = "Finished"
            print("PDF Reader: read-aloud finished")
        }
    }

    private func haltAudio(reason: String) {
        pendingChunks = []
        nextChunkIndex = 0
        inFlight = 0
        announcedStart = false
        session = UUID()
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
    var onStart: ((UUID) -> Void)?
    var onFinish: ((UUID) -> Void)?
    var onCancel: ((UUID) -> Void)?

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        guard let token = UtteranceSession.session(of: utterance) else { return }
        onStart?(token)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard let token = UtteranceSession.session(of: utterance) else { return }
        onFinish?(token)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        guard let token = UtteranceSession.session(of: utterance) else { return }
        onCancel?(token)
    }
}

/// Stamps the speech session onto an utterance without using the object's address.
/// `AVSpeechUtterance` has no user-info field; an associated object travels with the instance the delegate receives.
private enum UtteranceSession {
    static func stamp(_ session: UUID, on utterance: AVSpeechUtterance) {
        objc_setAssociatedObject(
            utterance,
            tokenKey,
            ReadAloudUtteranceToken(session: session),
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
    }

    static func session(of utterance: AVSpeechUtterance) -> UUID? {
        (objc_getAssociatedObject(utterance, tokenKey) as? ReadAloudUtteranceToken)?.session
    }

    /// Kept alive for the process so `tokenKey` never dangles.
    private static let keyObject = ReadAloudUtteranceTokenKey()
    private static let tokenKey = Unmanaged.passUnretained(keyObject).toOpaque()
}

private final class ReadAloudUtteranceToken: NSObject {
    let session: UUID
    init(session: UUID) { self.session = session }
}

private final class ReadAloudUtteranceTokenKey: NSObject {}
