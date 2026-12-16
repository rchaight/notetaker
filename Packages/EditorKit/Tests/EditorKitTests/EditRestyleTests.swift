#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif
@testable import EditorKit
import Foundation
import MarkdownKit
import SwiftUI
import Testing

// A text edit restyles only what it can have changed (spec
// editor-modes/01). The invariant: styling the old text, replacing characters
// and restyling the edit == styling the new text from scratch.
//
// Short fixtures would always trip the "more than half the note" guard and
// prove nothing about the windows, so the suites here switch it off
// (`fullPassShare`) and count how often the windowed path really ran.

// MARK: - Fixtures

struct EditFixture: Sendable, CustomTestStringConvertible {
    let text: String
    /// The first heading is folded, as a click in the margin would.
    var folded = false

    var testDescription: String {
        (folded ? "folded " : "") + String(text.prefix(40)).debugDescription
    }
}

private let blockFixtures: [EditFixture] = [
    // Three levels, mixed markers, continuation lines at each.
    EditFixture(text: """
    - bullet one
      more of one
      and more
      1. ordered **b**
         its second line
         its third
         - [ ] task *lean*
           task line two
           task line three
      2. second
    - bullet two

    after

    """),
    EditFixture(text: "- top\n    - child\n        - grandchild #tag\n        - other\n    - [x] done\n- last\n"),
    EditFixture(text: "- item\n\n  ```swift\n  let a = 1\n  let b = 2\n  ```\n\n  tail\n- next `c`\n"),
    EditFixture(
        text: "| a | b |\n| - | - |\n| 1 | **2** |\n\nbetween\n\n| c | d |\n| --- | --- |\n| 3 | 4 |\n| 5 | 6 |\n"
    ),
    EditFixture(
        text: "---\ntitle: Plan\ntags: x\n---\n# Folded\n\nhidden **text**\n\n- [ ] task\n\n# Open\n\nseen *text*\n",
        folded: true
    ),
    // Lines that belong to a block only through the one above them.
    EditFixture(
        text: "> quote starts\nlazy line **one**\nlazy two\nlazy three\n\n- item\nlazy in item\nand more\n\nend\n"
    ),
    // Spans and headings over several lines.
    EditFixture(
        text: "**bold\nover\nfour\nlines** and [a\nlong\nlink](https://x.y)\n\nSetext\nover two\n===\n\ntail\n"
    ),
    EditFixture(text: "![alt\nover\nlines](pic.png)\n\n~~~\ncode\n\nmore\n~~~\n\n\ta tab\n\n***\n\nend [[Link]]\n"),
    // An open fence: code to the end of the note.
    EditFixture(text: "intro @me\n\n```\nfirst\nsecond\nthird\n"),
    EditFixture(text: "a\r\n\r\n- one\r\n- two **b**\r\n\r\n> q\r\n> r\r\n"),
    // A lone dash under a text line is no heading, two dashes are: the line
    // above depends on the one below it.
    EditFixture(text: "- a\n  - \n- b\n\npara *one*\n- \n\nTitle\n---\n\n> quoted\n> -\n\nlast\n-\n"),
    // Frontmatter with markdown in it, over a body that starts at once.
    EditFixture(text: "---\ntitle: **Plan** #tag\nrelated: [[Other]]\n- [ ] x\n---\nbody **one**\n\n- [ ] two\n"),
]

let editFixtures: [EditFixture] = revealFixtures.map { EditFixture(text: $0) } + blockFixtures

// MARK: - Edits

private struct TextEdit {
    let range: NSRange
    let replacement: String

    func applied(to text: String) -> String {
        (text as NSString).replacingCharacters(in: range, with: replacement)
    }

    /// The replaced range in the new text, as the storage reports it.
    var edited: NSRange {
        NSRange(location: range.location, length: (replacement as NSString).length)
    }
}

/// What the user does at `probe`; nil when it changes nothing there.
private struct EditKind: Sendable {
    let name: String
    let edit: @Sendable (_ ns: NSString, _ probe: NSRange) -> TextEdit

    func callAsFunction(_ text: String, _ probe: NSRange) -> TextEdit? {
        let ns = text as NSString
        let result = edit(ns, probe)
        return ns.substring(with: result.range) == result.replacement ? nil : result
    }

    static func insert(_ string: String) -> EditKind {
        EditKind(name: "insert \(string.debugDescription)") { _, probe in
            TextEdit(range: probe, replacement: string)
        }
    }

    static func atLineStart(_ string: String) -> EditKind {
        EditKind(name: "line start \(string.debugDescription)") { ns, probe in
            let line = ns.paragraphRange(for: NSRange(location: probe.location, length: 0))
            return TextEdit(range: NSRange(location: line.location, length: 0), replacement: string)
        }
    }

