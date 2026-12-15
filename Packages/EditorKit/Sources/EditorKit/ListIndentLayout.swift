import Foundation
import MarkdownKit

#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

/// One list line's place in the parsed structure. Platform-neutral.
struct ListLine: Equatable {
    /// The line, including its newline.
    let paragraph: NSRange
    /// 0 = top level: the `.listItem` ranges enclosing the line, minus one.
    let depth: Int
    /// The literal leading whitespace (spaces and tabs).
    let leading: NSRange
    /// Marker through the whitespace before the content; for a task, through
    /// the whitespace after `[ ]`. Empty, at the end of `leading`, on a
    /// continuation line.
    let prefix: NSRange
    /// False = a continuation line inside an item.
    let isMarkerLine: Bool
    /// The owning item's marker line: its `leading` and `prefix`, the same as
    /// this line's own on a marker line. A continuation line hangs under that
    /// line's content.
    let itemLeading: NSRange
    let itemPrefix: NSRange
}

/// List indentation from the parse (spec editor-modes/05). Depth comes from
/// the `.listItem` ranges, never from counting spaces, so 2-space, 4-space and
/// tab nesting of one structure look the same in Live; widths are measured with
/// the fonts the attribute pass assigns, so a wrapped line hangs under the
/// item's text whatever the marker. Attribute-only: the result is a paragraph
/// style, the characters never change.
enum ListIndentLayout {
    /// Every list line of `text`, from the parse. Skips lines inside
    /// `.codeBlock`, `.table` and `.blockQuote` ranges and inside the
    /// frontmatter block. With `window`, only the lines whose paragraph
    /// touches it (the structure is still read from the whole parse).
    static func lines(in text: String, styled: [StyledRange], within window: NSRange? = nil) -> [ListLine] {
        let ns = text as NSString
        let length = ns.length
        var items: [NSRange] = []
        var tasks = Set<NSRange>()
        var excluded: [NSRange] = []
        for item in styled where item.range.location >= 0 && NSMaxRange(item.range) <= length {
            switch item.kind {
            case .listItem: items.append(item.range)
            case .taskCheckbox: tasks.insert(item.range)
            case .codeBlock, .table, .blockQuote: excluded.append(item.range)
            default: break
            }
        }
        guard !items.isEmpty else { return [] }
        if let frontmatter = FrontmatterStyling.blockRange(in: text) {
            excluded.append(frontmatter)
        }
        items.sort { $0.location < $1.location }
        let blocked = merged(excluded)

        let start = window.map {
            ns.paragraphRange(for: NSRange(location: min(max($0.location, 0), length), length: 0)).location
        } ?? 0
        let end = window.map { min(NSMaxRange($0), length) } ?? length
        var nextItem = 0
        var nextBlock = 0
        // The items enclosing the current line, outermost first: list items
        // nest, so the last one is the innermost.
        var open: [NSRange] = []
        var result: [ListLine] = []
        var location = start
        while location < length {
            let paragraph = ns.paragraphRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(paragraph)
            if paragraph.location > start, paragraph.location >= end {
                break
            }
            let contentEnd = Self.contentEnd(of: paragraph, in: ns)
            let first = Self.skipBlanks(from: paragraph.location, to: contentEnd, in: ns)
            guard first < contentEnd else { continue }
            while nextItem < items.count, items[nextItem].location < contentEnd {
                open.append(items[nextItem])
                nextItem += 1
            }
            open.removeAll { NSMaxRange($0) <= first }
            guard let innermost = open.last else { continue }
            while nextBlock < blocked.count, NSMaxRange(blocked[nextBlock]) <= first {
                nextBlock += 1
            }
            if nextBlock < blocked.count, blocked[nextBlock].location < contentEnd {
                continue
            }
            guard let head = Self.head(of: innermost, isTask: tasks.contains(innermost), in: ns)
            else { continue }
            let leading = NSRange(location: paragraph.location, length: first - paragraph.location)
            let isMarkerLine = innermost.location >= first
            result.append(ListLine(
                paragraph: paragraph,
                depth: open.count - 1,
                leading: leading,
                prefix: isMarkerLine ? head.prefix : NSRange(location: first, length: 0),
                isMarkerLine: isMarkerLine,
                itemLeading: head.leading,
                itemPrefix: head.prefix
            ))
        }
        return result
    }

