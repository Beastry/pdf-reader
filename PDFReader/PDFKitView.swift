import AppKit
import PDFKit
import SwiftUI

/// Scrollable PDFKit view. Continuous vertical mode scrolls through pages; `pageIndex` also turns pages.
///
/// The library owns `pageIndex`. This view moves to that page, including a page restored from
/// library metadata. User page changes are reported with the `PDFDocument` they belong to.
struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument
    let pageIndex: Int
    /// PDFKit selection for the current find match. Nil clears the selection.
    var highlightedSelection: PDFSelection? = nil
    /// Changes when a new match should be shown, including when the selection is cleared.
    var highlightToken: Int = 0
    var onPageChange: (PDFDocument, Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPageChange: onPageChange)
    }

    func makeNSView(context: Context) -> ReaderPDFView {
        let pdfView = ReaderPDFView()
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.displaysPageBreaks = true
        context.coordinator.attach(to: pdfView)
        context.coordinator.render(
            pdfView,
            document: document,
            pageIndex: pageIndex,
            highlightedSelection: highlightedSelection,
            highlightToken: highlightToken
        )
        return pdfView
    }

    func updateNSView(_ pdfView: ReaderPDFView, context: Context) {
        context.coordinator.onPageChange = onPageChange
        context.coordinator.render(
            pdfView,
            document: document,
            pageIndex: pageIndex,
            highlightedSelection: highlightedSelection,
            highlightToken: highlightToken
        )
    }

    /// PDFKit selects page 1 when a document is attached, and can do it again when autoscale
    /// runs inside `layout`. While `restorePageIndex` is set, those jumps are not recorded,
    /// and `layout` moves back to the requested page until the user scrolls or turns pages.
    final class ReaderPDFView: PDFView {
        /// Zero-based page to keep visible. Nil once the user takes over.
        var restorePageIndex: Int?
        var onRevealRestoredPage: ((PDFPage) -> Void)?
        /// True while a programmatic `go(to:)` is running, so that scroll notification is not a user gesture.
        var isApplyingProgrammaticPage = false
        private var revealing = false
        private var revealQueued = false
        private var revealAttempts = 0
        private var scrollObservers: [NSObjectProtocol] = []

        func armRestore(to index: Int) {
            restorePageIndex = index
            revealAttempts = 0
        }

        func cancelRestore() {
            restorePageIndex = nil
            revealAttempts = 0
        }

        override func layout() {
            super.layout()
            installScrollObserverIfNeeded()
            revealRestoredPageIfNeeded()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window != nil {
                revealAttempts = 0
            }
            installScrollObserverIfNeeded()
            revealRestoredPageIfNeeded()
        }

        /// Find, Find Next, and Find Previous are menu shortcuts. Let the menu handle them
        /// while this view is first responder. Other keys, including Go to Page (⇧⌘G), stay as they are.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let characters = event.charactersIgnoringModifiers?.lowercased()
            let commandFind = flags.contains(.command)
                && !flags.contains(.shift)
                && !flags.contains(.control)
                && (characters == "f" || characters == "g")
            if commandFind {
                return false
            }
            return super.performKeyEquivalent(with: event)
        }

        deinit {
            for observer in scrollObservers {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        private func installScrollObserverIfNeeded() {
            guard scrollObservers.isEmpty, let scrollView = liveScrollView() else { return }
            let names = [
                NSScrollView.willStartLiveScrollNotification,
                NSScrollView.didLiveScrollNotification,
            ]
            for name in names {
                let observer = NotificationCenter.default.addObserver(
                    forName: name,
                    object: scrollView,
                    queue: nil
                ) { [weak self] _ in
                    guard let self, !self.isApplyingProgrammaticPage else { return }
                    self.cancelRestore()
                }
                scrollObservers.append(observer)
            }
        }

        private func liveScrollView() -> NSScrollView? {
            if let scrollView = documentView?.enclosingScrollView {
                return scrollView
            }
            return subviews.compactMap { $0 as? NSScrollView }.first
        }

        private func revealRestoredPageIfNeeded() {
            guard !revealing, let restorePageIndex else { return }
            guard window != nil, bounds.width > 1, bounds.height > 1 else { return }
            guard let document, document.pageCount > 0 else { return }
            let index = min(max(restorePageIndex, 0), document.pageCount - 1)
            guard let page = document.page(at: index) else { return }
            if currentPage === page {
                revealAttempts = 0
                return
            }
            // `go(to:)` from inside `layout` can re-enter layout. Queue one attempt instead.
            guard !revealQueued else { return }
            revealAttempts += 1
            guard revealAttempts <= 12 else { return }
            revealQueued = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.revealQueued = false
                guard self.restorePageIndex != nil,
                      let currentDocument = self.document,
                      let pageDocument = page.document,
                      pageDocument === currentDocument else { return }
                guard self.currentPage !== page else {
                    self.revealAttempts = 0
                    return
                }
                self.revealing = true
                self.onRevealRestoredPage?(page)
                self.revealing = false
            }
        }
    }

    final class Coordinator: NSObject {
        var onPageChange: (PDFDocument, Int) -> Void
        private var observer: NSObjectProtocol?
        private weak var pdfView: ReaderPDFView?
        private var pageSyncGeneration = 0
        private var programmaticDepth = 0
        private var appliedHighlightToken = -1
        private var highlightApplyID = 0

        init(onPageChange: @escaping (PDFDocument, Int) -> Void) {
            self.onPageChange = onPageChange
        }

        func attach(to pdfView: ReaderPDFView) {
            self.pdfView = pdfView
            pdfView.onRevealRestoredPage = { [weak self, weak pdfView] page in
                guard let self, let pdfView else { return }
                self.withoutAdoptingPageChange {
                    self.move(pdfView, to: page)
                }
            }
            guard observer == nil else { return }
            observer = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: pdfView,
                queue: nil
            ) { [weak self] notification in
                guard let self else { return }
                let programmatic = self.programmaticDepth > 0
                let userMoved = !programmatic && Self.isUserPageEvent(NSApp.currentEvent)
                if userMoved {
                    self.pdfView?.cancelRestore()
                }
                let generation = self.pageSyncGeneration
                let restoreArmed = self.pdfView?.restorePageIndex != nil
                let ignore = programmatic || (restoreArmed && !userMoved)
                DispatchQueue.main.async { [weak self] in
                    self?.adoptVisiblePage(
                        from: notification,
                        generation: generation,
                        ignore: ignore
                    )
                }
            }
        }

        deinit {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        func render(
            _ pdfView: ReaderPDFView,
            document: PDFDocument,
            pageIndex: Int,
            highlightedSelection: PDFSelection?,
            highlightToken: Int
        ) {
            let index = clamped(pageIndex, in: document)
            let documentChanged = pdfView.document !== document
            if documentChanged {
                appliedHighlightToken = -1
                withoutAdoptingPageChange {
                    pdfView.setCurrentSelection(nil, animate: false)
                    pdfView.document = document
                    pdfView.autoScales = true
                }
                if index > 0 {
                    pdfView.armRestore(to: index)
                } else {
                    pdfView.cancelRestore()
                }
                show(index, in: document, on: pdfView)
                DispatchQueue.main.async {
                    pdfView.window?.makeFirstResponder(pdfView)
                }
            } else {
                if let armed = pdfView.restorePageIndex, armed != index {
                    pdfView.cancelRestore()
                }
                if pdfView.restorePageIndex == nil {
                    show(index, in: document, on: pdfView)
                }
            }

            if highlightToken != appliedHighlightToken {
                appliedHighlightToken = highlightToken
                applyHighlight(highlightedSelection, expectedDocument: document, on: pdfView)
            }
        }

        /// Selects one find match and scrolls it into view. A nil selection clears the highlight
        /// and does not move the page. This does not write the PDF.
        private func applyHighlight(
            _ selection: PDFSelection?,
            expectedDocument: PDFDocument,
            on pdfView: ReaderPDFView
        ) {
            highlightApplyID += 1
            let applyID = highlightApplyID
            guard let selection,
                  let page = selection.pages.first,
                  page.document === expectedDocument,
                  expectedDocument.index(for: page) != NSNotFound else {
                withoutAdoptingPageChange {
                    pdfView.setCurrentSelection(nil, animate: false)
                }
                return
            }
            pdfView.cancelRestore()
            withoutAdoptingPageChange {
                pdfView.setCurrentSelection(selection, animate: false)
                pdfView.go(to: selection)
            }
            DispatchQueue.main.async { [weak self, weak pdfView] in
                guard let self, let pdfView, applyID == self.highlightApplyID else { return }
                guard pdfView.document === expectedDocument else { return }
                self.withoutAdoptingPageChange {
                    pdfView.setCurrentSelection(selection, animate: false)
                    pdfView.scrollSelectionToVisible(nil)
                }
            }
        }

        private func show(_ index: Int, in document: PDFDocument, on pdfView: PDFView) {
            guard document.pageCount > 0, let page = document.page(at: index) else { return }
            guard pdfView.currentPage !== page else { return }
            withoutAdoptingPageChange {
                move(pdfView, to: page)
            }
        }

        /// Pins the top of `page` to the top of the viewport so a restored page is not left mid-scroll.
        private func move(_ pdfView: PDFView, to page: PDFPage) {
            let bounds = page.bounds(for: pdfView.displayBox)
            if bounds.height > 1 {
                // Stay a point inside the page so the top edge is not treated as the previous page.
                let topLeft = NSPoint(x: bounds.minX, y: bounds.maxY - 1)
                pdfView.go(to: PDFDestination(page: page, at: topLeft))
            }
            if pdfView.currentPage !== page {
                pdfView.go(to: page)
            }
        }

        private func withoutAdoptingPageChange(_ body: () -> Void) {
            programmaticDepth += 1
            pdfView?.isApplyingProgrammaticPage = true
            body()
            programmaticDepth -= 1
            if programmaticDepth == 0 {
                pdfView?.isApplyingProgrammaticPage = false
                pageSyncGeneration += 1
            }
        }

        private func adoptVisiblePage(from notification: Notification, generation: Int, ignore: Bool) {
            guard !ignore, generation == pageSyncGeneration else { return }
            guard let pdfView = notification.object as? ReaderPDFView, pdfView === self.pdfView else { return }
            guard let document = pdfView.document, let page = pdfView.currentPage else { return }
            let index = document.index(for: page)
            guard index != NSNotFound else { return }
            onPageChange(document, index)
        }

        private func clamped(_ index: Int, in document: PDFDocument) -> Int {
            guard document.pageCount > 0 else { return 0 }
            return min(max(index, 0), document.pageCount - 1)
        }

        private static func isUserPageEvent(_ event: NSEvent?) -> Bool {
            guard let event else { return false }
            switch event.type {
            case .scrollWheel, .swipe, .magnify, .beginGesture, .endGesture, .keyDown:
                return true
            default:
                return false
            }
        }
    }
}
