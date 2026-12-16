import Foundation
import MarkdownKit

/// What Tab / Shift-Tab should do. Pure; no UI.
public enum IndentOutcome: Equatable, Sendable {
    /// Apply this edit.
    case edit(EditResult)
    /// Consume the key and change nothing (the Mac beeps).
    case refused
    /// Let the text view do its default (a literal tab inside code).
    case notApplicable
}

/// What Tab does on a plain paragraph line. Markdown has no paragraph
/// indent, and four spaces after a blank line IS a code block, so the
/// choice is between making the line a list item and refusing.
public enum PlainLineTabPolicy: Sendable {
    case listItem
    case refuse
}

/// Structure-aware Tab / Shift-Tab. A line scan models CommonMark's list
/// nesting (an item is a child of the nearest earlier item whose content
/// column it reaches), so an indent always moves an item exactly one real
/// level, or is refused. As a last line of defence every edit is checked
/// against the real parser and refused if it would add a code block.
public enum ListIndentation {
    /// The owner's answer to the open question in spec 03: Tab on a plain
    /// line makes it a list item. Switch to `.refuse` for a beep instead.
    public static let plainLinePolicy: PlainLineTabPolicy = .listItem

    public static func indent(
        in text: String, selection: NSRange, policy: PlainLineTabPolicy = plainLinePolicy
    ) -> IndentOutcome {
        run(text, selection, outdent: false, policy: policy)
    }

    public static func outdent(in text: String, selection: NSRange) -> IndentOutcome {
        run(text, selection, outdent: true, policy: plainLinePolicy)
    }

    // MARK: - Line model

    private enum LineKind: Equatable {
        case blank, plain, heading, quote, thematic, fenced, indentedCode, frontmatter, item
    }

    private struct Line {
        var range: NSRange // excludes the newline
        var text: String
        var kind: LineKind
        var ws: Int // UTF-16 length of the leading space/tab run
        var cols: Int // its width in columns (tab = next multiple of 4)
        var contentCol = 0 // item: column where its text starts
        var depth = 0 // item: number of ancestor items
        var parent: Int? // item: line index of the parent item
        var sibling: Int? // item: line index of the previous sibling
        var opener: Int? // fenced: line index of the opening fence
        // From the parser, not the scan:
        var inCode = false // the line overlaps a code block
        var codeStartsHere = false // a code block opens on this line
        var inTable = false // the line overlaps a table
    }

    private struct Open {
        var line: Int
        var content: Int
    }

    private static func leading(_ s: String) -> (ws: Int, cols: Int) {
        var ws = 0
        var cols = 0
        for unit in s.utf16 {
            if unit == 32 {
                cols += 1
            } else if unit == 9 {
                cols = (cols / 4 + 1) * 4
            } else {
                break
            }
            ws += 1
        }
        return (ws, cols)
    }

    private static func isBlank(_ s: String) -> Bool {
        s.allSatisfy { $0 == " " || $0 == "\t" || $0 == "\r" }
    }

    private static func trimmedLeft(_ s: String) -> Substring {
        s.drop(while: { $0 == " " || $0 == "\t" })
    }

    private static func isThematicBreak(_ s: String) -> Bool {
        let t = s.filter { $0 != " " && $0 != "\t" && $0 != "\r" }
        guard t.count >= 3, let c = t.first, c == "-" || c == "*" || c == "_" else { return false }
        return t.allSatisfy { $0 == c }
    }

    private static func isHeading(_ s: String) -> Bool {
        let t = trimmedLeft(s)
        let hashes = t.prefix(while: { $0 == "#" })
        guard (1 ... 6).contains(hashes.count) else { return false }
        let after = t.dropFirst(hashes.count)
        return after.isEmpty || after.first == " " || after.first == "\t" || after.first == "\r"
    }

    private static func isQuote(_ s: String) -> Bool {
        trimmedLeft(s).first == ">"
    }

    private static func openingFence(_ s: String) -> (char: Character, len: Int)? {
        let t = trimmedLeft(s)
        guard let c = t.first, c == "`" || c == "~" else { return nil }
        let run = t.prefix(while: { $0 == c }).count
        return run >= 3 ? (c, run) : nil
    }

