@testable import EditorKit
import Foundation
import MarkdownKit
import Testing

#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

/// List indentation from the parse (spec editor-modes/05): depth from the
/// structure, wrapped lines hanging under the item's text, Source adding no
/// first-line indent. @MainActor like every suite that enumerates font
/// attributes (see RevealScopeTests).
@Suite(.serialized) @MainActor struct ListIndentLayoutTests {
    private let theme = MarkdownTheme.default

    private func lines(_ text: String) -> [ListLine] {
        ListIndentLayout.lines(in: text, styled: MarkdownStyler.styleRanges(in: text))
    }

    private func highlighted(_ text: String, live: Bool, theme: MarkdownTheme = .default) -> NSTextStorage {
        let storage = NSTextStorage(string: text)
        let end = NSRange(location: (text as NSString).length, length: 0)
        MarkdownHighlighter.highlight(
            storage, theme: theme, reveal: live ? RevealScope.at(end, in: text) : nil
        )
        return storage
    }

    private func style(at offset: Int, in storage: NSTextStorage) -> NSParagraphStyle {
        storage.attribute(.paragraphStyle, at: offset, effectiveRange: nil) as? NSParagraphStyle
            ?? NSParagraphStyle.default
    }

    /// Drawn width of a run, trailing whitespace included (a sentinel follows
    /// it), with any paragraph style stripped so no indent is counted.
    private func width(_ string: NSAttributedString) -> CGFloat {
        guard string.length > 0 else { return 0 }
        let sentinel = NSAttributedString(string: "|", attributes: [.font: theme.baseFont])
        let probe = NSMutableAttributedString(attributedString: string)
        probe.removeAttribute(.paragraphStyle, range: NSRange(location: 0, length: probe.length))
        probe.append(sentinel)
        return probe.size().width - sentinel.size().width
    }

    private static let markerHead = try? NSRegularExpression(
        pattern: #"^[ \t]*(?:(?:[-*+]|[0-9]+[.)])[ \t]+(?:\[[ xX]\][ \t]+)?)?"#
    )

    /// Where the line at `offset` draws its first content character, computed
    /// independently of `ListIndentLayout`: the line's first-line indent plus
    /// the drawn width of everything before the content, with the storage's
    /// own attributes, glyph-swapped as the Live text view swaps it.
    private func contentX(lineAt offset: Int, in storage: NSTextStorage, live: Bool) -> CGFloat {
        let ns = storage.string as NSString
        let line = ns.lineRange(for: NSRange(location: offset, length: 0))
        let head = Self.markerHead?.firstMatch(in: storage.string, range: line)?.range
            ?? NSRange(location: line.location, length: 0)
        let drawn = storage.attributedSubstring(from: head)
        let displayed = live ? ListGlyphSubstitution.substituted(paragraph: drawn) ?? drawn : drawn
        return style(at: offset, in: storage).firstLineHeadIndent + width(displayed)
    }

    // MARK: 1 — structure, not spaces

    private let nestings = [
        "- a\n  - b\n    - c\n",
        "- a\n    - b\n        - c\n",
        "- a\n\t- b\n\t\t- c\n",
    ]

    @Test func depthComesFromTheStructureNotTheSpaces() {
        for text in nestings {
            let found = lines(text)
            #expect(found.map(\.depth) == [0, 1, 2], "\(text.debugDescription)")
            #expect(found.map(\.isMarkerLine) == [true, true, true])
        }
    }

    @Test func aChildUnderAnOrderedItemIsOneLevelDeep() {
        let found = lines("1. a\n   - b\n")
        #expect(found.map(\.depth) == [0, 1])
    }

    @Test func prefixRunsThroughTheTaskToken() {
        // The blank line matters: "10." cannot interrupt a paragraph (CommonMark).
        let text = "- [ ] task\n\n  10. ten\n"
        let ns = text as NSString
        let found = lines(text)
        #expect(found.count == 2)
        #expect(found.first.map { ns.substring(with: $0.prefix) } == "- [ ] ")
        #expect(found.last.map { ns.substring(with: $0.leading) } == "  ")
        #expect(found.last.map { ns.substring(with: $0.prefix) } == "10. ")
    }

    // MARK: 2 — code blocks and tables are skipped

    @Test func codeBlockLinesAreNeverListLines() {
        let text = "- item\n\n  ```\n  - not a list\n  ```\n\n```\n  - not a list either\n```\n"
        let ns = text as NSString
        let found = lines(text)
        #expect(found.map { ns.substring(with: $0.paragraph) } == ["- item\n"])
        for live in [false, true] {
            let storage = highlighted(text, live: live)
            for needle in ["- not a list\n", "- not a list either"] {
                let paragraph = style(at: ns.range(of: needle).location, in: storage)
                #expect(paragraph.headIndent == 0 && paragraph.firstLineHeadIndent == 0, "live: \(live)")
            }
        }
    }

