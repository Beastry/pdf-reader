import Foundation
import PDFKit
import SwiftUI

/// Scrollable PDFKit view. Continuous vertical mode scrolls through pages; `pageIndex` also turns pages.
struct PDFKitView: NSViewRepresentable {
    let document: PDFDocument
    @Binding var pageIndex: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(pageIndex: $pageIndex)
    }

    func makeNSView(context: Context) -> PDFView {
        let pdfView = PDFView()
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.displayDirection = .vertical
        pdfView.displaysPageBreaks = true
        pdfView.document = document
        context.coordinator.observe(pdfView)
        return pdfView
    }

    func updateNSView(_ pdfView: PDFView, context: Context) {
        context.coordinator.pageIndex = $pageIndex
        let documentChanged = pdfView.document !== document
        if documentChanged {
            pdfView.document = document
            pdfView.autoScales = true
            DispatchQueue.main.async {
                pdfView.window?.makeFirstResponder(pdfView)
            }
        }
        guard document.pageCount > 0 else { return }
        let index = min(max(pageIndex, 0), document.pageCount - 1)
        guard let page = document.page(at: index) else { return }
        if pdfView.currentPage !== page {
            pdfView.go(to: page)
        }
    }

    final class Coordinator: NSObject {
        var pageIndex: Binding<Int>
        private var observer: NSObjectProtocol?

        init(pageIndex: Binding<Int>) {
            self.pageIndex = pageIndex
        }

        func observe(_ pdfView: PDFView) {
            guard observer == nil else { return }
            observer = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: pdfView,
                queue: .main
            ) { [weak self] notification in
                DispatchQueue.main.async {
                    self?.syncPageIndex(from: notification)
                }
            }
        }

        deinit {
            if let observer {
                NotificationCenter.default.removeObserver(observer)
            }
        }

        private func syncPageIndex(from notification: Notification) {
            guard let pdfView = notification.object as? PDFView,
                  let page = pdfView.currentPage,
                  let document = pdfView.document else { return }
            let index = document.index(for: page)
            guard index != NSNotFound, pageIndex.wrappedValue != index else { return }
            pageIndex.wrappedValue = index
        }
    }
}