    private static func isClosingFence(_ s: String, char: Character, len: Int) -> Bool {
        let t = trimmedLeft(s)
        let run = t.prefix(while: { $0 == char }).count
        guard run >= len else { return false }
        return isBlank(String(t.dropFirst(run)))
    }

    private static func scan(_ text: String) -> [Line] {
        let ns = text as NSString
        var raw: [Line] = []
        var loc = 0
        while true {
            let rest = NSRange(location: loc, length: ns.length - loc)
            let newline = ns.range(of: "\n", options: [], range: rest)
            let end = newline.location == NSNotFound ? ns.length : newline.location
            let range = NSRange(location: loc, length: end - loc)
            let s = ns.substring(with: range)
            let (ws, cols) = leading(s)
            raw.append(Line(range: range, text: s, kind: .plain, ws: ws, cols: cols))
            if newline.location == NSNotFound {
                break
            }
            loc = end + 1
        }

        var start = 0
        let rule = CharacterSet.whitespacesAndNewlines
        if raw[0].text.trimmingCharacters(in: rule) == "---",
           let close = raw.indices.dropFirst().first(where: {
               raw[$0].text.trimmingCharacters(in: rule) == "---"
           }) {
            for k in 0 ... close {
                raw[k].kind = .frontmatter
            }
            start = close + 1
        }

        var stack: [Open] = []
        var fence: (char: Character, len: Int, opener: Int)?
        var prev: LineKind? = start > 0 ? .frontmatter : nil
        for idx in start ..< raw.count {
            if let current = fence {
                raw[idx].kind = .fenced
                raw[idx].opener = current.opener
                if isClosingFence(raw[idx].text, char: current.char, len: current.len) {
                    fence = nil
                }
                prev = .fenced
                continue
            }
            let text = raw[idx].text
            if isBlank(text) {
                raw[idx].kind = .blank
                prev = .blank
                continue
            }
            let cols = raw[idx].cols
            var candidate = LineKind.plain
            var info: MarkdownEditing.ListPrefixInfo?
            var opening: (char: Character, len: Int)?
            if isThematicBreak(text) {
                candidate = .thematic
            } else if isHeading(text) {
                candidate = .heading
            } else if isQuote(text) {
                candidate = .quote
            } else if let o = openingFence(text) {
                candidate = .fenced
                opening = o
            } else if let parsed = MarkdownEditing.parseListPrefix(text) {
                candidate = .item
                info = parsed
            }

            // A plain line straight after paragraph text is a lazy
            // continuation: it does not end the list.
            let isLazy = candidate == .plain && (prev == .plain || prev == .item)
            var popped: Open?
            if !isLazy {
                while let top = stack.last, top.content > cols {
                    popped = stack.removeLast()
                }
            }
            var kind = candidate
            if cols - (stack.last?.content ?? 0) >= 4 {
                let paragraphBefore = prev == .plain || prev == .item || prev == .quote
                kind = paragraphBefore ? .plain : .indentedCode
            }

            if kind == .item, let info {
                raw[idx].kind = .item
                raw[idx].depth = stack.count
                raw[idx].parent = stack.last?.line
                raw[idx].sibling = popped?.line
                let width = info.prefix.hasPrefix("- [") ? 2 : info.prefix.utf16.count
                raw[idx].contentCol = cols + width
                stack.append(Open(line: idx, content: cols + width))
            } else if kind == .fenced, let opening {
                raw[idx].kind = .fenced
                raw[idx].opener = idx
                fence = (opening.char, opening.len, idx)
            } else {
                raw[idx].kind = kind
            }
            prev = raw[idx].kind
        }
        return raw
    }