    static let matrix: [EditKind] = [
        insert("x"), insert(" "), insert("\n"),
        EditKind(name: "delete back") { _, probe in
            probe.length > 0
                ? TextEdit(range: probe, replacement: "")
                : TextEdit(
                    range: NSRange(location: max(probe.location - 1, 0), length: min(probe.location, 1)),
                    replacement: ""
                )
        },
        insert("**"), insert("`"),
        atLineStart("```\n"), atLineStart("- "), atLineStart("# "),
        EditKind(name: "frontmatter fence") { _, _ in
            TextEdit(range: NSRange(location: 0, length: 0), replacement: "---\n")
        },
        EditKind(name: "delete line") { ns, probe in
            TextEdit(range: ns.paragraphRange(for: probe), replacement: "")
        },
        EditKind(name: "replace ten") { ns, probe in
            TextEdit(
                range: NSRange(location: probe.location, length: min(10, ns.length - probe.location)),
                replacement: "y"
            )
        },
        insert("pasted **one**\n- pasted two\n> pasted three\n"),
        // Beyond the spec's list: setext underline, nesting, quoting, rules.
        atLineStart("===\n"), atLineStart("    "), atLineStart("> "), atLineStart("---\n"),
        atLineStart("-\n"), insert("-"),
        EditKind(name: "outdent") { ns, probe in
            let line = ns.paragraphRange(for: NSRange(location: probe.location, length: 0))
            return TextEdit(
                range: NSRange(location: line.location, length: min(2, line.length)), replacement: ""
            )
        },
    ]
}

private func foldedKeys(of fixture: EditFixture) -> Set<String> {
    guard fixture.folded else { return [] }
    let styled = MarkdownHighlighter.parse(fixture.text)
    return Set(HeadingFolding.headings(in: fixture.text, styled: styled).prefix(1).map(\.key))
}

/// The state a coordinator builds for `text`.
private func snapshot(
    _ text: String, caret: NSRange?, folded: Set<String> = []
) -> StyleSnapshot {
    let styled = MarkdownHighlighter.parse(text)
    return StyleSnapshot(
        text: text, styled: styled,
        groups: SyntaxMarkers.markerGroups(in: text, styled: styled),
        folds: HeadingFolding.foldRanges(foldedKeys: folded, in: text, styled: styled),
        reveal: caret.map { RevealScope.at($0, in: text) }
    )
}

@MainActor
private func fullyStyled(_ state: StyleSnapshot) -> NSTextStorage {
    let storage = NSTextStorage(string: state.text)
    MarkdownHighlighter.highlight(
        storage, styled: state.styled, groups: state.groups, reveal: state.reveal, foldRanges: state.folds
    )
    return storage
}

/// Never fall back because of the size.
private let always = 1000.0

// MARK: - Equivalence

@MainActor
@Suite(.serialized)
struct EditRestyleEquivalenceTests {
    /// Every edit at every probe, Live and Source. Live runs both ways of
    /// naming the edit: the storage's range and the diff of the two texts.
    @Test(arguments: editFixtures)
    func anEditMatchesAFullPass(_ fixture: EditFixture) {
        let folded = foldedKeys(of: fixture)
        let windowed = WindowedCount()
        var failures: [String] = []

        for live in [true, false] {
            for probe in probeSelections(in: fixture.text) {
                let old = snapshot(fixture.text, caret: live ? probe : nil, folded: folded)
                let oldStorage = fullyStyled(old)
                for kind in EditKind.matrix {
                    guard let edit = kind(fixture.text, probe) else { continue }
                    let caret = NSRange(location: NSMaxRange(edit.edited), length: 0)
                    let new = snapshot(
                        edit.applied(to: fixture.text), caret: live ? caret : nil, folded: folded
                    )
                    let expected = attributeDump(fullyStyled(new))
                    let ways: [NSRange?] = live ? [edit.edited, nil] : [edit.edited]
                    for edited in ways {
                        let storage = NSTextStorage(attributedString: oldStorage)
                        storage.replaceCharacters(in: edit.range, with: edit.replacement)
                        let windows = MarkdownHighlighter.restyleEdit(
                            storage, theme: .default, from: old, to: new, edited: edited,
                            dimOutside: nil, fullPassShare: always
                        )
                        windowed.count(windows, of: storage)
                        #expect(storage.string == new.text, "styling must never change characters")
                        if let difference = firstDifference(
                            attributeDump(storage), expected, in: new.text
                        ) {
                            failures.append(
                                "\(kind.name) @\(probe) \(live ? "Live" : "Source")"
                                    + "\(edited == nil ? " (diff)" : ""): \(difference)"
                            )
                        }
                    }
                }
            }
        }
        #expect(failures.isEmpty, "\(failures.count) drifted: \(failures.prefix(4).joined(separator: " ## "))")
        #expect(windowed.passes > 0, "no edit took the windowed path, so nothing was proven")
    }

