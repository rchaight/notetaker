#if canImport(AppKit)
    import AppKit

    private let boldTrait = NSFontDescriptor.SymbolicTraits.bold
    private let italicTrait = NSFontDescriptor.SymbolicTraits.italic
#else
    import UIKit

    private let boldTrait = UIFontDescriptor.SymbolicTraits.traitBold
    private let italicTrait = UIFontDescriptor.SymbolicTraits.traitItalic
#endif
@testable import EditorKit
import Foundation
import MarkdownKit
import Testing

// Source (spec editor-modes/06): one font at one size; structure shows through
// weight, slant and foreground colour only; frontmatter is plain dimmed text.

/// Every construct with a Source rule, each once.
private let everything = """
---
title: Example
status: draft
tags: [a, b]
---
# One

## Two

### Three

plain **strong** and *slanted* with `code`, a [label](https://example.com), a [[Wiki Link]], ==mark== and ~~strike~~

```swift
let a = 1
```

| Name | Role     |
| ---- | -------- |
| Ada  | **Lead** |

- [ ] open #tag @person ?waiting
- [x] finished
  - nested

> quoted text

---

![alt](pic.png)

tail

"""

private let texts = [everything] + editFixtures.map(\.text)

@Suite(.serialized) @MainActor struct SourceLookTests {
    private let theme = MarkdownTheme.default

    private var designs: [MarkdownTheme] {
        ["mono", "system"].map { theme.customized(baseFontSize: 15, fontDesign: $0) }
    }

    private func source(
        _ text: String, theme: MarkdownTheme = .default, dimOutside: NSRange? = nil
    ) -> NSTextStorage {
        let storage = NSTextStorage(string: text)
        MarkdownHighlighter.highlight(storage, theme: theme, reveal: nil, dimOutside: dimOutside)
        return storage
    }

    private func live(
        _ text: String, caret: Int, styled: [StyledRange]? = nil
    ) -> NSTextStorage {
        let storage = NSTextStorage(string: text)
        MarkdownHighlighter.highlight(
            storage, styled: styled, reveal: RevealScope.at(NSRange(location: caret, length: 0), in: text)
        )
        return storage
    }

    private func value<Value>(_ key: NSAttributedString.Key, of needle: String, in storage: NSTextStorage) -> Value? {
        let offset = (storage.string as NSString).range(of: needle).location
        guard offset != NSNotFound else { return nil }
        return storage.attribute(key, at: offset, effectiveRange: nil) as? Value
    }

    private func font(of needle: String, in storage: NSTextStorage) -> PlatformFont? {
        value(.font, of: needle, in: storage)
    }

    private func color(of needle: String, in storage: NSTextStorage) -> PlatformColor? {
        value(.foregroundColor, of: needle, in: storage)
    }

    private func fonts(in storage: NSTextStorage) -> [PlatformFont] {
        var found: [PlatformFont] = []
        storage.enumerateAttribute(
            .font, in: NSRange(location: 0, length: storage.length)
        ) { value, range, _ in
            guard let font = value as? PlatformFont else {
                Issue.record("no font at \(range)")
                return
            }
            if !found.contains(font) {
                found.append(font)
            }
        }
        return found
    }

    // MARK: 1–3 — one font, one size, nothing drawn

    @Test(arguments: texts)
    func everyCharacterIsInTheBaseFontAtTheBaseSize(_ text: String) {
        for theme in designs {
            for font in fonts(in: source(text, theme: theme)) {
                #expect(font.pointSize == theme.baseFontSize, "\(font.fontName)")
                #expect(font.familyName == theme.baseFont.familyName, "\(font.fontName)")
            }
        }
    }

    @Test func monospacedCharactersAllAdvanceTheSame() {
        let mono = designs[0]
        let used = fonts(in: source(everything, theme: mono))
        #expect(used.count > 2, "regular, bold and italic are all in the note")
        let advances = used.map { NSAttributedString(string: "0", attributes: [.font: $0]).size().width }
        for (font, advance) in zip(used, advances) {
            #expect(abs(advance - advances[0]) < 0.001, "\(font.fontName): \(advance) vs \(advances[0])")
        }
    }

