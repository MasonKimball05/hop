import AppKit
import HopCore
import SwiftUI

/// Claude's answer laid out: headings, lists, code blocks, quotes and math, with
/// SwiftUI's inline Markdown (bold, italics, code, links) inside each block.
struct MarkdownView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(Markdown.blocks(text).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func view(for block: Markdown.Block) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(inline(text))
                .font(.system(size: level <= 1 ? 16 : level == 2 ? 15 : 13, weight: .semibold))
                .padding(.top, 4)
        case .paragraph(let text):
            Text(inline(text))
        case .list(let items):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(item.marker)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 14, alignment: .trailing)
                        Text(inline(item.text))
                    }
                    .padding(.leading, CGFloat(item.depth) * 16)
                }
            }
        case .code(let language, let code):
            CodeBlock(language: language, code: code)
        case .quote(let text):
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1).fill(.tertiary).frame(width: 3)
                Text(inline(text)).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .math(let math):
            Text(math)
                .font(.system(size: 15, design: .serif))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 2)
        case .rule:
            Divider()
        case .table(let header, let alignments, let rows):
            TableBlock(header: header.map(inline), alignments: alignments, rows: rows.map { $0.map(inline) })
        }
    }

    /// Inline math to Unicode, then SwiftUI's inline Markdown.
    private func inline(_ text: String) -> AttributedString {
        let prepared = Markdown.inlineMath(text)
        return (try? AttributedString(markdown: prepared, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(prepared)
    }
}

/// A table that fits its columns to the window, and scrolls sideways when it can't.
private struct TableBlock: View {
    let header: [AttributedString]
    let alignments: [Markdown.Alignment]
    let rows: [[AttributedString]]
    @State private var width: CGFloat = 360

    var body: some View {
        ScrollView(.horizontal) {
            TableLayout(least: leastWidths, available: width) {
                ForEach(Array(header.enumerated()), id: \.offset) { column, text in
                    cell(text, column).fontWeight(.semibold).background(.quaternary.opacity(0.5))
                }
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    ForEach(Array(row.enumerated()), id: \.offset) { column, text in
                        cell(text, column).overlay(alignment: .top) { Rectangle().fill(.primary.opacity(0.08)).frame(height: 1) }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.12), lineWidth: 1))
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    /// Each column's longest word, so words aren't broken across lines; only something
    /// very long, like a web address, is.
    private var leastWidths: [CGFloat] {
        let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        return header.indices.map { column in
            let words = ([header] + rows).flatMap { String($0[column].characters).split(whereSeparator: \.isWhitespace) }
            let longest = words.map { (String($0) as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
            return min(max(longest.rounded(.up) + 2 * Self.padding + 2, 64), 180)
        }
    }

    private static let padding: CGFloat = 9

    private func cell(_ text: AttributedString, _ column: Int) -> some View {
        let (alignment, lines): (Alignment, TextAlignment) = switch alignments[column] {
        case .leading: (.topLeading, .leading)
        case .center: (.top, .center)
        case .trailing: (.topTrailing, .trailing)
        }
        return Text(text)
            .font(.system(size: 12))
            .multilineTextAlignment(lines)
            .padding(.horizontal, Self.padding)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
    }
}

/// Lays cells out in rows, each column as wide as `Markdown.columnWidths`
/// says and each row as tall as its tallest cell.
private struct TableLayout: Layout {
    /// The narrowest each column may get.
    let least: [CGFloat]
    let available: CGFloat
    private var columns: Int { least.count }

    private func measure(_ cells: Subviews) -> (widths: [CGFloat], heights: [CGFloat]) {
        var natural = Array(repeating: 0.0, count: columns)
        for (index, cell) in cells.enumerated() {
            // Rounded up, so text that just fits doesn't wrap.
            natural[index % columns] = max(natural[index % columns], cell.sizeThatFits(.unspecified).width.rounded(.up))
        }
        let widths = Markdown.columnWidths(natural, available: available, least: least.map { Double($0) }).map { CGFloat($0) }
        var heights = Array(repeating: CGFloat(0), count: (cells.count + columns - 1) / columns)
        for (index, cell) in cells.enumerated() {
            let height = cell.sizeThatFits(ProposedViewSize(width: widths[index % columns], height: nil)).height
            heights[index / columns] = max(heights[index / columns], height)
        }
        return (widths, heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let (widths, heights) = measure(subviews)
        return CGSize(width: widths.reduce(0, +), height: heights.reduce(0, +))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (widths, heights) = measure(subviews)
        var y = bounds.minY
        for (row, height) in heights.enumerated() {
            var x = bounds.minX
            for (column, width) in widths.enumerated() {
                let index = row * columns + column
                guard index < subviews.count else { return }
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: width, height: height))
                x += width
            }
            y += height
        }
    }
}

private struct CodeBlock: View {
    let language: String?
    let code: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language ?? "code").font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(code, forType: .string)
                    copied = true
                }
                .labelStyle(.titleAndIcon)
                .buttonStyle(.borderless)
                .font(.system(size: 11))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            Divider()
            ScrollView(.horizontal) {
                Text(code)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(10)
            }
        }
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}