    /// Twenty edits in a row, each restyled on top of the last.
    @Test(arguments: editFixtures)
    func chainedEditsStayExact(_ fixture: EditFixture) {
        run(fixture, editsPerRestyle: 1)
    }

    /// Several keystrokes before one restyle: the typing debounce.
    @Test(arguments: editFixtures)
    func editsMergedByTheDebounceStayExact(_ fixture: EditFixture) {
        run(fixture, editsPerRestyle: 3)
    }

    /// Goes through `StyledStorage`, so the replaced range comes from the
    /// storage's own notifications.
    private func run(_ fixture: EditFixture, editsPerRestyle: Int) {
        let folded = foldedKeys(of: fixture)
        for live in [true, false] {
            var text = fixture.text
            let storage = NSTextStorage(string: text)
            let tracker = StyledStorage()
            tracker.fullPassShare = always
            tracker.restyle(
                storage, theme: .default, to: snapshot(text, caret: live ? NSRange() : nil, folded: folded),
                afterEdit: false
            )
            var trail: [String] = []
            var step = 0
            for _ in 0 ..< 20 / editsPerRestyle {
                var caret = NSRange()
                for _ in 0 ..< editsPerRestyle {
                    let probes = probeSelections(in: text)
                    let kind = EditKind.matrix[step * 7 % EditKind.matrix.count]
                    let probe = probes[step * 5 % probes.count]
                    step += 1
                    guard let edit = kind(text, probe) else { continue }
                    storage.replaceCharacters(in: edit.range, with: edit.replacement)
                    text = edit.applied(to: text)
                    caret = NSRange(location: NSMaxRange(edit.edited), length: 0)
                    trail.append("\(kind.name) @\(probe)")
                }
                let new = snapshot(text, caret: live ? caret : nil, folded: folded)
                tracker.restyle(storage, theme: .default, to: new, afterEdit: true)
                #expect(storage.string == text)
                let difference = firstDifference(
                    attributeDump(storage), attributeDump(fullyStyled(new)), in: text
                )
                #expect(difference == nil, "after \(trail.suffix(editsPerRestyle)), live \(live)")
                if difference != nil {
                    return
                }
            }
        }
    }

