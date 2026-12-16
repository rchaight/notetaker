#if canImport(AppKit)
    import AppKit
#endif
@testable import EditorKit
import Foundation
import MarkdownKit
import SwiftUI
import Testing

/// Spec E03. The parser (`MarkdownStyler`) is the oracle: an indent either
/// refuses or moves the item exactly one real level, never adds a code block.
struct ListIndentationTests {
    // MARK: - Helpers

    private func applied(_ outcome: IndentOutcome, to text: String) -> String? {
        guard case let .edit(edit) = outcome else { return nil }
        return (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
    }

    private func lineStarts(_ text: String) -> [Int] {
        var starts = [0]
        var offset = 0
        for ch in text.utf16 {
            offset += 1
            if ch == 10 {
                starts.append(offset)
            }
        }
        return starts
    }

    private func caret(line: Int, in text: String) -> NSRange {
        NSRange(location: lineStarts(text)[line], length: 0)
    }

    private struct Snapshot {
        var depths: [Int: Int] // line -> list depth, for lines that start a list item
        var listItems: Int
        var checkboxes: Int
        var codeBlocks: Int
    }

    private func snapshot(_ text: String) -> Snapshot {
        let ranges = MarkdownStyler.styleRanges(in: text)
        let items = ranges.filter { $0.kind == .listItem }.map(\.range)
        var checkboxes = 0
        var codeBlocks = 0
        for styled in ranges {
            if case .taskCheckbox = styled.kind {
                checkboxes += 1
            }
            if case .codeBlock = styled.kind {
                codeBlocks += 1
            }
        }
        let starts = lineStarts(text)
        let length = (text as NSString).length
        var depths: [Int: Int] = [:]
        for (line, start) in starts.enumerated() {
            let end = line + 1 < starts.count ? starts[line + 1] : length + 1
            guard let item = items.first(where: { $0.location >= start && $0.location < end }) else { continue }
            let containing = items.filter { $0.location <= item.location && item.location < NSMaxRange($0) }
            depths[line] = containing.count - 1
        }
        return Snapshot(depths: depths, listItems: items.count, checkboxes: checkboxes, codeBlocks: codeBlocks)
    }

    private func normalizingNumbers(_ text: String) -> String {
        text.replacingOccurrences(of: "[0-9]+([.)]) ", with: "N$1 ", options: .regularExpression)
    }

    private static let listFixtures: [String] = [
        "- a\n- b\n- c",
        "1. a\n2. b\n3. c",
        "10. a\n11. b\n12. c",
        "- [ ] a\n- [x] b\n- [ ] c",
        "- a\n  - b\n    - c\n    - d\n  - e\n- f",
        "- a\n    - b\n    - c\n- d",
        "- a\n\t- b\n\t- c\n- d",
        "- a\n\n- b\n\n- c",
        "# Title\n\n- a\n- b\n- c",
        "para\n\n- a\n- b",
        "para\n- a\n- b",
        "- a\n  ```\n  code\n  ```\n- b\n- c",
        "1. a\n   1. b\n   2. c\n2. d",
        "- a\n  - b\n\n  - c\n- d",
    ]

    private static let otherFixtures: [String] = [
        "plain\n\ntext here",
        "# Heading\ntext",
        "> quote\ntext",
        "```\ncode\n```\ntext",
        "---\ntitle: x\n---\nbody",
        "    indented code\n\ntext",
        "text\n---\nmore",
        "| a | b |\n| - | - |\n| 1 | 2 |",
        "",
    ]

    // MARK: - Acceptance 1: the parser oracle (and 4: round trip)

    @Test func indentMovesExactlyOneLevelOrRefuses() {
        for text in Self.listFixtures {
            let before = snapshot(text)
            for (line, depth) in before.depths {
                let outcome = ListIndentation.indent(in: text, selection: caret(line: line, in: text))
                guard let after = applied(outcome, to: text) else {
                    #expect(outcome == .refused, "\(text.debugDescription) line \(line)")
                    continue
                }
                let now = snapshot(after)
                #expect(now.depths[line] == depth + 1, "\(text.debugDescription) line \(line)")
                #expect(now.listItems == before.listItems)
                #expect(now.checkboxes == before.checkboxes)
                #expect(now.codeBlocks <= before.codeBlocks)
                // The subtree moves with it.
                var next = line + 1
                while let old = before.depths[next], old > depth {
                    #expect(now.depths[next] == old + 1, "\(text.debugDescription) subtree line \(next)")
                    next += 1
                }
                // Round trip for space-indented originals.
                if !text.contains("\t") {
                    let back = ListIndentation.outdent(in: after, selection: caret(line: line, in: after))
                    // An ordered item that starts a sub-list restarts at 1, so
                    // compare ignoring the digits.
                    let restored = applied(back, to: after).map(normalizingNumbers)
                    #expect(restored == normalizingNumbers(text), "round trip \(text.debugDescription) line \(line)")
                }
            }
        }
    }

    @Test func outdentMovesExactlyOneLevelOrRefuses() {
        for text in Self.listFixtures {
            let before = snapshot(text)
            for (line, depth) in before.depths {
                let outcome = ListIndentation.outdent(in: text, selection: caret(line: line, in: text))
                guard let after = applied(outcome, to: text) else {
                    #expect(outcome == .refused, "\(text.debugDescription) line \(line)")
                    continue
                }
                let now = snapshot(after)
                #expect(now.depths[line] == depth - 1, "\(text.debugDescription) line \(line)")
                #expect(now.listItems == before.listItems)
                #expect(now.checkboxes == before.checkboxes)
                #expect(now.codeBlocks <= before.codeBlocks)
                var next = line + 1
                while let old = before.depths[next], old > depth {
                    #expect(now.depths[next] == old - 1, "\(text.debugDescription) subtree line \(next)")
                    next += 1
                }
            }
        }
    }

    // MARK: - Acceptance 2: refusals

    @Test func refusals() {
        for (text, line) in [("- a\n- b", 0), ("- only", 0), ("- a\n  - b", 1), ("1. a\n2. b", 0)] {
            #expect(ListIndentation.indent(in: text, selection: caret(line: line, in: text)) == .refused, "\(text)")
        }
        #expect(ListIndentation.outdent(in: "- a\n- b", selection: caret(line: 1, in: "- a\n- b")) == .refused)
        #expect(ListIndentation.outdent(in: "- only", selection: NSRange(location: 3, length: 0)) == .refused)
    }

    // MARK: - Acceptance 3: content column

    @Test func contentColumn() {
        let bullets = "- a\n- b"
        #expect(applied(ListIndentation.indent(in: bullets, selection: caret(line: 1, in: bullets)), to: bullets)
            == "- a\n  - b")
        let ordered = "1. a\n2. b"
        #expect(applied(ListIndentation.indent(in: ordered, selection: caret(line: 1, in: ordered)), to: ordered)
            == "1. a\n   1. b")
        let tens = "10. a\n11. b"
        #expect(applied(ListIndentation.indent(in: tens, selection: caret(line: 1, in: tens)), to: tens)
            == "10. a\n    1. b")
        let nested = "- a\n  - b"
        #expect(ListIndentation.indent(in: nested, selection: caret(line: 1, in: nested)) == .refused)
    }

    // MARK: - Acceptance 4: subtree

    @Test func subtreeMovesTogether() {
        let text = "- a\n- b\n  - c\n  - d\n- e"
        let result = applied(ListIndentation.indent(in: text, selection: caret(line: 1, in: text)), to: text)
        #expect(result == "- a\n  - b\n    - c\n    - d\n- e")
    }

    @Test func siblingsFollowingAnOutdentedItemBecomeItsChildren() {
        let text = "- a\n  - b\n  - c"
        let result = applied(ListIndentation.outdent(in: text, selection: caret(line: 1, in: text)), to: text)
        #expect(result == "- a\n- b\n  - c")
    }

    // MARK: - Acceptance 6: plain lines

    @Test func plainLinesBecomeListItems() {
        for (text, expected) in [("text", "- text"), ("", "- "), ("   text", "- text")] {
            let after = applied(ListIndentation.indent(in: text, selection: NSRange(location: 0, length: 0)), to: text)
            #expect(after == expected)
            let now = snapshot(expected)
            #expect(now.listItems == 1)
            #expect(now.codeBlocks == 0)
        }
    }

    @Test func refusePolicyRefusesPlainLines() {
        #expect(ListIndentation.indent(in: "text", selection: NSRange(location: 0, length: 0), policy: .refuse)
            == .refused)
    }

    @Test func headingsQuotesAndRulesRefuse() {
        for text in ["# Heading", "> quote", "---\n"] {
            #expect(ListIndentation.indent(in: text, selection: NSRange(location: 0, length: 0)) == .refused)
            #expect(ListIndentation.outdent(in: text, selection: NSRange(location: 0, length: 0)) == .refused)
        }
    }

    @Test func fencedCodeKeepsItsLiteralTab() {
        let text = "```\ncode\n```"
        #expect(ListIndentation.indent(in: text, selection: caret(line: 1, in: text)) == .notApplicable)
        let indented = "```\n    code\n```"
        let back = applied(ListIndentation.outdent(in: indented, selection: caret(line: 1, in: indented)), to: indented)
        #expect(back == text)
        #expect(ListIndentation.outdent(in: text, selection: caret(line: 1, in: text)) == .refused)
    }

    @Test func plainShiftTabStripsIndentation() {
        let text = "      text"
        let after = applied(ListIndentation.outdent(in: text, selection: NSRange(location: 8, length: 0)), to: text)
        #expect(after == "  text")
        #expect(ListIndentation.outdent(in: "text", selection: NSRange(location: 2, length: 0)) == .refused)
    }

    @Test func secondTabNestsAPlainLineUnderTheItemAbove() {
        let text = "- a\nb"
        let first = applied(ListIndentation.indent(in: text, selection: caret(line: 1, in: text)), to: text)
        #expect(first == "- a\n- b")
        let second = first.flatMap {
            applied(ListIndentation.indent(in: $0, selection: caret(line: 1, in: $0)), to: $0)
        }
        #expect(second == "- a\n  - b")
    }

    // MARK: - Acceptance 7: never a code block

    @Test func neverAddsACodeBlock() {
        for text in Self.listFixtures + Self.otherFixtures {
            let before = snapshot(text).codeBlocks
            let starts = lineStarts(text)
            let length = (text as NSString).length
            for (line, start) in starts.enumerated() {
                let end = line + 1 < starts.count ? starts[line + 1] - 1 : length
                for position in [start, end] {
                    for outdent in [false, true] {
                        let selection = NSRange(location: position, length: 0)
                        let outcome = outdent
                            ? ListIndentation.outdent(in: text, selection: selection)
                            : ListIndentation.indent(in: text, selection: selection)
                        if let after = applied(outcome, to: text) {
                            #expect(snapshot(after).codeBlocks <= before, "\(text.debugDescription) line \(line)")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Round-1 critique: tables, code whitespace, multi-item restart

    private static let tableFixtures: [String] = [
        "| a | b |\n| --- | --- |\n| 1 | 2 |",
        "a | b\n--- | ---\n1 | 2",
        "prose\n\n| a | b |\n| --- | --- |\n| 1 | 2 |\n\nafter",
    ]

    @Test func tableRowsAreNeverBulletedOrReindented() {
        for text in Self.tableFixtures {
            let starts = lineStarts(text)
            let length = (text as NSString).length
            for (line, start) in starts.enumerated() {
                let end = line + 1 < starts.count ? starts[line + 1] - 1 : length
                let isTableLine = text.split(separator: "\n", omittingEmptySubsequences: false)[line].contains("|")
                    || text.split(separator: "\n", omittingEmptySubsequences: false)[line].contains("---")
                guard isTableLine else { continue }
                for position in [start, end] {
                    let selection = NSRange(location: position, length: 0)
                    #expect(
                        ListIndentation.indent(in: text, selection: selection) == .refused,
                        "tab \(text.debugDescription) line \(line)"
                    )
                    #expect(
                        ListIndentation.outdent(in: text, selection: selection) == .refused,
                        "shift-tab \(text.debugDescription) line \(line)"
                    )
                }
            }
        }
    }

    @Test func aSelectionFromProseIntoATableIsRefusedWhole() {
        let text = Self.tableFixtures[2]
        let selection = NSRange(location: 0, length: (text as NSString).length - 5)
        #expect(ListIndentation.indent(in: text, selection: selection) == .refused)
        #expect(ListIndentation.outdent(in: text, selection: selection) == .refused)
    }

    @Test func tabsInsideCodeInAMovedSubtreeSurvive() throws {
        let fenced = "- a\n- b\n  ```make\n  \tcc x.c\n  ```\n- c"
        let indentedCode = "- a\n- b\n\n      \tcode\n- c"
        for text in [fenced, indentedCode] {
            let moved = try #require(applied(
                ListIndentation.indent(in: text, selection: caret(line: 1, in: text)), to: text
            ))
            #expect(moved.contains("\tcc x.c") || moved.contains("\tcode"), "\(moved.debugDescription)")
            #expect(moved.components(separatedBy: "\t").count == text.components(separatedBy: "\t").count)
            #expect(snapshot(moved).codeBlocks == snapshot(text).codeBlocks)
            let back = applied(ListIndentation.outdent(in: moved, selection: caret(line: 1, in: moved)), to: moved)
            #expect(back == text, "round trip \(text.debugDescription)")
        }
    }

    @Test func outdentRefusesRatherThanSplitATabInCode() {
        // The code line's only indentation is a tab; removing two columns
        // would cut it in half, so the whole move is refused.
        let text = "- a\n  - b\n    ```\n\tcode\n    ```"
        #expect(ListIndentation.outdent(in: text, selection: caret(line: 1, in: text)) == .refused)
    }

    @Test func multiItemOutdentRestartsTheNewFirstChild() throws {
        let text = "1. a\n   1. b\n   2. c\n   3. d"
        let selection = NSRange(location: lineStarts(text)[1], length: 12)
        let after = try #require(applied(ListIndentation.outdent(in: text, selection: selection), to: text))
        #expect(after == "1. a\n1. b\n2. c\n   1. d")
        let now = snapshot(after)
        #expect(now.depths[1] == 0)
        #expect(now.depths[2] == 0)
        #expect(now.depths[3] == 1)
        #expect(now.listItems == 4)
    }

    @Test func multiLineSelectionsNeverAddACodeBlockOrChangeContent() {
        for text in Self.listFixtures + Self.otherFixtures + Self.tableFixtures {
            let before = snapshot(text).codeBlocks
            let starts = lineStarts(text)
            let length = (text as NSString).length
            for from in starts.indices {
                for to in from ..< starts.count {
                    let end = to + 1 < starts.count ? starts[to + 1] - 1 : length
                    let selection = NSRange(location: starts[from], length: end - starts[from])
                    for outdent in [false, true] {
                        let outcome = outdent
                            ? ListIndentation.outdent(in: text, selection: selection)
                            : ListIndentation.indent(in: text, selection: selection)
                        guard let after = applied(outcome, to: text) else { continue }
                        #expect(snapshot(after).codeBlocks <= before, "\(text.debugDescription) \(from)-\(to)")
                        let old = text.components(separatedBy: "\n")
                        let new = after.components(separatedBy: "\n")
                        #expect(old.count == new.count)
                        for (a, b) in zip(old, new) {
                            #expect(contentOnly(a) == contentOnly(b), "\(text.debugDescription) \(from)-\(to)")
                        }
                    }
                }
            }
        }
    }

    /// A line without its leading whitespace, list bullet and ordered number.
    private func contentOnly(_ line: String) -> String {
        normalizingNumbers(line)
            .replacingOccurrences(of: "^[ \\t]*(- )?", with: "", options: .regularExpression)
    }

    // MARK: - Acceptance 8: selection

    @Test func caretStaysOnItsCharacter() throws {
        let text = "- a\n- bcd"
        // Caret between b and c.
        let outcome = ListIndentation.indent(in: text, selection: NSRange(location: 7, length: 0))
        guard case let .edit(edit) = outcome else { Issue.record("expected an edit"); return }
        #expect(edit.selection == NSRange(location: 9, length: 0))
        let after = try #require(applied(outcome, to: text))
        #expect((after as NSString).substring(from: edit.selection.location) == "cd")
    }

    @Test func caretInTheIndentLandsAtTheContent() {
        let text = "- a\n  - b"
        let outcome = ListIndentation.outdent(in: text, selection: NSRange(location: 5, length: 0))
        guard case let .edit(edit) = outcome else { Issue.record("expected an edit"); return }
        #expect(edit.selection == NSRange(location: 4, length: 0))
    }

    @Test func rangeAcrossTwoSiblingsMovesBothUnderThePreviousOne() {
        let text = "- a\n- b\n- c"
        let outcome = ListIndentation.indent(in: text, selection: NSRange(location: 4, length: 7))
        #expect(applied(outcome, to: text) == "- a\n  - b\n  - c")
        guard case let .edit(edit) = outcome else { return }
        #expect(edit.selection == NSRange(location: 4, length: 11))
    }

    @Test func refusedFirstItemLeavesTheWholeRangeUntouched() {
        let text = "- a\n- b"
        #expect(ListIndentation.indent(in: text, selection: NSRange(location: 0, length: 7)) == .refused)
    }

    // MARK: - Acceptance 9

    @Test func applyMatchesListIndentation() {
        let text = "- a\n- b"
        let selection = NSRange(location: 4, length: 0)
        guard case let .edit(expected) = ListIndentation.indent(in: text, selection: selection) else {
            Issue.record("expected an edit")
            return
        }
        #expect(MarkdownEditing.apply(.indent, to: text, selection: selection) == expected)
        let nested = "- a\n  - b"
        guard case let .edit(out) = ListIndentation.outdent(in: nested, selection: selection) else {
            Issue.record("expected an edit")
            return
        }
        #expect(MarkdownEditing.apply(.outdent, to: nested, selection: selection) == out)
    }
}

// MARK: - Acceptance 10: the Mac coordinator

#if canImport(AppKit)
    @MainActor
    struct IndentKeyTests {
        private final class Storage {
            var text = ""
        }

        private func editor(_ text: String) -> (NSTextView, MarkdownEditor.Coordinator) {
            let storage = Storage()
            storage.text = text
            let binding = Binding(get: { storage.text }, set: { storage.text = $0 })
            let coordinator = MarkdownEditor.Coordinator(text: binding, theme: .default)
            let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 480, height: 320))
            textView.delegate = coordinator
            textView.string = text
            return (textView, coordinator)
        }

        @Test func tabOnTheFirstItemChangesNothing() {
            let (textView, coordinator) = editor("- a\n- b")
            textView.setSelectedRange(NSRange(location: 2, length: 0))
            let handled = coordinator.textView(textView, doCommandBy: #selector(NSResponder.insertTab(_:)))
            #expect(handled)
            #expect(textView.string == "- a\n- b")
        }

        @Test func tabNestsTheSecondItem() {
            let (textView, coordinator) = editor("- a\n- b")
            textView.setSelectedRange(NSRange(location: 6, length: 0))
            let handled = coordinator.textView(textView, doCommandBy: #selector(NSResponder.insertTab(_:)))
            #expect(handled)
            #expect(textView.string == "- a\n  - b")
            _ = coordinator.textView(textView, doCommandBy: #selector(NSResponder.insertBacktab(_:)))
            #expect(textView.string == "- a\n- b")
        }
    }
#endif