    @Test(arguments: texts)
    func nothingIsDrawnOrIndented(_ text: String) {
        let storage = source(text)
        storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attributes, range, _ in
            for key in [NSAttributedString.Key.backgroundColor, .underlineStyle, .strikethroughStyle] {
                #expect(attributes[key] == nil, "\(key.rawValue) at \(range)")
            }
            guard let style = attributes[.paragraphStyle] as? NSParagraphStyle else { return }
            #expect(style.paragraphSpacing == 0, "at \(range)")
            #expect(style.paragraphSpacingBefore == 0, "at \(range)")
            #expect(style.firstLineHeadIndent == 0, "at \(range)")
        }
    }

    // MARK: 4 — frontmatter

    private let note = "---\ntitle: Example\nstatus: draft\n---\n# Body\n"

    @Test func frontmatterIsNeverParsedAsMarkdown() throws {
        let block = try #require(FrontmatterStyling.blockRange(in: note))
        func inside(_ ranges: [StyledRange]) -> [StyledRange] {
            ranges.filter { NSLocationInRange($0.range.location, block) }
        }
        // The cause: to CommonMark the keys over the closing fence are an H2.
        #expect(inside(MarkdownStyler.styleRanges(in: note)).contains { $0.kind == .heading(level: 2) })
        let parsed = MarkdownHighlighter.parse(note)
        #expect(inside(parsed).isEmpty)
        #expect(parsed.map(\.kind) == [.heading(level: 1)], "the body keeps its heading")
    }

    @Test func sourceFrontmatterIsPlainDimmedText() throws {
        for text in [note, everything] {
            let block = try #require(FrontmatterStyling.blockRange(in: text))
            let storage = source(text)
            storage.enumerateAttributes(in: block) { attributes, range, _ in
                #expect(attributes[.font] as? PlatformFont == theme.baseFont, "at \(range)")
                #expect(attributes[.foregroundColor] as? PlatformColor == theme.focusDimColor, "at \(range)")
                #expect(attributes.count == 2, "at \(range): \(attributes.keys)")
            }
        }
    }

    /// The Live card overwrites whatever the parse said there, so leaving the
    /// block out of the parse changes nothing in it.
    @Test func liveFrontmatterLooksAsBefore() {
        for caret in [6, (note as NSString).length] {
            let before = attributeDump(live(note, caret: caret, styled: MarkdownStyler.styleRanges(in: note)))
            #expect(firstDifference(attributeDump(live(note, caret: caret)), before, in: note) == nil)
        }
    }

    // MARK: 5 — what stays

    @Test func weightAndSlantStay() throws {
        for theme in designs {
            let storage = source(everything, theme: theme)
            for needle in ["# One", "One", "## Two", "Three", "strong"] {
                let heavy = try #require(font(of: needle, in: storage))
                #expect(heavy.fontDescriptor.symbolicTraits.contains(boldTrait), "\(needle): \(heavy.fontName)")
            }
            let slanted = try #require(font(of: "slanted", in: storage))
            #expect(slanted.fontDescriptor.symbolicTraits.contains(italicTrait), "\(slanted.fontName)")
            for needle in ["plain", "code", "let a", "Ada", "[ ] open", "#tag", "@person", "tail"] {
                #expect(font(of: needle, in: storage) == theme.baseFont, "\(needle)")
            }
        }
    }

    @Test func coloursStay() {
        let storage = source(everything)
        let expected: [(needle: String, color: PlatformColor)] = [
            ("#tag", MarkdownTheme.tagColor("tag")), ("@person", MarkdownTheme.mentionColor),
            ("?waiting", MarkdownTheme.kindColor("waiting")),
            ("label", theme.accentColor), ("Wiki Link", theme.accentColor),
            ("strike", theme.secondaryColor), ("quoted text", theme.secondaryColor),
            ("finished", theme.secondaryColor), ("open", theme.textColor), ("tail", theme.textColor),
        ]
        for (needle, wanted) in expected {
            #expect(color(of: needle, in: storage) == wanted, "\(needle)")
        }
    }

    @Test func checkboxesStayClickable() {
        let storage = source(everything)
        #expect(color(of: "[ ] open", in: storage) == theme.accentColor)
        #expect(color(of: "[x] finished", in: storage) == theme.secondaryColor)
        for needle in ["[ ] open", "[x] finished"] {
            let link: URL? = value(.link, of: needle, in: storage)
            #expect(link == MarkdownHighlighter.toggleURL(at: 2), "\(needle)")
        }
    }

    // MARK: 6 — Focus mode

    @Test func focusModeStillDimsAroundTheCaret() {
        let ns = everything as NSString
        let dim = theme.focusDimColor
        let body = source(everything, dimOutside: ns.paragraphRange(for: ns.range(of: "tail")))
        #expect(color(of: "tail", in: body) == theme.textColor)
        for needle in ["title", "One", "plain", "#tag", "[ ] open", "quoted text"] {
            #expect(color(of: needle, in: body) == dim, "\(needle)")
        }
        // Frontmatter is dimmed text also with the caret in it.
        let inside = source(everything, dimOutside: ns.paragraphRange(for: ns.range(of: "title")))
        #expect(color(of: "title", in: inside) == dim)
        #expect(color(of: "tail", in: inside) == dim)
    }

    // MARK: 7 — Live

    /// With no frontmatter and no lone dash the parse is MarkdownKit's own.
    @Test func otherwiseTheParseIsUntouched() {
        let plain = revealFixtures.filter { FrontmatterStyling.blockRange(in: $0) == nil }
        #expect(plain.count > 8)
        for text in plain {
            #expect(MarkdownHighlighter.parse(text) == MarkdownStyler.styleRanges(in: text), "\(text.prefix(40))")
        }
    }

    // MARK: A lone dash is an empty bullet, not a heading underline

    /// Each text holds "above" on the line CommonMark makes a heading.
    @Test(arguments: [
        "- above\n  - ", "above\n- ", "above\n-", "above\n- \n", "- above\n  - \n- next\n",
        "- above\n\t- \n", "> above\n> - \n", "first\nabove\n- \n\nafter\n", "above\r\n- \r\nafter\r\n",
        "10. above\n    - \n", "- [ ] above\n  - ",
        // As reported: two items, the second ending in a space, Return, Tab.
        "- Send the ideas round before the meeting.\n- Review the document above \n  -",
        "- Send the ideas round before the meeting.\n- Review the document above \n  - ",
    ])
    func anEmptyBulletMakesNoHeading(_ text: String) {
        func headings(_ ranges: [StyledRange]) -> Int {
            ranges.count { $0.kind == .heading(level: 2) }
        }
        #expect(headings(MarkdownStyler.styleRanges(in: text)) == 1, "the parse has the heading")
        #expect(headings(MarkdownHighlighter.parse(text)) == 0)
        let end = (text as NSString).length
        for storage in [source(text), live(text, caret: end), live(text, caret: 0)] {
            #expect(font(of: "above", in: storage) == theme.baseFont)
        }
        #expect(font(of: "next", in: source("- above\n  - \n- next\n")) == theme.baseFont)
    }

    @Test(arguments: [
        "Title\n---", "Title\n---\n", "Title\n--\n\nafter\n", "Title\n  --- \n", "over\nTitle\n---\n",
        "> Title\n> ---\n", "- Title\n  ---\n", "Title\n---\n- \n", "## Title\n- \n", "## Title\n\n- \n",
        // Four columns in is text of the heading, not its underline.
        "Title\n    - \n---\n",
    ])
    func realHeadingsKeepTheirStyle(_ text: String) {
        #expect(MarkdownHighlighter.parse(text) == MarkdownStyler.styleRanges(in: text))
        let bold = theme.designedFont(size: theme.baseFontSize, bold: true)
        #expect(font(of: "Title", in: source(text)) == bold)
        #expect(font(of: "Title", in: live(text, caret: 0)) == theme.headingFont(level: 2))
    }
}