    /// Replaced by an equal copy: the characters are new to the storage and
    /// unstyled, though the two texts differ by one letter.
    @Test func replacedLinesAreRestyledEvenWhereTheTextIsTheSame() {
        let text = "intro\n\n- one **b**\n- two `c`\n- three *i*\n- four\n- five\n\nafter\n"
        let storage = NSTextStorage(string: text)
        let tracker = StyledStorage()
        tracker.fullPassShare = always
        let caret = NSRange(location: 0, length: 0)
        tracker.restyle(storage, theme: .default, to: snapshot(text, caret: caret), afterEdit: false)
        let list = (text as NSString).range(of: "- one **b**\n- two `c`\n- three *i*\n- four\n- five\n")
        storage.replaceCharacters(in: list, with: NSAttributedString(
            string: "- one **b**\n- two `c`\n- three *i*\n- four\n- fiver\n"
        ))
        let new = snapshot(storage.string, caret: caret)
        tracker.restyle(storage, theme: .default, to: new, afterEdit: true)
        #expect(firstDifference(
            attributeDump(storage), attributeDump(fullyStyled(new)), in: new.text
        ) == nil)
    }

    /// A line pasted above copies of itself: a diff would call the last copy
    /// new.
    @Test func aLinePastedAboveItsCopiesIsTheOneRestyled() {
        let text = "start\n" + String(repeating: "**b** and `c`\n", count: 12) + "end\n"
        let storage = NSTextStorage(string: text)
        let tracker = StyledStorage()
        tracker.fullPassShare = always
        tracker.restyle(
            storage, theme: .default, to: snapshot(text, caret: NSRange(location: 6, length: 0)),
            afterEdit: false
        )
        storage.replaceCharacters(
            in: NSRange(location: 6, length: 0), with: NSAttributedString(string: "**b** and `c`\n")
        )
        let new = snapshot(storage.string, caret: NSRange(location: 20, length: 0))
        let windows = tracker.restyle(storage, theme: .default, to: new, afterEdit: true)
        #expect(windows != [NSRange(location: 0, length: storage.length)])
        #expect(firstDifference(
            attributeDump(storage), attributeDump(fullyStyled(new)), in: new.text
        ) == nil)
    }

    /// Return and Tab after a list item, then the first character: the empty
    /// bullet must not turn the item above into a heading, not even for one
    /// keystroke, and the windows must agree with a full pass throughout.
    @Test(arguments: [true, false])
    func anEmptyBulletLeavesTheLineAboveAlone(_ live: Bool) {
        let filler = String(repeating: "a plain paragraph\n\n", count: 30)
        let storage = NSTextStorage(string: filler + "- above")
        let tracker = StyledStorage()
        let above = storage.length - 1
        func state() -> StyleSnapshot {
            snapshot(storage.string, caret: live ? NSRange(location: storage.length, length: 0) : nil)
        }
        tracker.restyle(storage, theme: .default, to: state(), afterEdit: false)
        for typed in ["\n", "- ", "", "  - ", "x", ""] {
            if typed.isEmpty { // back to the start of the line
                let line = (storage.string as NSString).paragraphRange(
                    for: NSRange(location: storage.length - 1, length: 0)
                )
                storage.replaceCharacters(in: line, with: "")
            } else {
                storage.replaceCharacters(in: NSRange(location: storage.length, length: 0), with: typed)
            }
            let new = state()
            let windows = tracker.restyle(storage, theme: .default, to: new, afterEdit: true)
            #expect(windows != [NSRange(location: 0, length: storage.length)])
            #expect(firstDifference(
                attributeDump(storage), attributeDump(fullyStyled(new)), in: new.text
            ) == nil, "after \(typed.debugDescription)")
            let font = storage.attribute(.font, at: above, effectiveRange: nil) as? PlatformFont
            #expect(font == MarkdownTheme.default.baseFont, "after \(typed.debugDescription)")
        }
    }

    /// Anything the snapshot cannot vouch for ends in a full pass.
    @Test func anUnknownStateIsAFullPass() {
        let text = String(repeating: "plain line of text\n\n", count: 40)
        let caret = NSRange(location: 2, length: 0)
        let storage = NSTextStorage(string: text)
        let tracker = StyledStorage()
        tracker.restyle(storage, theme: .default, to: snapshot(text, caret: caret), afterEdit: false)

        func isFullPass(theme: MarkdownTheme = .default, dim: NSRange? = nil) -> Bool {
            storage.replaceCharacters(in: caret, with: "x")
            let windows = tracker.restyle(
                storage, theme: theme, to: snapshot(storage.string, caret: caret),
                afterEdit: true, dimOutside: dim
            )
            return windows == [NSRange(location: 0, length: storage.length)]
        }
        #expect(!isFullPass(), "an ordinary keystroke is windowed")
        tracker.invalidate()
        #expect(isFullPass(), "after foreign attribute writes")
        #expect(!isFullPass())
        var larger = MarkdownTheme.default
        larger.baseFontSize += 3
        #expect(isFullPass(theme: larger), "another theme")
        #expect(isFullPass(), "and back")
        #expect(isFullPass(dim: NSRange(location: 0, length: 10)), "Focus mode")
        #expect(isFullPass(), "the dim is still there")
        #expect(!isFullPass())

        // Another view's storage shares the coordinator (a second window).
        let other = NSTextStorage(string: storage.string)
        tracker.restyle(other, theme: .default, to: snapshot(other.string, caret: caret), afterEdit: false)
        #expect(isFullPass(), "this storage's own state was replaced")
    }
}

@MainActor
private final class WindowedCount {
    private(set) var passes = 0

    func count(_ windows: [NSRange], of storage: NSTextStorage) {
        if windows != [NSRange(location: 0, length: storage.length)] {
            passes += 1
        }
    }
}

// MARK: - The rules

struct EditDeltaTests {
    @Test func equalTextsHaveNoDelta() {
        #expect(EditDelta.between("same", "same") == nil)
        #expect(EditDelta.between("", "") == nil)
    }

    @Test(arguments: [
        ("abcd", "abXcd", NSRange(location: 2, length: 0), NSRange(location: 2, length: 1)),
        ("abcd", "ad", NSRange(location: 1, length: 2), NSRange(location: 1, length: 0)),
        ("abcd", "aXYd", NSRange(location: 1, length: 2), NSRange(location: 1, length: 2)),
        ("abcd", "Xabcd", NSRange(location: 0, length: 0), NSRange(location: 0, length: 1)),
        ("abcd", "abcdX", NSRange(location: 4, length: 0), NSRange(location: 4, length: 1)),
        ("", "new", NSRange(location: 0, length: 0), NSRange(location: 0, length: 3)),
        ("aa", "aaa", NSRange(location: 2, length: 0), NSRange(location: 2, length: 1)),
    ])
    func theSmallestReplacementIsFound(_ old: String, _ new: String, _ from: NSRange, _ to: NSRange) {
        #expect(EditDelta.between(old, new) == EditDelta(oldRange: from, newRange: to))
    }

    @Test func offsetsMapAroundTheEdit() {
        // "abcdef" -> "abXYZef"
        let delta = EditDelta(
            oldRange: NSRange(location: 2, length: 2), newRange: NSRange(location: 2, length: 3)
        )
        #expect(delta.changeInLength == 1)
        #expect(delta.mapped(0) == 0)
        #expect(delta.mapped(2) == 2)
        #expect(delta.mapped(3) == nil)
        #expect(delta.mapped(4) == 5)
        #expect(delta.mapped(6) == 7)
        #expect(delta.mappedRange(NSRange(location: 0, length: 6)) == NSRange(location: 0, length: 7))
        #expect(delta.mappedRange(NSRange(location: 4, length: 2)) == NSRange(location: 5, length: 2))
    }

