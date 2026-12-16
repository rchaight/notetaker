import Foundation
import MarkdownKit

/// Typing a code fence. An opening ``` alone makes everything below it code
/// until a closing one follows, so the rest of the page changed its font and
/// back while a block was being typed. The third backtick therefore brings
/// its closing line along. Pure; no UI.
public enum FenceTyping {
    /// What a typed backtick at `selection` should do instead of inserting
    /// itself; nil = just insert it.
    ///
    /// - It completes ``` on a line of its own above a blank line (or the end
    ///   of the note): the closing fence goes in below, and the caret stays
    ///   behind the opening one. Above a line of text it does not: that text
    ///   may be what the fence is meant to enclose.
    /// - It completes ``` inside a block, right above the block's closing
    ///   fence: the caret moves behind that fence, so closing a block by hand
    ///   out of habit does not open another one.
    public static func backtick(in text: String, selection: NSRange) -> EditResult? {
        let ns = text as NSString
        guard let line = Line(at: selection, in: ns), line.caretAtEnd, line.isFence(backticks: 2) else { return nil }
        let next = line.next(in: ns)
        if isInCode(line.range, text: text) {
            guard let next, next.isFence(backticks: 3) else { return nil }
            let end = NSMaxRange(next.range)
            return EditResult(
                range: NSRange(location: line.range.location, length: end - line.range.location),
                replacement: next.text,
                selection: NSRange(location: line.range.location + next.range.length, length: 0)
            )
        }
        guard next?.isBlank ?? true else { return nil }
        let insertion = "`\n" + line.indent + "```"
        // Only when it really makes a block here: not in the frontmatter, not
        // where the line continues a paragraph of its own.
        let edited = ns.replacingCharacters(in: selection, with: insertion)
        let opening = NSRange(location: line.range.location, length: line.range.length + 1)
        guard isInCode(opening, text: edited) else { return nil }
        return EditResult(
            range: selection, replacement: insertion,
            selection: NSRange(location: selection.location + 1, length: 0)
        )
    }

    /// Backspace behind the opening fence of an empty block: both fences go,
    /// or the closing one would open a block over everything below it.
    public static func deleteBackward(in text: String, selection: NSRange) -> EditResult? {
        let ns = text as NSString
        guard let line = Line(at: selection, in: ns), line.caretAtEnd, line.isFence(backticks: 3),
              let next = line.next(in: ns), next.isFence(backticks: 3), next.indent == line.indent,
              opensBlock(line.range, text: text)
        else { return nil }
        return EditResult(
            range: NSRange(location: selection.location - 1, length: NSMaxRange(next.range) - selection.location + 1),
            replacement: "",
            selection: NSRange(location: selection.location - 1, length: 0)
        )
    }

    // MARK: - Lines

    private struct Line {
        /// Without the line break.
        let range: NSRange
        let text: String
        let caretAtEnd: Bool

        /// The line a caret is on; nil for a selection.
        init?(at selection: NSRange, in ns: NSString) {
            guard selection.length == 0, selection.location >= 0, selection.location <= ns.length else { return nil }
            var start = 0
            var end = 0
            ns.getLineStart(&start, end: nil, contentsEnd: &end, for: selection)
            range = NSRange(location: start, length: end - start)
            text = ns.substring(with: range)
            caretAtEnd = selection.location == end
        }

        func next(in ns: NSString) -> Line? {
            var end = 0
            ns.getLineStart(nil, end: &end, contentsEnd: nil, for: range)
            guard end > NSMaxRange(range) else { return nil }
            return Line(at: NSRange(location: end, length: 0), in: ns)
        }

        var indent: String {
            String(text.prefix { $0 == " " || $0 == "\t" })
        }

        var isBlank: Bool {
            text.allSatisfy { $0 == " " || $0 == "\t" }
        }

        /// Nothing but this many backticks, after the indent.
        func isFence(backticks: Int) -> Bool {
            let rest = text.dropFirst(indent.count)
            return rest.count == backticks && rest.allSatisfy { $0 == "`" }
        }
    }

    // MARK: - The parse

    private static func codeBlocks(_ text: String) -> [NSRange] {
        MarkdownHighlighter.parse(text).compactMap { item in
            if case .codeBlock = item.kind {
                item.range
            } else {
                nil
            }
        }
    }

    private static func isInCode(_ line: NSRange, text: String) -> Bool {
        codeBlocks(text).contains { NSIntersectionRange($0, line).length > 0 }
    }

    /// Whether a code block starts on `line`.
    private static func opensBlock(_ line: NSRange, text: String) -> Bool {
        codeBlocks(text).contains { NSLocationInRange($0.location, line) }
    }
}