    @Test func tableRowsAreNeverListLines() {
        let topLevel = "| - | b |\n| --- | --- |\n| - x | y |\n"
        #expect(lines(topLevel).isEmpty)
        let nested = "- item\n\n  | - | b |\n  | --- | --- |\n  | - x | y |\n"
        let ns = nested as NSString
        #expect(lines(nested).map { ns.substring(with: $0.paragraph) } == ["- item\n"])
        for live in [false, true] {
            let storage = highlighted(nested, live: live)
            let paragraph = style(at: ns.range(of: "| - x").location, in: storage)
            #expect(paragraph.headIndent == 0 && paragraph.firstLineHeadIndent == 0, "live: \(live)")
        }
    }

    @Test func frontmatterLinesAreNeverListLines() {
        let text = "---\ntags:\n  - work\n---\n- item\n"
        let ns = text as NSString
        #expect(lines(text).map { ns.substring(with: $0.paragraph) } == ["- item\n"])
    }

    // MARK: 3, 4 — the hanging indent is the measured prefix, top level too

    private let samples = ["- item", "* item", "10. item", "- [ ] task", "- [x] task"]

    @Test func hangingIndentEqualsTheMeasuredPrefix() {
        for sample in samples {
            for depth in [0, 1] {
                let line = (depth == 0 ? "" : "  ") + sample + " that is long enough to wrap\n"
                let text = (depth == 0 ? "" : "- parent\n\n") + line
                let ns = text as NSString
                let at = ns.range(of: sample).location
                let found = lines(text).first { NSLocationInRange(at, $0.paragraph) }
                #expect(found?.depth == depth, "\(sample) at depth \(depth)")
                #expect(found?.isMarkerLine == true)
                for live in [false, true] {
                    let storage = highlighted(text, live: live)
                    let hang = style(at: at, in: storage).headIndent
                    let expected = contentX(lineAt: at, in: storage, live: live)
                    #expect(abs(hang - expected) < 0.5, "\(sample) depth \(depth) live \(live): \(hang) vs \(expected)")
                    // 4: a top-level item hangs too.
                    #expect(hang > 0, "\(sample) depth \(depth) live \(live)")
                }
            }
        }
    }

    @Test func thePureStyleMatchesWhatTheHighlighterWrites() {
        let text = "- a\n    - [ ] b\n"
        for live in [false, true] {
            let storage = highlighted(text, live: live)
            for line in lines(text) {
                let pure = ListIndentLayout.paragraphStyle(for: line, in: text, theme: theme, live: live)
                let written = style(at: line.paragraph.location, in: storage)
                #expect(abs(pure.headIndent - written.headIndent) < 0.01)
                #expect(abs(pure.firstLineHeadIndent - written.firstLineHeadIndent) < 0.01)
            }
        }
    }

    // MARK: 5 — Live draws nesting once

    @Test func liveMarkerSitsAtDepthTimesTheLevelIndent() {
        let step = theme.listLevelIndent
        #expect(step > 0)
        for text in nestings {
            let ns = text as NSString
            let storage = highlighted(text, live: true)
            for line in lines(text) {
                let paragraph = style(at: line.paragraph.location, in: storage)
                let leading = ns.substring(with: line.leading)
                let leadingWidth = leading.allSatisfy { $0 == "\t" } && !leading.isEmpty
                    ? CGFloat(leading.count) * step
                    : width(storage.attributedSubstring(from: line.leading))
                let markerX = paragraph.firstLineHeadIndent + leadingWidth
                #expect(
                    abs(markerX - CGFloat(line.depth) * step) < 0.5,
                    "\(text.debugDescription) depth \(line.depth): marker at \(markerX)"
                )
            }
        }
    }

    @Test func tabNestedLinesGetLevelTabStopsInLive() {
        let text = nestings[2]
        let storage = highlighted(text, live: true)
        let tabbed = lines(text).filter { $0.leading.length > 0 }
        #expect(tabbed.count == 2)
        for line in tabbed {
            let paragraph = style(at: line.paragraph.location, in: storage)
            #expect(paragraph.tabStops.isEmpty)
            #expect(paragraph.defaultTabInterval == theme.listLevelIndent)
            #expect(paragraph.firstLineHeadIndent == 0)
        }
    }

    @Test func levelIndentScalesWithTheTextSize() {
        let base = theme.customized(baseFontSize: EditorFontPreferences.defaultSize, fontDesign: "system")
        let doubled = theme.customized(baseFontSize: EditorFontPreferences.defaultSize * 2, fontDesign: "system")
        #expect(base.listLevelIndent == 22)
        #expect(doubled.listLevelIndent == 44)
    }

    // MARK: 6 — Source adds no first-line indent

    @Test func sourceAddsNoFirstLineIndentAndKeepsTabStops() {
        let text = nestings.joined(separator: "\nbreak\n\n") + "\n- item\n  continued\n"
        let storage = highlighted(text, live: false)
        let found = lines(text)
        #expect(!found.isEmpty)
        for line in found {
            #expect(style(at: line.paragraph.location, in: storage).firstLineHeadIndent == 0)
        }
        storage.enumerateAttribute(
            .paragraphStyle, in: NSRange(location: 0, length: storage.length)
        ) { value, _, _ in
            guard let paragraph = value as? NSParagraphStyle else { return }
            #expect(paragraph.defaultTabInterval == NSParagraphStyle.default.defaultTabInterval)
            #expect(paragraph.tabStops == NSParagraphStyle.default.tabStops)
        }
    }

    // MARK: 7 — continuation lines

    @Test func continuationLineStartsUnderTheItemText() {
        let mono = theme.customized(baseFontSize: theme.baseFontSize, fontDesign: "mono")
        let cases: [(text: String, live: Bool, theme: MarkdownTheme)] = [
            ("- item text\n  continued here\n", true, theme),
            ("- item text\ncontinued here\n", true, theme),
            ("- parent\n    - [ ] item text\n      continued here\n", true, theme),
            // Source draws the literal characters: with one monospaced font
            // (the Source default) "  " is exactly as wide as "- ".
            ("- item text\n  continued here\n", false, mono),
        ]
        for (text, live, theme) in cases {
            let ns = text as NSString
            let storage = highlighted(text, live: live, theme: theme)
            let item = ns.range(of: "item text").location
            let continued = ns.range(of: "continued here").location
            let continuation = lines(text).first { NSLocationInRange(continued, $0.paragraph) }
            #expect(continuation?.isMarkerLine == false, "\(text.debugDescription)")
            let itemX = contentX(lineAt: item, in: storage, live: live)
            let continuedX = contentX(lineAt: continued, in: storage, live: live)
            #expect(abs(itemX - continuedX) < 0.5, "\(text.debugDescription) live \(live): \(itemX) vs \(continuedX)")
            #expect(abs(style(at: continued, in: storage).headIndent - continuedX) < 0.5)
        }
    }
}