    @Test func textInsertedAtAnEdgeStaysOutsideARange() {
        let delta = EditDelta(
            oldRange: NSRange(location: 3, length: 0), newRange: NSRange(location: 3, length: 2)
        )
        #expect(delta.mappedRange(NSRange(location: 3, length: 4)) == NSRange(location: 5, length: 4))
        #expect(delta.mappedRange(NSRange(location: 0, length: 3)) == NSRange(location: 0, length: 3))
        #expect(delta.mappedRange(NSRange(location: 1, length: 4)) == NSRange(location: 1, length: 6))
    }

    @Test func aReportedRangeMustExplainTheWholeChange() {
        let whole = NSRange(location: 0, length: 4)
        #expect(EditDelta.covering(whole, from: "abc", to: "abXc") == EditDelta(
            oldRange: NSRange(location: 0, length: 3), newRange: whole
        ))
        #expect(EditDelta.covering(NSRange(location: 0, length: 1), from: "abc", to: "abXc") == nil)
        #expect(EditDelta.covering(NSRange(location: 9, length: 1), from: "abc", to: "abXc") == nil)
    }
}

struct DirtyWindowTests {
    private let filler = String(repeating: "a plain paragraph\n\n", count: 30)

    private func windows(
        _ old: String, _ new: String, caret: NSRange? = nil, folded: Set<String> = []
    ) -> [NSRange]? {
        EditRestyle.dirtyWindows(
            from: snapshot(old, caret: caret, folded: folded),
            to: snapshot(new, caret: caret, folded: folded),
            edited: nil, fullPassShare: always
        )
    }

    private func covers(_ windows: [NSRange]?, _ range: NSRange) -> Bool {
        windows?.contains { NSIntersectionRange($0, range) == range } ?? false
    }

    @Test func aFoldChangeIsAFullPass() {
        let text = "# One\n\nbody\n\n# Two\n\nmore\n"
        let edited = text.replacingOccurrences(of: "One", with: "Once")
        #expect(windows(text, edited, folded: ["1|One"]) == nil)
        #expect(windows(text, edited) != nil)
        let below = text.replacingOccurrences(of: "more", with: "more!")
        #expect(windows(text, below, folded: ["1|One"]) != nil, "the fold only has to move along")
    }

    @Test func sourceToLiveIsAFullPass() {
        let old = snapshot("a **b**\n", caret: nil)
        let new = snapshot("a **bc**\n", caret: NSRange(location: 0, length: 0))
        #expect(EditRestyle.dirtyWindows(from: old, to: new) == nil)
        #expect(EditRestyle.dirtyWindows(from: new, to: old) == nil)
    }

    @Test func equalTextsAreAFullPass() {
        #expect(windows("same\n", "same\n") == nil)
    }

    @Test func mostOfTheNoteIsAFullPass() {
        let old = snapshot("one\n\ntwo\n", caret: nil)
        #expect(EditRestyle.dirtyWindows(from: old, to: snapshot("one\n\ntwo!\n", caret: nil)) == nil)
    }

    @Test func anOpeningFenceDirtiesTheRestOfTheNote() {
        let old = filler + "tail\n\nmore **b**\n\nend\n"
        let new = filler + "```\ntail\n\nmore **b**\n\nend\n"
        let start = (filler as NSString).length
        #expect(covers(
            windows(old, new), NSRange(location: start, length: (new as NSString).length - start)
        ))
    }

    @Test func anEditInATableDirtiesTheTable() {
        let table = "| a | b |\n| - | - |\n| 1 | 2 |\n| 3 | 4 |\n| 5 | 6 |\n| 7 | 8 |\n"
        let old = filler + table + "\n" + filler
        let new = old.replacingOccurrences(of: "| 1 |", with: "| 1x |")
        let range = NSRange(location: (filler as NSString).length, length: (table as NSString).length)
        #expect(covers(windows(old, new), range))
    }

    /// An item's other lines hang under its marker, wherever they are.
    @Test func aWiderMarkerDirtiesTheWholeItem() {
        let item = "9. first\n   two\n   three\n   four\n   five\n"
        let old = filler + item
        let new = filler + item.replacingOccurrences(of: "9.", with: "10.")
        let start = (filler as NSString).length
        #expect(covers(windows(old, new), NSRange(location: start, length: (item as NSString).length)))
    }

    @Test func typingAtTheEndOfANestedListLeavesTheListAlone() throws {
        var list = ""
        for index in 0 ..< 20 {
            list += "- parent \(index)\n  - child\n"
        }
        let old = filler + "- root\n" + list.split(separator: "\n").map { "  \($0)\n" }.joined() + "    - last"
        let dirty = try #require(windows(old + "\n\nend\n", old + "x\n\nend\n"))
        let start = (filler as NSString).length + 200
        #expect(dirty.allSatisfy { $0.location > start }, "\(dirty)")
    }

    /// AppKit reports a keystroke as replacing the rest of its line too.
    @Test func aRangeReportedToTheLineEndStaysOnItsLine() throws {
        let line = "one line of text\n"
        let old = filler + line + "\n" + filler
        let start = (filler as NSString).length
        let new = (old as NSString).replacingCharacters(in: NSRange(location: start + 3, length: 0), with: "x")
        let dirty = try #require(EditRestyle.dirtyWindows(
            from: snapshot(old, caret: nil), to: snapshot(new, caret: nil),
            edited: NSRange(location: start + 3, length: (line as NSString).length - 2),
            fullPassShare: always
        ))
        #expect(dirty == [NSRange(location: start - 1, length: (line as NSString).length + 3)])
    }

    /// Links and tasks below the edit only move.
    @Test func wikilinksAndTasksBelowAreNotTouched() throws {
        let tail = "see [[Plan]] and #tag\n\n- [ ] task\n- [x] done\n\n"
        let old = filler + "edit me\n\n" + filler + tail
        let new = filler + "edit me!\n\n" + filler + tail
        let dirty = try #require(windows(old, new, caret: NSRange(location: 0, length: 0)))
        #expect(dirty.count == 1)
        #expect(dirty.allSatisfy { $0.length < 20 }, "\(dirty)")
    }
}

