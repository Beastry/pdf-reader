import AppKit
import Foundation
import PDFKit
import SwiftUI

/// Read-only snapshot of one PDF's outline (`PDFDocument.outlineRoot` / `PDFOutline`).
///
/// Values are labels and page indexes only. The snapshot does not retain `PDFOutline`,
/// and nothing here inserts, removes, or writes outline items. `isOpen` is never set,
/// so reading the outline does not change the document. Named page bookmarks are a
/// different list and are not created from these nodes.
enum DocumentOutline {
    struct Node: Identifiable, Equatable {
        /// Path from the outline root, such as "0.2". "root" is used only when the
        /// invisible root is itself the only entry.
        let id: String
        let label: String
        /// Zero-based page in this document. Nil when PDFKit has no page for the entry.
        let pageIndex: Int?
        let children: [Node]
    }

    struct Tree: Equatable {
        var nodes: [Node]
        /// True when a depth or count limit stopped the walk. The entries that were read are still shown.
        var truncated: Bool
    }

    private static let maxNodes = 10000
    private static let maxDepth = 40
    private static let maxLabelLength = 500

    /// Walks `document.outlineRoot`. Call on the main thread.
    static func tree(in document: PDFDocument) -> Tree {
        guard let root = document.outlineRoot else {
            return Tree(nodes: [], truncated: false)
        }
        var visited: Set<ObjectIdentifier> = [ObjectIdentifier(root)]
        var produced = 0
        var truncated = false
        let top = children(
            of: root,
            in: document,
            path: "",
            depth: 0,
            visited: &visited,
            produced: &produced,
            truncated: &truncated
        )
        if !top.isEmpty || truncated || root.numberOfChildren > 0 {
            return Tree(nodes: top, truncated: truncated)
        }
        let index = pageIndex(for: root, in: document)
        guard index != nil || !isBlank(root.label) else {
            return Tree(nodes: [], truncated: false)
        }
        let node = Node(id: "root", label: displayLabel(root.label), pageIndex: index, children: [])
        return Tree(nodes: [node], truncated: false)
    }

    static func count(_ nodes: [Node]) -> Int {
        nodes.reduce(0) { $0 + 1 + count($1.children) }
    }

    /// Page for the entry at `path`, read again from the live outline. Nil if that entry
    /// is missing or PDFKit still has no page. Does not modify the outline.
    static func pageIndex(atPath path: String, in document: PDFDocument) -> Int? {
        guard let root = document.outlineRoot else { return nil }
        if path == "root" {
            return pageIndex(for: root, in: document)
        }
        let parts = path.split(separator: ".")
        guard !parts.isEmpty, parts.count <= maxDepth else { return nil }
        var indexes: [Int] = []
        indexes.reserveCapacity(parts.count)
        for part in parts {
            guard let index = Int(part), index >= 0 else { return nil }
            indexes.append(index)
        }
        var current = root
        for index in indexes {
            let reported = current.numberOfChildren
            guard reported > 0, index < reported, let child = current.child(at: index) else { return nil }
            current = child
        }
        return pageIndex(for: current, in: document)
    }

    static func idsWithChildren(in nodes: [Node]) -> Set<String> {
        var ids: Set<String> = []
        func walk(_ nodes: [Node]) {
            for node in nodes where !node.children.isEmpty {
                ids.insert(node.id)
                walk(node.children)
            }
        }
        walk(nodes)
        return ids
    }

    private static func children(
        of outline: PDFOutline,
        in document: PDFDocument,
        path: String,
        depth: Int,
        visited: inout Set<ObjectIdentifier>,
        produced: inout Int,
        truncated: inout Bool
    ) -> [Node] {
        if truncated {
            return []
        }
        if depth >= maxDepth {
            if outline.numberOfChildren > 0 {
                truncated = true
            }
            return []
        }
        let reported = outline.numberOfChildren
        guard reported > 0 else { return [] }
        let limit = min(reported, maxNodes)
        if reported > limit {
            truncated = true
        }
        var nodes: [Node] = []
        var index = 0
        while index < limit {
            if produced >= maxNodes {
                truncated = true
                break
            }
            let childIndex = index
            index += 1
            guard let child = outline.child(at: childIndex) else { continue }
            let identity = ObjectIdentifier(child)
            guard visited.insert(identity).inserted else { continue }
            produced += 1
            let childPath = path.isEmpty ? "\(childIndex)" : "\(path).\(childIndex)"
            let nested = children(
                of: child,
                in: document,
                path: childPath,
                depth: depth + 1,
                visited: &visited,
                produced: &produced,
                truncated: &truncated
            )
            nodes.append(Node(
                id: childPath,
                label: displayLabel(child.label),
                pageIndex: pageIndex(for: child, in: document),
                children: nested
            ))
        }
        return nodes
    }

