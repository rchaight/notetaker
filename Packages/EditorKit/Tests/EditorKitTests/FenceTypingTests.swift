@testable import EditorKit
import Foundation
import MarkdownKit
import Testing

/// "|" marks the caret in these texts.
private func caret(_ marked: String) -> (text: String, selection: NSRange) {
    let location = (marked as NSString).range(of: "|").location
    return (marked.replacingOccurrences(of: "|", with: ""), NSRange(location: location, length: 0))
}

private func applied(_ edit: EditResult, to text: String) -> String {
    let edited = NSMutableString(string: text)
    edited.replaceCharacters(in: edit.range, with: edit.replacement)
    edited.insert("|", at: edit.selection.location)
    return edited as String
}

struct FenceTypingTests {
    private func backtick(_ marked: String) -> String? {
        let (text, selection) = caret(marked)
        return FenceTyping.backtick(in: text, selection: selection).map { applied($0, to: text) }
    }

    private func delete(_ marked: String) -> String? {
        let (text, selection) = caret(marked)
        return FenceTyping.deleteBackward(in: text, selection: selection).map { applied($0, to: text) }
    }

    @Test(arguments: [
        ("``|", "```|\n```"),
        ("before\n\n``|\n\nafter\n", "before\n\n```|\n```\n\nafter\n"),
        ("before\n``|\n\nafter\n", "before\n```|\n```\n\nafter\n"),
        ("- item\n\n  ``|\n\nafter\n", "- item\n\n  ```|\n  ```\n\nafter\n"),
        // The next block's fences must not be paired with this one.
        ("``|\n\n```\ncode\n```\n", "```|\n```\n\n```\ncode\n```\n"),
        ("a\r\n\r\n``|\r\n\r\nb\r\n", "a\r\n\r\n```|\r\n```\r\n\r\nb\r\n"),
        // A fourth one lengthens both.
        ("```|\n```\n\nafter\n", "````|\n````\n\nafter\n"),
    ])
    func theThirdBacktickBringsTheClosingFence(_ marked: String, _ expected: String) {
        #expect(backtick(marked) == expected)
    }

    @Test(arguments: [
        ("```\ncode\n``|\n```\nafter\n", "```\ncode\n```|\nafter\n"),
        ("```swift\ncode\n``|\n```", "```swift\ncode\n```|"),
        ("```\n``|\n```\n", "```\n```|\n"),
    ])
    func closingByHandUsesTheFenceThatIsThere(_ marked: String, _ expected: String) {
        #expect(backtick(marked) == expected)
    }

    @Test(arguments: [
        "|", "`|", "a ``|", "``| a", "```|", "`|`",
        "```|\ncode\n```\n", "```\ncode\n```|\n",
        // ``` is code in these blocks, not their end.
        "~~~\n``|\n```\n~~~\n", "````\n``|\n```\n````\n",
        "``|\ntext to enclose\n", // may be what the fence is for
        "```\ncode\n``|\n", // closes the block above
        "---\ntitle: x\n``|\n---\n\nbody\n", // frontmatter
    ])
    func otherBackticksAreJustTyped(_ marked: String) {
        #expect(backtick(marked) == nil)
    }

    @Test func aSelectionIsJustReplaced() {
        #expect(FenceTyping.backtick(in: "``a", selection: NSRange(location: 2, length: 1)) == nil)
    }

    @Test func backspaceTakesAnEmptyBlocksClosingFenceToo() {
        #expect(delete("a\n\n```|\n```\n\nb\n") == "a\n\n``|\n\nb\n")
        #expect(delete("```|\n```") == "``|")
    }

    @Test(arguments: [
        "```|\ncode\n```\n", "``|\n```\n", "```\ncode\n```|\n", "```\na\n```|\n```\nb\n```\n", "text|\n```\n```\n",
    ])
    func otherBackspacesAreOrdinary(_ marked: String) {
        #expect(delete(marked) == nil)
    }
}