// MARK: - Checkbox links

struct ToggleRangeTests {
    private let text = "- [ ] first\n- [ ] second\nplain\n"
    /// Both tasks sit at the same indent, so their links are equal.
    private let url = MarkdownHighlighter.toggleURL(at: 2)

    private func offset(of needle: String) -> Int {
        (text as NSString).range(of: needle).location
    }

    /// An accessibility press on one task after a mouse click on another.
    @Test func theReportedIndexBeatsAStalePointer() {
        var askedPointer = false
        let range = MarkdownHighlighter.toggleRange(
            for: url, clickedAt: offset(of: "[ ] second"),
            orPointer: {
                askedPointer = true
                return offset(of: "[ ] first")
            }, in: text
        )
        #expect(range == NSRange(location: offset(of: "[ ] second"), length: 3))
        #expect(!askedPointer)
    }

    @Test func thePointerDecidesOnlyWhenTheIndexHasNoToken() {
        let plain = offset(of: "plain")
        #expect(MarkdownHighlighter.toggleRange(
            for: url, clickedAt: plain, orPointer: { offset(of: "[ ] first") }, in: text
        ) == NSRange(location: 2, length: 3))
        #expect(MarkdownHighlighter.toggleRange(
            for: url, clickedAt: plain, orPointer: { nil }, in: text
        ) == nil)
    }
}

// MARK: - The measurable bound

/// About 50,000 UTF-16 units cycling through every block type.
private let longNote: String = {
    let blocks = [
        "Prose paragraph about the plan with **bold** words, a [[Wiki Link]], a #tag and `code`, long enough "
            + "to wrap once or twice in a normal window.\n",
        "- first bullet of the list\n- [ ] an open task with *lean* text\n- [x] a finished task\n  - nested child\n",
        "| Name | Value |\n| --- | --- |\n| alpha | one |\n| beta | two |\n| gamma | three |\n",
        "```swift\nlet first = 1\nlet second = 2\nlet third = 3\nlet fourth = 4\n```\n",
        "> quoted line one\n> quoted line two\n",
        "![picture](images/pic.png)\n",
    ]
    var text = "# A long note\n\n"
    var index = 0
    while text.utf16.count < 50000 {
        text += blocks[index % blocks.count] + "\n"
        index += 1
    }
    return text
}()

/// The first `needle` after the middle of `text`.
private func middle(_ needle: String, in text: String = longNote) -> NSRange {
    let ns = text as NSString
    return ns.range(
        of: needle, options: [], range: NSRange(location: ns.length / 2, length: ns.length - ns.length / 2)
    )
}

/// The paragraph at `offset` plus one on each side.
private func threeParagraphs(at offset: Int, in text: String) -> NSRange {
    let ns = text as NSString
    var range = ns.paragraphRange(for: NSRange(location: offset, length: 0))
    range = NSUnionRange(range, ns.paragraphRange(for: NSRange(location: max(range.location - 1, 0), length: 0)))
    return NSUnionRange(range, ns.paragraphRange(for: NSRange(location: NSMaxRange(range), length: 0)))
}