    /// The paragraph style for one line. `live` = glyph substitution and
    /// amplified nesting.
    static func paragraphStyle(
        for line: ListLine, in text: String, theme: MarkdownTheme, live: Bool
    ) -> NSParagraphStyle {
        var metrics = Metrics(text: text, theme: theme, live: live)
        return metrics.paragraphStyle(for: line)
    }

    // MARK: - Parse helpers

    /// The marker line of the item starting at `item.location`: its leading
    /// whitespace and its prefix (marker, whitespace, task token, whitespace).
    /// Nil when no list marker sits there.
    private static func head(
        of item: NSRange, isTask: Bool, in ns: NSString
    ) -> (leading: NSRange, prefix: NSRange)? {
        let paragraph = ns.paragraphRange(for: NSRange(location: item.location, length: 0))
        let limit = contentEnd(of: paragraph, in: ns)
        let first = skipBlanks(from: paragraph.location, to: limit, in: ns)
        guard item.location >= first, item.location < limit else { return nil }
        var index = item.location
        let character = ns.character(at: index)
        if character == 0x2D || character == 0x2A || character == 0x2B { // - * +
            index += 1
        } else {
            var digits = 0
            while index < limit, digits < 10, isDigit(ns.character(at: index)) {
                index += 1
                digits += 1
            }
            guard digits > 0, digits < 10, index < limit,
                  ns.character(at: index) == 0x2E || ns.character(at: index) == 0x29 // . )
            else { return nil }
            index += 1
        }
        index = skipBlanks(from: index, to: limit, in: ns)
        if isTask, index + 3 <= limit, ns.character(at: index) == 0x5B, ns.character(at: index + 2) == 0x5D {
            index = skipBlanks(from: index + 3, to: limit, in: ns)
        }
        return (
            NSRange(location: paragraph.location, length: first - paragraph.location),
            NSRange(location: first, length: index - first)
        )
    }

    /// The end of the paragraph's text, before its line terminator.
    private static func contentEnd(of paragraph: NSRange, in ns: NSString) -> Int {
        var end = NSMaxRange(paragraph)
        while end > paragraph.location {
            let character = ns.character(at: end - 1)
            guard character == 0x0A || character == 0x0D || character == 0x2028 || character == 0x2029
            else { break }
            end -= 1
        }
        return end
    }

    private static func skipBlanks(from start: Int, to limit: Int, in ns: NSString) -> Int {
        var index = start
        while index < limit, ns.character(at: index) == 0x20 || ns.character(at: index) == 0x09 {
            index += 1
        }
        return index
    }

    private static func isDigit(_ character: unichar) -> Bool {
        character >= 0x30 && character <= 0x39
    }

    /// Sorted, disjoint union of `ranges`.
    private static func merged(_ ranges: [NSRange]) -> [NSRange] {
        var result: [NSRange] = []
        for range in ranges.sorted(by: { $0.location < $1.location }) where range.length > 0 {
            if let last = result.last, range.location <= NSMaxRange(last) {
                result[result.count - 1] = NSUnionRange(last, range)
            } else {
                result.append(range)
            }
        }
        return result
    }

    // MARK: - Measuring

    /// Measures prefixes with the attribute pass's fonts and turns lines into
    /// paragraph styles. One value per pass: widths are memoised for that pass
    /// only (a note repeats the same few prefixes), nothing outlives it.
    struct Metrics {
        let theme: MarkdownTheme
        let live: Bool
        /// Live's indent per nesting level.
        let step: CGFloat
        private let ns: NSString
        private let baseFont: PlatformFont
        private let sentinelWidth: CGFloat
        private var memo: [String: Widths] = [:]

        struct Widths {
            /// Width of the leading whitespace.
            let leading: CGFloat
            /// Width of the leading whitespace plus the displayed prefix: the
            /// content's x when the line has no first-line indent.
            let total: CGFloat
            /// The whitespace holds a tab, which only lands predictably on
            /// explicit tab stops (Live) and with no first-line indent.
            let tabbed: Bool
        }

