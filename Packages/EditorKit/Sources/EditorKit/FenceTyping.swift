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
    /// - It lengthens the opening fence of an empty pair: the closing one
    ///   grows too, or it would no longer close the block.
    public static func backtick(in text: String, selection: NSRange) -> EditResult? {
        let ns = text as NSString
        guard let line = Line(at: selection, in: ns), line.caretAtEnd, line.backticks >= 2 else { return nil }
        let next = line.next(in: ns)
        if line.backticks > 2 {
            guard let next, isEmptyPair(line, next, text: text) else { return nil }
            let rest = NSRange(
                location: selection.location, length: NSMaxRange(next.range) - selection.location
            )
            return EditResult(
                range: rest, replacement: "`" + ns.substring(with: rest) + "`",
                selection: NSRange(location: selection.location + 1, length: 0)
            )
        }
        if let block = codeBlocks(text).first(where: { NSIntersectionRange($0, line.range).length > 0 }) {
            // The line below has to be this block's last one, not code in it.
            guard let next, next.backticks == 3, block.location < line.range.location,
                  NSMaxRange(block) > next.range.location, NSMaxRange(block) <= next.end
            else { return nil }
            let end = NSMaxRange(next.range)
            return EditResult(
                range: NSRange(location: line.range.location, length: end - line.range.location),
                replacement: next.text,
                selection: NSRange(location: line.range.location + next.range.length, length: 0)
            )
        }
        guard next?.isBlank ?? true else { return nil }
        let insertion = "`" + (line.lineBreak.isEmpty ? "\n" : line.lineBreak) + line.indent + "```"
        // Only when it really makes a block here: not in the frontmatter, not
        // where the line continues a paragraph of its own.
        let edited = ns.replacingCharacters(in: selection, with: insertion)
        let opening = NSRange(location: line.range.location, length: line.range.length + 1)
        guard opensBlock(opening, text: edited) else { return nil }
        return EditResult(
            range: selection, replacement: insertion,
            selection: NSRange(location: selection.location + 1, length: 0)
        )
    }

    /// Backspace behind the opening fence of an empty block: both fences go,
    /// or the closing one would open a block over everything below it.
    public static func deleteBackward(in text: String, selection: NSRange) -> EditResult? {
        let ns = text as NSString
        guard let line = Line(at: selection, in: ns), line.caretAtEnd, line.backticks == 3,
              let next = line.next(in: ns), isEmptyPair(line, next, text: text)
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
        /// Empty on the last line.
        let lineBreak: String
        /// Where the next line starts.
        let end: Int
        let caretAtEnd: Bool

        /// The line a caret is on; nil for a selection.
        init?(at selection: NSRange, in ns: NSString) {
            guard selection.length == 0, selection.location >= 0, selection.location <= ns.length else { return nil }
            var start = 0
            var next = 0
            var contentsEnd = 0
            ns.getLineStart(&start, end: &next, contentsEnd: &contentsEnd, for: selection)
            range = NSRange(location: start, length: contentsEnd - start)
            text = ns.substring(with: range)
            lineBreak = ns.substring(with: NSRange(location: contentsEnd, length: next - contentsEnd))
            end = next
            caretAtEnd = selection.location == contentsEnd
        }

        func next(in ns: NSString) -> Line? {
            guard !lineBreak.isEmpty else { return nil }
            return Line(at: NSRange(location: end, length: 0), in: ns)
        }

        var indent: String {
            String(text.prefix { $0 == " " || $0 == "\t" })
        }

        var isBlank: Bool {
            text.allSatisfy { $0 == " " || $0 == "\t" }
        }

        /// How many backticks the line consists of, after the indent; 0 when
        /// there is anything else on it.
        var backticks: Int {
            let rest = text.dropFirst(indent.count)
            return rest.allSatisfy { $0 == "`" } ? rest.count : 0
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

    /// An opening fence with its closing one right below.
    private static func isEmptyPair(_ line: Line, _ next: Line, text: String) -> Bool {
        next.backticks == line.backticks && next.indent == line.indent && opensBlock(line.range, text: text)
    }

    /// Whether a code block starts on `line`.
    private static func opensBlock(_ line: NSRange, text: String) -> Bool {
        codeBlocks(text).contains { NSLocationInRange($0.location, line) }
    }
}