@MainActor
struct EditRestyleBoundTests {
    @Test(arguments: ["words, a", "let second", "open task", "nested child", "quoted line one"])
    func oneCharacterWritesThreeParagraphs(_ needle: String) {
        let caret = NSRange(location: middle(needle).location + 3, length: 0)
        let old = snapshot(longNote, caret: caret)
        let storage = fullyStyled(old)
        storage.replaceCharacters(in: caret, with: "x")
        let new = snapshot(storage.string, caret: NSRange(location: caret.location + 1, length: 0))
        let windows = MarkdownHighlighter.restyleEdit(storage, from: old, to: new)
        let bound = threeParagraphs(at: caret.location, in: new.text)
        #expect(!windows.isEmpty)
        #expect(windows.allSatisfy { NSUnionRange($0, bound) == bound }, "\(windows) outside \(bound)")
        #expect(windows.reduce(0) { $0 + $1.length } * 100 < storage.length)
        #expect(firstDifference(
            attributeDump(storage), attributeDump(fullyStyled(new)), in: new.text
        ) == nil)
    }

    @Test func oneCharacterInACellWritesTheTable() {
        let header = middle("| Name | Value |")
        let note = longNote as NSString
        let below = NSRange(location: header.location, length: note.length - header.location)
        let end = note.range(of: "| gamma | three |\n", options: [], range: below)
        let caret = NSRange(location: note.range(of: "| beta", options: [], range: below).location + 4, length: 0)
        let old = snapshot(longNote, caret: caret)
        let storage = fullyStyled(old)
        storage.replaceCharacters(in: caret, with: "x")
        let new = snapshot(storage.string, caret: NSRange(location: caret.location + 1, length: 0))
        let windows = MarkdownHighlighter.restyleEdit(storage, from: old, to: new)
        let table = NSRange(location: header.location, length: NSMaxRange(end) + 1 - header.location)
        // The parse may end a table on the blank line after it.
        let bound = NSUnionRange(
            table, (new.text as NSString).paragraphRange(for: NSRange(location: NSMaxRange(table), length: 0))
        )
        #expect(windows.allSatisfy { NSUnionRange($0, bound) == bound }, "\(windows) outside \(bound)")
        #expect(windows.contains { NSIntersectionRange($0, table) == table })
    }
}

// MARK: - The editor