    /// Prefers `PDFOutline.destination`, then a GoTo action. Other actions have no page in this file.
    private static func pageIndex(for outline: PDFOutline, in document: PDFDocument) -> Int? {
        if let index = resolvedPageIndex(outline.destination, in: document) {
            return index
        }
        guard let goTo = outline.action as? PDFActionGoTo else { return nil }
        return resolvedPageIndex(goTo.destination, in: document)
    }

    private static func resolvedPageIndex(_ destination: PDFDestination?, in document: PDFDocument) -> Int? {
        guard let page = destination?.page else { return nil }
        if let owner = page.document, owner !== document {
            return nil
        }
        let index = document.index(for: page)
        if index != NSNotFound, document.pageCount > 0, index >= 0, index < document.pageCount {
            return index
        }
        guard document.pageCount > 0 else { return nil }
        for candidate in 0..<document.pageCount where document.page(at: candidate) === page {
            return candidate
        }
        return nil
    }

    private static func isBlank(_ raw: String?) -> Bool {
        guard let raw else { return true }
        return raw.allSatisfy { $0.isWhitespace }
    }

    private static func displayLabel(_ raw: String?) -> String {
        let collapsed = (raw ?? "")
            .split { $0.isWhitespace }
            .joined(separator: " ")
        if collapsed.isEmpty {
            return "Untitled"
        }
        if collapsed.count <= maxLabelLength {
            return collapsed
        }
        return String(collapsed.prefix(maxLabelLength)) + "…"
    }
}

/// One outline snapshot for the open `PDFDocument` instance.
/// The cache holds labels and page indexes, not `PDFOutline` objects.
/// Call from the main thread; PDFKit outline reads are done there.
final class OutlineMemory {
    private var identity: ObjectIdentifier?
    private var cached: [DocumentOutline.Node] = []

    func nodes(in document: PDFDocument) -> [DocumentOutline.Node] {
        let id = ObjectIdentifier(document)
        if identity == id {
            return cached
        }
        let tree = DocumentOutline.tree(in: document)
        identity = id
        cached = tree.nodes
        print("PDF Reader: outline items=\(DocumentOutline.count(tree.nodes)) truncated=\(tree.truncated)")
        return cached
    }

    func clear() {
        identity = nil
        cached = []
    }
}

/// Outline column for the open PDF. Visually separate from the library page-bookmark list.
struct OutlinePanel: View {
    let document: PDFDocument
    let nodes: [DocumentOutline.Node]
    let currentPageIndex: Int
    let onJump: (Int) -> Void

    @State private var expansion = OutlineExpansion.expandedAll

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            if nodes.isEmpty {
                emptyState
            } else {
                ScrollView {
                    OutlineTree(
                        nodes: nodes,
                        depth: 0,
                        document: document,
                        currentPageIndex: currentPageIndex,
                        isExpanded: { isExpanded($0) },
                        toggle: { toggle($0) },
                        onJump: onJump
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(width: 220)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .controlBackgroundColor))
        .accessibilityElement(children: .contain)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Outline", systemImage: "list.bullet.indent")
                .font(.headline)
                .labelStyle(.titleAndIcon)
            Text("From this PDF. Read only.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help("Outline stored in this PDF. Choosing an entry turns to that page. The PDF is not changed, and library bookmarks are not changed.")
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "list.bullet.indent")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text("No Outline")
                .font(.callout.weight(.semibold))
            Text("This PDF has no outline. Nothing is written into the file.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func isExpanded(_ node: DocumentOutline.Node) -> Bool {
        guard !node.children.isEmpty else { return false }
        switch expansion {
        case .expandedAll:
            return true
        case .chosen(let ids):
            return ids.contains(node.id)
        }
    }

    private func toggle(_ node: DocumentOutline.Node) {
        guard !node.children.isEmpty else { return }
        var ids: Set<String>
        switch expansion {
        case .expandedAll:
            ids = DocumentOutline.idsWithChildren(in: nodes)
        case .chosen(let current):
            ids = current
        }
        if ids.contains(node.id) {
            ids.remove(node.id)
        } else {
            ids.insert(node.id)
        }
        expansion = .chosen(ids)
    }
}

private enum OutlineExpansion {
    /// Every parent is open, so nested entries PDFKit provided are visible.
    case expandedAll
    case chosen(Set<String>)
}

private struct OutlineTree: View {
    let nodes: [DocumentOutline.Node]
    let depth: Int
    let document: PDFDocument
    let currentPageIndex: Int
    let isExpanded: (DocumentOutline.Node) -> Bool
    let toggle: (DocumentOutline.Node) -> Void
    let onJump: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(nodes) { node in
                OutlineBranch(
                    node: node,
                    depth: depth,
                    document: document,
                    currentPageIndex: currentPageIndex,
                    isExpanded: isExpanded,
                    toggle: toggle,
                    onJump: onJump
                )
            }
        }
    }
}