    private static func lineIndex(containing p: Int, in lines: [Line]) -> Int {
        var lo = 0
        var hi = lines.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lines[mid].range.location <= p {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        return lo
    }

    /// Last line (inclusive) of the item's subtree: its children, their
    /// continuation text and fenced code, and the blank lines between them.
    private static func subtreeEnd(of k: Int, in lines: [Line]) -> Int {
        let item = lines[k]
        var end = k
        var j = k + 1
        while j < lines.count {
            let l = lines[j]
            switch l.kind {
            case .blank:
                break
            case .item:
                if l.depth > item.depth {
                    end = j
                } else {
                    return end
                }
            case .fenced:
                // The opener (or a code line the parser found that the scan
                // did not) must sit inside the item; later lines follow it.
                if l.opener == nil || l.opener == j, l.cols < item.contentCol {
                    return end
                }
                end = j
            default:
                if l.cols >= item.contentCol {
                    end = j
                } else {
                    return end
                }
            }
            j += 1
        }
        return end
    }

    /// Re-decide which lines are code and which are in a table from the
    /// parser's ranges (whole-line overlap: a block's range can start at its
    /// first non-space column). The parser wins over the scan.
    private static func annotate(_ lines: inout [Line], with structure: MarkdownStructure) {
        for k in lines.indices where lines[k].kind != .frontmatter {
            let at = lines[k].range.location
            let end = at + lines[k].range.length + 1
            lines[k].inCode = structure.codeRanges.contains { $0.location < end && NSMaxRange($0) > at }
            lines[k].codeStartsHere = structure.codeRanges.contains { $0.location >= at && $0.location < end }
            lines[k].inTable = structure.tableRanges.contains { $0.location < end && NSMaxRange($0) > at }
            switch lines[k].kind {
            case .item:
                if lines[k].inCode, !lines[k].codeStartsHere {
                    lines[k].kind = .fenced
                    lines[k].opener = nil
                }
            case .fenced, .indentedCode:
                if !lines[k].inCode {
                    lines[k].kind = isBlank(lines[k].text) ? .blank : .plain
                }
            default:
                if lines[k].inCode {
                    if lines[k].kind != .fenced {
                        lines[k].opener = nil
                    }
                    lines[k].kind = .fenced
                }
            }
        }
    }

    private static func isEmptyItem(_ line: Line) -> Bool {
        guard line.kind == .item, let info = MarkdownEditing.parseListPrefix(line.text) else { return false }
        return line.text.dropFirst(info.indent.count + info.prefix.count)
            .trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// An ordered marker's digit run and value ("10." -> (2, 10)).
    private static func orderedNumber(_ line: Line) -> (digits: Int, value: Int)? {
        let rest = (line.text as NSString).substring(from: line.ws)
        let digits = rest.prefix(while: { $0.isASCII && $0.isNumber })
        guard !digits.isEmpty, let value = Int(digits) else { return nil }
        let after = rest.dropFirst(digits.count)
        guard after.first == "." || after.first == ")" else { return nil }
        return (digits.count, value)
    }

    /// A code line's leading whitespace moved by `delta` columns without
    /// touching anything past the container indent: spaces are added in front;
    /// removal takes exactly `-delta` columns off the front or gives nil.
    private static func shiftedCodeLead(_ line: Line, by delta: Int) -> String? {
        let lead = (line.text as NSString).substring(to: line.ws)
        if delta >= 0 {
            return spaces(delta) + lead
        }
        var col = 0
        var consumed = 0
        for ch in lead {
            if col >= -delta {
                break
            }
            col = ch == "\t" ? (col / 4 + 1) * 4 : col + 1
            consumed += 1
        }
        guard col == -delta else { return nil }
        return String(lead.dropFirst(consumed))
    }

    private static func spaces(_ n: Int) -> String {
        String(repeating: " ", count: max(0, n))
    }

    // MARK: - The command

    private static func run(
        _ text: String, _ selection: NSRange, outdent: Bool, policy: PlainLineTabPolicy
    ) -> IndentOutcome {
        let ns = text as NSString
        guard selection.location != NSNotFound, NSMaxRange(selection) <= ns.length else {
            return .notApplicable
        }
        // One parse of the original per key press; the checks reuse it.
        let original = MarkdownStructure.parse(text)
        var lines = scan(text)
        annotate(&lines, with: original)
        var addedItems = 0
        var codeMayChange = false
        let first = lineIndex(containing: selection.location, in: lines)
        let endPos = selection.length > 0 ? NSMaxRange(selection) - 1 : selection.location
        let last = max(first, lineIndex(containing: endPos, in: lines))
        let touched = Array(first ... last)
        var leads: [Int: String] = [:]
        // Extra characters a replaced lead also consumes (an ordered number
        // that is restarted at 1, see below).
        var eat: [Int: Int] = [:]

        let itemLines = touched.filter { lines[$0].kind == .item }
        if !itemLines.isEmpty {
            let touchedSet = Set(touched)
            let top = itemLines.filter { k in
                guard let parent = lines[k].parent else { return true }
                return !touchedSet.contains(parent)
            }
            guard let head = top.first else { return .refused }
            let target: Int
            var newParent: Int?
            if outdent {
                if let parent = lines[head].parent {
                    target = lines[parent].cols
                } else if lines[head].cols > 0 {
                    target = 0
                } else {
                    return .refused
                }
            } else {
                guard let sibling = lines[head].sibling else { return .refused }
                target = lines[sibling].contentCol
                newParent = sibling
            }
            for k in top where lines[k].parent == lines[head].parent {
                let delta = target - lines[k].cols
                if delta == 0 {
                    continue
                }
                for j in k ... subtreeEnd(of: k, in: lines) where !isBlank(lines[j].text) {
                    if j == k || (lines[j].kind != .fenced && lines[j].kind != .indentedCode) {
                        // The item's own line, child items and prose: structure
                        // whitespace, normalised to spaces.
                        leads[j] = spaces(lines[j].cols + delta)
                    } else if let shifted = shiftedCodeLead(lines[j], by: delta) {
                        // Code: whitespace past the container is content, so the
                        // line only gains or loses columns at the very front.
                        leads[j] = shifted
                    } else {
                        return .refused
                    }
                }
            }
            // CommonMark: an ordered item that starts a sub-list straight
            // after a paragraph must be numbered 1, or it is read as text.
            // Restart the number where an item becomes the first child.
            let head0 = lines[head]
            if !outdent, let newParent, let (digits, value) = orderedNumber(head0), value != 1,
               !lines.contains(where: { $0.kind == .item && $0.parent == newParent }) {
                leads[head] = spaces(target) + "1"
                eat[head] = digits
            } else if outdent {
                // The next sibling of an outdented item that has no children
                // of its own becomes its first child (unless it moves too).
                for k in top where lines[k].parent == head0.parent && lines[k].parent != nil {
                    if lines.contains(where: { $0.kind == .item && $0.parent == k }) {
                        continue
                    }
                    var j = subtreeEnd(of: k, in: lines) + 1
                    while j < lines.count, isBlank(lines[j].text) {
                        j += 1
                    }
                    if j < lines.count, lines[j].kind == .item, lines[j].parent == head0.parent,
                       lines[j].cols >= target + (lines[k].contentCol - lines[k].cols),
                       leads[j] == nil, let (digits, value) = orderedNumber(lines[j]), value != 1 {
                        leads[j] = (lines[j].text as NSString).substring(to: lines[j].ws) + "1"
                        eat[j] = digits
                    }
                }
            }
        } else {
            switch lines[first].kind {
            case .frontmatter:
                // A range would be replaced by the two spaces: refuse it.
                if outdent || selection.length > 0 {
                    return .refused
                }
                return verified(
                    EditResult(
                        range: selection, replacement: "  ",
                        selection: NSRange(location: selection.location + 2, length: 0)
                    ),
                    in: ns, original: original, addedItems: 0, itemsMayChange: false, codeMayChange: false
                )
            case .heading, .quote, .thematic:
                return .refused
            case .fenced, .indentedCode:
                if !outdent {
                    return .notApplicable
                }
                codeMayChange = true // Shift-Tab on code edits the code itself
                for k in touched where lines[k].kind == .fenced || lines[k].kind == .indentedCode {
                    let lead = (lines[k].text as NSString).substring(to: lines[k].ws)
                    if lead.hasPrefix("\t") {
                        leads[k] = String(lead.dropFirst())
                    } else {
                        let removable = min(4, lead.prefix(while: { $0 == " " }).count)
                        leads[k] = String(lead.dropFirst(removable))
                    }
                }
            case .plain, .blank, .item:
                // A row of a parsed table is never bulleted or re-indented.
                if touched.contains(where: { lines[$0].inTable }) {
                    return .refused
                }
                if outdent {
                    for k in touched where lines[k].ws > 0
                        && (lines[k].kind == .plain || lines[k].kind == .blank) {
                        leads[k] = spaces(lines[k].cols - min(lines[k].cols, 4))
                    }
                } else {
                    if policy == .refuse {
                        return .refused
                    }
                    let single = first == last
                    for k in touched where lines[k].kind == .plain || (single && lines[k].kind == .blank) {
                        leads[k] = "- "
                        addedItems += 1
                    }
                }
            }
        }

        func oldLength(_ k: Int) -> Int {
            lines[k].ws + (eat[k] ?? 0)
        }
        leads = leads.filter { k, lead in
            lead != (lines[k].text as NSString).substring(to: oldLength(k))
        }
        guard let firstChanged = leads.keys.min(), let lastChanged = leads.keys.max() else {
            return .refused
        }
        let changed = leads.keys.sorted()

        var block = ""
        for k in firstChanged ... lastChanged {
            let l = lines[k]
            let old = leads[k] == nil ? l.ws : oldLength(k)
            block += (leads[k] ?? (l.text as NSString).substring(to: old))
            block += (l.text as NSString).substring(from: old)
            if k < lastChanged {
                block += "\n"
            }
        }
        let editRange = NSRange(
            location: lines[firstChanged].range.location,
            length: NSMaxRange(lines[lastChanged].range) - lines[firstChanged].range.location
        )

        func mapped(_ p: Int, keepLineStart: Bool) -> Int {
            let k = lineIndex(containing: p, in: lines)
            var shift = 0
            for c in changed where c < k {
                shift += (leads[c]?.utf16.count ?? 0) - oldLength(c)
            }
            guard let lead = leads[k] else { return p + shift }
            let off = p - lines[k].range.location
            let newLen = lead.utf16.count
            let newOff: Int = if off == 0, keepLineStart {
                0
            } else if off <= oldLength(k) {
                newLen
            } else {
                off - oldLength(k) + newLen
            }
            return lines[k].range.location + shift + newOff
        }
        let isRange = selection.length > 0
        let start = mapped(selection.location, keepLineStart: isRange)
        let newSelection = if isRange {
            NSRange(
                location: start,
                length: max(0, mapped(NSMaxRange(selection), keepLineStart: true) - start)
            )
        } else {
            NSRange(location: start, length: 0)
        }
        let edit = EditResult(range: editRange, replacement: block, selection: newSelection)

        // Safety net: whatever the line model decided, the parser must agree
        // that nothing but whitespace and list structure changed.
        let itemsMayChange = leads.keys.contains { isEmptyItem(lines[$0]) }
        return verified(
            edit, in: ns, original: original, addedItems: addedItems,
            itemsMayChange: itemsMayChange, codeMayChange: codeMayChange
        )
    }

    /// The edit, or `.refused` unless the parser reads the edited text with
    /// the same code literals (and the same owning items), the same tables,
    /// and the same list items. An empty item may change (a bare `- ` nested
    /// under a paragraph parses as a setext underline), as may code when the
    /// user is dedenting it.
    private static func verified(
        _ edit: EditResult, in ns: NSString, original: MarkdownStructure,
        addedItems: Int, itemsMayChange: Bool, codeMayChange: Bool
    ) -> IndentOutcome {
        let now = MarkdownStructure.parse(ns.replacingCharacters(in: edit.range, with: edit.replacement))
        // Dedenting code may take it out of being code; nothing may become code.
        let countHolds = codeMayChange
            ? now.codeLiterals.count <= original.codeLiterals.count
            : now.codeLiterals.count == original.codeLiterals.count
        guard countHolds else { return .refused }
        if !codeMayChange, now.codeLiterals != original.codeLiterals || now.codeOwners != original.codeOwners {
            return .refused
        }
        guard now.tableCells == original.tableCells, now.tableOwners == original.tableOwners else {
            return .refused
        }
        if !itemsMayChange,
           now.listItems != original.listItems + addedItems || now.checkboxes != original.checkboxes {
            return .refused
        }
        return .edit(edit)
    }
}