#if canImport(AppKit)
    import SwiftUI

    /// 8 — the layout side, through a live TextKit 2 NSTextView and the real
    /// coordinator (pattern: StableBlockLayoutTests): the second line of a
    /// wrapped item starts under the first line's text.
    @Suite(.serialized) @MainActor struct ListIndentLayoutWrapTests {
        private final class Box {
            var text = ""
        }

        private let note = """
        - [ ] a long task that certainly wraps across more than one line in this narrow view

        10. an ordered item that also wraps across more than one line in this narrow view

        - parent
          - a nested bullet that wraps across more than one line in this narrow view

        tail
        """

        private func editor(_ text: String) -> (MarkdownTextView, MarkdownEditor.Coordinator) {
            let box = Box()
            box.text = text
            let binding = Binding(get: { box.text }, set: { box.text = $0 })
            let coordinator = MarkdownEditor.Coordinator(text: binding, theme: .default)
            let textView = MarkdownTextView.makeTextKit2()
            textView.frame = NSRect(x: 0, y: 0, width: 240, height: 640)
            textView.textContainer?.size = NSSize(width: 240, height: CGFloat.greatestFiniteMagnitude)
            textView.textContainerInset = .zero
            textView.delegate = coordinator
            textView.textContentStorage?.delegate = coordinator
            textView.textLayoutManager?.delegate = coordinator
            textView.string = text
            let tail = (text as NSString).range(of: "tail").location
            textView.setSelectedRange(NSRange(location: tail, length: 0))
            coordinator.restyle(textView)
            return (textView, coordinator)
        }

        /// The x of the character at `offset`, in text-container coordinates.
        private func x(of offset: Int, in textView: NSTextView) -> CGFloat? {
            guard let layout = textView.textLayoutManager,
                  let content = layout.textContentManager,
                  let start = content.location(content.documentRange.location, offsetBy: offset),
                  let end = content.location(start, offsetBy: 1),
                  let range = NSTextRange(location: start, end: end)
            else { return nil }
            layout.ensureLayout(for: content.documentRange)
            var found: CGFloat?
            layout.enumerateTextSegments(in: range, type: .standard, options: []) { _, frame, _, _ in
                found = frame.minX
                return false
            }
            return found
        }

        /// The offset of the first character on the second line fragment of
        /// the paragraph holding `offset`.
        private func secondLineStart(of offset: Int, in textView: NSTextView) -> Int? {
            guard let layout = textView.textLayoutManager,
                  let content = layout.textContentManager,
                  let location = content.location(content.documentRange.location, offsetBy: offset)
            else { return nil }
            layout.ensureLayout(for: content.documentRange)
            guard let fragment = layout.textLayoutFragment(for: location),
                  fragment.textLineFragments.count >= 2
            else { return nil }
            let paragraphStart = content.offset(
                from: content.documentRange.location, to: fragment.rangeInElement.location
            )
            return paragraphStart + fragment.textLineFragments[1].characterRange.location
        }

        @Test func wrappedLinesStartUnderTheItemText() throws {
            let (textView, _) = editor(note)
            let ns = note as NSString
            for needle in ["a long task", "an ordered item", "a nested bullet"] {
                let first = ns.range(of: needle).location
                let second = try #require(secondLineStart(of: first, in: textView), "\(needle) did not wrap")
                let firstX = try #require(x(of: first, in: textView))
                let secondX = try #require(x(of: second, in: textView))
                #expect(abs(firstX - secondX) < 1, "\(needle): first line text at \(firstX), wrap at \(secondX)")
                #expect(firstX > 0)
            }
        }
    }
#endif