#if canImport(AppKit)
    import AppKit
    import SwiftUI

    /// What the page did while markdown was typed (measured in a window):
    /// lines below moved and came back, or turned into code and back.
    @MainActor
    @Suite(.serialized)
    struct TypingStabilityTests {
        private final class Box { var text = "" }

        private nonisolated(unsafe) static var keepAlive: [Any] = []

        private func editor(
            _ text: String, caret: Int, live: Bool = true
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
            coordinator.parseBudget = .zero
            coordinator.restyle(textView)
            textView.setSelectedRange(NSRange(location: caret, length: 0))
            return (textView, coordinator)
        }

        private func press(_ key: String, in textView: NSTextView) {
            if key == "\n" {
                textView.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            } else {
                textView.insertText(key, replacementRange: textView.selectedRange())
            }
        }

        private let below = "\n\nbelow **b**\n\n- one\n- two\n\n```\nplain block\n```\n\n# End\n"

        /// Nothing below a code block changes at any point while it is typed.
        @Test(arguments: [true, false])
        func typingACodeBlockLeavesTheRestAlone(_ live: Bool) throws {
            let (textView, _) = editor("intro\n\n" + below, caret: 7, live: live)
            let storage = try #require(textView.textStorage)
            let count = (below as NSString).length - 2
            let before = Array(attributeDump(storage).suffix(count))
            for key in ["`", "`", "`", "\n", "x", "\n", "`", "`", "`", "\n", "y"] {
                press(key, in: textView)
                #expect(Array(attributeDump(storage).suffix(count)) == before, "after \(key.debugDescription)")
            }
            #expect(textView.string == "intro\n\n```\nx\n```\ny" + below)
        }

        /// A long note is restyled after a pause: until then the new text
        /// already has its line's font.
        @Test func newTextHasItsFontBeforeTheRestyle() throws {
            let text = String(repeating: "A paragraph of plain words.\n\n", count: 900)
            #expect((text as NSString).length > 20000)
            let empty = (text as NSString).range(of: "\n\n").location + 1
            for caret in [empty, 5] {
                let (textView, _) = editor(text, caret: caret)
                textView.insertText("x", replacementRange: textView.selectedRange())
                let storage = try #require(textView.textStorage)
                let font = storage.attribute(.font, at: caret, effectiveRange: nil) as? NSFont
                #expect(font == MarkdownTheme.default.baseFont, "typed at \(caret)")
            }
        }

        /// The caret coming and going changes a fence's colour, not its height.
        @Test func aFenceKeepsItsRow() {
            let text = "intro\n\n```swift\nlet a = 1\n```\n\nend\n"
            let fence = (text as NSString).range(of: "```swift").location
            func font(caret: Int) -> NSFont? {
                let storage = NSTextStorage(string: text)
                MarkdownHighlighter.highlight(
                    storage, reveal: RevealScope.at(NSRange(location: caret, length: 0), in: text)
                )
                return storage.attribute(.font, at: fence, effectiveRange: nil) as? NSFont
            }
            #expect(font(caret: 0) != nil)
            #expect(font(caret: 0) == font(caret: fence))
        }

        /// Return on the last visible line scrolls by that line, not by half
        /// a page.
        @Test func thePageMovesNoFurtherThanTheCaret() throws {
            let text = String(repeating: "A paragraph of plain words.\n\n", count: 200)
            let (textView, _) = editor(text, caret: 0)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                styleMask: [.titled], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            let scroller = NSScrollView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
            textView.isVerticallyResizable = true
            textView.maxSize = NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude)
            scroller.documentView = textView
            window.contentView?.addSubview(scroller)
            Self.keepAlive.append(contentsOf: [window, scroller] as [Any])
            let layout = try #require(textView.textLayoutManager)
            layout.ensureLayout(for: layout.documentRange)
            let clip = scroller.contentView
            let middle = (text as NSString).length / 2
            let line = (text as NSString).range(
                of: "\n\n", options: [], range: NSRange(location: middle, length: 200)
            ).location + 1
            textView.setSelectedRange(NSRange(location: line, length: 0))
            let caret = try #require(textView.caretRect())
            clip.scroll(to: NSPoint(x: 0, y: caret.maxY + 2 - clip.bounds.height))
            let before = clip.bounds.origin.y
            for _ in 0 ..< 3 {
                press("\n", in: textView)
            }
            let after = try #require(textView.caretRect())
            #expect(after.maxY <= clip.bounds.maxY, "the caret is in view")
            #expect(clip.bounds.origin.y - before < 100, "moved \(clip.bounds.origin.y - before)")
        }

        @Test func backspaceTakesTheFenceBack() {
            let (textView, _) = editor("intro\n\n" + below, caret: 7)
            for key in ["`", "`", "`"] {
                press(key, in: textView)
            }
            #expect(textView.string == "intro\n\n```\n```" + below)
            textView.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
            #expect(textView.string == "intro\n\n``" + below)
        }
    }
#endif