#if canImport(AppKit)
    @MainActor
    @Suite(.serialized)
    struct EditRestyleEditorTests {
        private final class Box {
            var text = ""
        }

        /// What the storage reports while it is listened to.
        private final class Recorder: NSObject {
            private(set) var attributeEdits: [NSRange] = []

            init(_ storage: NSTextStorage) {
                super.init()
                NotificationCenter.default.addObserver(
                    self, selector: #selector(processed(_:)),
                    name: NSTextStorage.didProcessEditingNotification, object: storage
                )
            }

            func stop() {
                NotificationCenter.default.removeObserver(self)
            }

            @objc private func processed(_ notification: Notification) {
                guard let storage = notification.object as? NSTextStorage,
                      storage.editedMask.contains(.editedAttributes) else { return }
                attributeEdits.append(storage.editedRange)
            }
        }

        private nonisolated(unsafe) static var keepAlive: [Any] = []

        private func editor(
            _ text: String, caret: Int = 0, live: Bool = true
        ) -> (MarkdownTextView, MarkdownEditor.Coordinator) {
            let box = Box()
            box.text = text
            let coordinator = MarkdownEditor.Coordinator(
                text: Binding(get: { box.text }, set: { box.text = $0 }), theme: .default
            )
            let textView = MarkdownTextView.makeTextKit2()
            textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
            textView.delegate = coordinator
            textView.isRichText = false
            textView.allowsUndo = true
            textView.string = text
            Self.keepAlive.append(contentsOf: [textView, box] as [Any])
            coordinator.livePreview = live
            // A long note always waits for the test's own restyle, however
            // fast the machine parses.
            coordinator.parseBudget = .zero
            coordinator.restyle(textView)
            textView.setSelectedRange(NSRange(location: caret, length: 0))
            return (textView, coordinator)
        }

        /// The attributes the editor holds equal a full pass over them.
        private func expectFullPass(
            _ textView: NSTextView, _ coordinator: MarkdownEditor.Coordinator, _ comment: Comment,
            sourceLocation: SourceLocation = #_sourceLocation
        ) throws {
            let storage = try #require(textView.textStorage)
            let incremental = attributeDump(storage)
            coordinator.restyle(textView)
            let difference = firstDifference(incremental, attributeDump(storage), in: textView.string)
            #expect(difference == nil, comment, sourceLocation: sourceLocation)
        }

        /// Outside a running app, undo changes the text without telling the
        /// delegate, so the test does.
        private func deliverChange(_ textView: NSTextView, _ coordinator: MarkdownEditor.Coordinator) {
            guard coordinator.text.wrappedValue != textView.string else { return }
            coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: textView))
        }

        @Test(arguments: ["words, a", "let second", "open task"])
        func aKeystrokeTouchesNoOtherLine(_ needle: String) throws {
            let caret = middle(needle).location + 3
            let (textView, coordinator) = editor(longNote, caret: caret)
            let storage = try #require(textView.textStorage)
            textView.insertText("x", replacementRange: NSRange(location: caret, length: 0))

            let recorder = Recorder(storage)
            coordinator.restyleAfterEdit(textView)
            recorder.stop()
            let bound = threeParagraphs(at: caret, in: textView.string)
            #expect(!recorder.attributeEdits.isEmpty)
            #expect(
                recorder.attributeEdits.allSatisfy { NSUnionRange($0, bound) == bound },
                "\(recorder.attributeEdits) outside \(bound)"
            )
            try expectFullPass(textView, coordinator, "typing in a long note")
        }

        /// Typing, pasting over several blocks, replacing with the same
        /// length, undo: the real notifications in their real order.
        @Test(arguments: [true, false])
        func realEditsMatchAFullPass(_ live: Bool) throws {
            let text = String(longNote.prefix(6000))
            let start = middle("words, a", in: text).location
            let (textView, coordinator) = editor(text, caret: start, live: live)
            let undoManager = try #require(textView.undoManager)
            undoManager.groupsByEvent = false

            func edit(_ string: String, over range: NSRange, _ name: Comment) throws {
                undoManager.beginUndoGrouping()
                textView.insertText(string, replacementRange: range)
                undoManager.endUndoGrouping()
                try expectFullPass(textView, coordinator, name)
            }
            let line = (text as NSString).paragraphRange(for: NSRange(location: start, length: 0)).location
            try edit("x", over: NSRange(location: start, length: 0), "typing")
            try edit("y", over: NSRange(location: start, length: 1), "same length")
            try edit("\n", over: NSRange(location: start, length: 0), "return")
            try edit("```\n", over: NSRange(location: line, length: 0), "a fence")
            try edit(
                "one **two**\n\n| a | b |\n| - | - |\n| 1 | 2 |\n\n- [ ] three\n",
                over: NSRange(location: start, length: 400), "a paste over several blocks"
            )
            while undoManager.canUndo {
                undoManager.undo()
                deliverChange(textView, coordinator)
                try expectFullPass(textView, coordinator, "undo")
            }
            #expect(textView.string == text)
            undoManager.redo()
            deliverChange(textView, coordinator)
            try expectFullPass(textView, coordinator, "redo")
        }

        /// A caret move between two edits updates what the next one builds on.
        @Test func caretMovesBetweenEditsStayExact() throws {
            let text = String(longNote.prefix(6000))
            let (textView, coordinator) = editor(text)
            let storage = try #require(textView.textStorage)
            for needle in ["**bold**", "`code`", "quoted line", "[[Wiki"] {
                textView.setSelectedRange(NSRange(
                    location: middle(needle, in: textView.string).location + 3,
                    length: 0
                ))
                textView.insertText("z", replacementRange: textView.selectedRange())
            }
            let incremental = attributeDump(storage)
            coordinator.restyle(textView)
            #expect(firstDifference(incremental, attributeDump(storage), in: textView.string) == nil)
        }

        /// Between a keystroke and its debounced restyle the cards, grids and
        /// chips below already sit where the text moved to.
        @Test func layoutPositionsMoveWithTheText() {
            let caret = middle("words, a").location
            let (textView, coordinator) = editor(longNote, caret: caret)
            textView.insertText("a few more words\n\n", replacementRange: NSRange(location: caret, length: 0))
            let text = textView.string
            let styled = MarkdownHighlighter.parse(text)
            #expect(coordinator.codeRegions == CodeCardRegions.regions(in: text, styled: styled))
            #expect(coordinator.tableRegions == TableGrid.regions(in: text, styled: styled))
            #expect(coordinator.headingInfos == HeadingFolding.headings(in: text, styled: styled))
            let tags = styled.filter { $0.kind == .tag("tag") }.map(\.range)
            #expect(coordinator.tagChipRanges.map(\.range) == tags)
        }

        /// The toggle link names the token by its place in its line, so it
        /// still works after an edit above that did not restyle the task.
        @Test func aCheckboxBelowAnEditStillToggles() throws {
            let text = "intro\n\n" + String(repeating: "plain\n\n", count: 30) + "- [ ] first\n- [ ] second\n"
            let (textView, coordinator) = editor(text)
            textView.insertText("longer ", replacementRange: NSRange(location: 0, length: 0))
            let storage = try #require(textView.textStorage)
            let second = (textView.string as NSString).range(of: "[ ] second").location
            let link = try #require(storage.attribute(.link, at: second, effectiveRange: nil) as? URL)
            #expect(coordinator.textView(textView, clickedOnLink: link, at: second))
            #expect(textView.string.contains("- [ ] first\n- [x] second"))
            try expectFullPass(textView, coordinator, "after the toggle")
        }
    }
#endif