        init(text: String, theme: MarkdownTheme, live: Bool) {
            self.theme = theme
            self.live = live
            step = theme.listLevelIndent
            ns = text as NSString
            baseFont = theme.baseFont
            sentinelWidth = NSAttributedString(string: "x", attributes: [.font: theme.baseFont]).size().width
        }

        mutating func paragraphStyle(for line: ListLine) -> NSParagraphStyle {
            let style = NSMutableParagraphStyle()
            let own = widths(leading: line.leading, prefix: line.prefix)
            guard live else {
                // Source: the literal characters place the first line; only
                // wrapped lines move, to hang under the item's text.
                style.firstLineHeadIndent = 0
                style.headIndent = own.total
                return style
            }
            if own.tabbed {
                style.tabStops = []
                style.defaultTabInterval = step
            }
            if line.isMarkerLine {
                let first = markerIndent(depth: line.depth, widths: own)
                style.firstLineHeadIndent = first
                style.headIndent = first + own.total
            } else {
                let item = widths(leading: line.itemLeading, prefix: line.itemPrefix)
                let contentX = markerIndent(depth: line.depth, widths: item) + item.total
                style.firstLineHeadIndent = own.tabbed ? 0 : max(0, contentX - own.leading)
                style.headIndent = max(contentX, own.leading)
            }
            return style
        }

        /// Live: the first-line indent that puts the marker at
        /// `depth × step` however the file is indented.
        private func markerIndent(depth: Int, widths: Widths) -> CGFloat {
            widths.tabbed ? 0 : max(0, CGFloat(depth) * step - widths.leading)
        }

        private mutating func widths(leading: NSRange, prefix: NSRange) -> Widths {
            let span = NSUnionRange(leading, prefix)
            let source = ns.substring(with: span)
            let key = "\(leading.length)|" + source
            if let known = memo[key] {
                return known
            }
            let tabbed = source.contains("\t")
            var tabStyle: NSParagraphStyle?
            if tabbed, live {
                let style = NSMutableParagraphStyle()
                style.tabStops = []
                style.defaultTabInterval = step
                tabStyle = style
            }
            let displayed = displayedPrefix(source, prefixStart: leading.length)
            let result = Widths(
                leading: width(of: displayed.attributedSubstring(
                    from: NSRange(location: 0, length: leading.length)
                ), style: tabStyle),
                total: width(of: displayed, style: tabStyle),
                tabbed: tabbed
            )
            memo[key] = result
            return result
        }

        /// The leading whitespace and prefix as drawn: body font, the checkbox
        /// token's font on `[ ]`, and in Live the same glyph swap the text
        /// view's paragraph substitution makes.
        private func displayedPrefix(_ source: String, prefixStart: Int) -> NSAttributedString {
            let attributed = NSMutableAttributedString(string: source, attributes: [.font: baseFont])
            let text = source as NSString
            let bracket = text.range(
                of: "[", range: NSRange(location: prefixStart, length: text.length - prefixStart)
            )
            if bracket.location != NSNotFound, bracket.location + 3 <= text.length,
               text.character(at: bracket.location + 2) == 0x5D { // ]
                let checked = text.character(at: bracket.location + 1) != 0x20
                attributed.addAttributes(
                    live ? theme.checkboxTokenAttributes(checked: checked)
                        : theme.sourceCheckboxTokenAttributes(checked: checked),
                    range: NSRange(location: bracket.location, length: 3)
                )
            }
            guard live else { return attributed }
            return ListGlyphSubstitution.substituted(paragraph: attributed) ?? attributed
        }

        /// Advance width, trailing whitespace included: measured against a
        /// sentinel so a trailing space is never trimmed from the run.
        private func width(of string: NSAttributedString, style: NSParagraphStyle?) -> CGFloat {
            guard string.length > 0 else { return 0 }
            let probe = NSMutableAttributedString(attributedString: string)
            probe.append(NSAttributedString(string: "x", attributes: [.font: baseFont]))
            if let style {
                probe.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: probe.length))
            }
            return max(0, probe.size().width - sentinelWidth)
        }
    }
}
