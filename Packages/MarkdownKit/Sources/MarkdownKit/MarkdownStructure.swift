import Foundation
import Markdown

/// What the parser says a document is made of, for edits that must not
/// change it: code-block literals (as swift-markdown reports them, container
/// indentation removed), table cell text, list item counts, and which list
/// item owns each code block and table. Pure and Linux-portable.
public struct MarkdownStructure: Equatable, Sendable {
    public internal(set) var codeLiterals: [String] = []
    /// Start line (1-based) of the list item that contains each code block;
    /// 0 when it is not inside a list item. Same order as `codeLiterals`.
    public internal(set) var codeOwners: [Int] = []
    public internal(set) var codeRanges: [NSRange] = []
    /// Per table, the text of every cell in reading order.
    public internal(set) var tableCells: [[String]] = []
    public internal(set) var tableOwners: [Int] = []
    public internal(set) var tableRanges: [NSRange] = []
    public internal(set) var listItems = 0
    public internal(set) var checkboxes = 0

    public static func parse(_ text: String) -> MarkdownStructure {
        let document = Document(parsing: text, options: [.parseBlockDirectives])
        var walker = StructureWalker(converter: SourceConverter(text))
        walker.visit(document)
        return walker.result
    }
}

private struct StructureWalker: MarkupWalker {
    let converter: SourceConverter
    var result = MarkdownStructure()

    private func owner(of markup: Markup) -> Int {
        var current = markup.parent
        while let node = current {
            if node is ListItem {
                return node.range?.lowerBound.line ?? 0
            }
            current = node.parent
        }
        return 0
    }

    private func plain(_ markup: Markup) -> String {
        if let text = markup as? Markdown.Text {
            return text.string
        }
        if let code = markup as? InlineCode {
            return code.code
        }
        return markup.children.map { plain($0) }.joined()
    }

    private func collectCells(_ markup: Markup, into cells: inout [String]) {
        if markup is Markdown.Table.Cell {
            cells.append(plain(markup))
            return
        }
        for child in markup.children {
            collectCells(child, into: &cells)
        }
    }

    mutating func visitCodeBlock(_ codeBlock: CodeBlock) {
        result.codeLiterals.append(codeBlock.code)
        result.codeOwners.append(owner(of: codeBlock))
        if let range = codeBlock.range, let ns = converter.nsRange(of: range) {
            result.codeRanges.append(ns)
        }
    }

    mutating func visitListItem(_ listItem: ListItem) {
        result.listItems += 1
        if listItem.checkbox != nil {
            result.checkboxes += 1
        }
        descendInto(listItem)
    }

    mutating func visitTable(_ table: Markdown.Table) {
        var cells: [String] = []
        collectCells(table, into: &cells)
        result.tableCells.append(cells)
        result.tableOwners.append(owner(of: table))
        if let range = table.range, let ns = converter.nsRange(of: range) {
            result.tableRanges.append(ns)
        }
    }
}