private struct OutlineBranch: View {
    let node: DocumentOutline.Node
    let depth: Int
    let document: PDFDocument
    let currentPageIndex: Int
    let isExpanded: (DocumentOutline.Node) -> Bool
    let toggle: (DocumentOutline.Node) -> Void
    let onJump: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row
            if isExpanded(node) {
                OutlineTree(
                    nodes: node.children,
                    depth: depth + 1,
                    document: document,
                    currentPageIndex: currentPageIndex,
                    isExpanded: isExpanded,
                    toggle: toggle,
                    onJump: onJump
                )
            }
        }
    }

    private var row: some View {
        HStack(alignment: .top, spacing: 4) {
            disclosure
            jumpButton
        }
        .padding(.leading, 8 + CGFloat(depth) * 14)
        .padding(.trailing, 8)
        .padding(.vertical, 3)
        .background(isCurrent ? Color.primary.opacity(0.06) : Color.clear)
        .overlay(alignment: .leading) {
            if isCurrent {
                Capsule()
                    .fill(Color.primary.opacity(0.45))
                    .frame(width: 3)
                    .padding(.vertical, 3)
            }
        }
        .modifier(OutlineGoToMenu(enabled: node.pageIndex != nil, jump: { jump() }))
    }

    private var disclosure: some View {
        Group {
            if node.children.isEmpty {
                Color.clear
                    .frame(width: 16, height: 16)
                    .padding(.top, 2)
                    .accessibilityHidden(true)
            } else {
                Button {
                    toggle(node)
                } label: {
                    Image(systemName: isExpanded(node) ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold))
                        .frame(width: 16, height: 16)
                        .padding(.top, 2)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded(node) ? "Collapse \(node.label)" : "Expand \(node.label)")
            }
        }
    }

    private var jumpButton: some View {
        Button {
            jump()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(node.label)
                    .font(.callout)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(pageNumber)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(minWidth: 24, alignment: .trailing)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity, alignment: .leading)
        .disabled(node.pageIndex == nil)
        .help(helpText)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint(node.pageIndex == nil ? "No page to open" : "Jump to this page")
        .accessibilityAddTraits(isCurrent ? .isSelected : AccessibilityTraits())
    }

    private var isCurrent: Bool {
        node.pageIndex == currentPageIndex
    }

    private var pageNumber: String {
        guard let pageIndex = node.pageIndex else { return "—" }
        return "\(pageIndex + 1)"
    }

    private var helpText: String {
        guard let pageIndex = node.pageIndex else {
            return "This outline item has no page to open."
        }
        return "Jump to page \(pageIndex + 1)"
    }

    private var accessibilityText: String {
        guard let pageIndex = node.pageIndex else {
            return "\(node.label), no page"
        }
        if pageIndex == currentPageIndex {
            return "\(node.label), page \(pageIndex + 1), current page"
        }
        return "\(node.label), page \(pageIndex + 1)"
    }

    /// Re-reads the destination at click time. A missing page does not change the reader.
    private func jump() {
        guard node.pageIndex != nil else { return }
        let live = DocumentOutline.pageIndex(atPath: node.id, in: document)
        guard let pageIndex = live ?? node.pageIndex else { return }
        onJump(pageIndex)
    }
}

/// Adds "Go to Page" only when the outline entry has a page, so other rows have no menu.
private struct OutlineGoToMenu: ViewModifier {
    let enabled: Bool
    let jump: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.contextMenu {
                Button("Go to Page") {
                    jump()
                }
            }
        } else {
            content
        }
    }
}
