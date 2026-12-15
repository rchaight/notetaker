@testable import EditorKit
import Foundation
import Testing

#if canImport(AppKit)
    import AppKit
    import SwiftUI

    /// Spec editor-modes/07: Source draws nothing over the raw syntax, and
    /// leaving an edited table in Source never rewrites it. Live is the
    /// control in every test, so a broken harness cannot pass for a working
    /// gate. Same live-NSTextView pattern as `StableBlockLayoutTests`.
    @Suite(.serialized) @MainActor struct SourceDecorationTests {
        private final class Box {
            var text = ""
        }

        private let note = """
        ---
        title: Example Note
        status: active
        ---

        # Heading

        ```swift
        let x = 1
        ```

        - [ ] ship it #tag @person ?waiting

        > a quoted line

        ---

        ![alt](pic.png)

        | Name | Role |
        | --- | --- |
        | Ada | Engineer |

        tail line
        """

        private let misaligned = """
        intro

        | Name | Role |
        | --- | --- |
        | Ada | Engineer |

        tail
        """

        private func editor(
            _ text: String, live: Bool
        ) -> (MarkdownTextView, MarkdownEditor.Coordinator) {
            let box = Box()
            box.text = text
            let binding = Binding(get: { box.text }, set: { box.text = $0 })
            let coordinator = MarkdownEditor.Coordinator(text: binding, theme: .default)
            coordinator.livePreview = live
            let textView = MarkdownTextView.makeTextKit2()
            textView.frame = NSRect(x: 0, y: 0, width: 520, height: 640)
            textView.textContainer?.size = NSSize(
                width: 520, height: CGFloat.greatestFiniteMagnitude
            )
            textView.textContainerInset = NSSize(width: 16, height: 16)
            textView.delegate = coordinator
            textView.textContentStorage?.delegate = coordinator
            textView.textLayoutManager?.delegate = coordinator
            textView.string = text
            coordinator.restyle(textView)
            return (textView, coordinator)
        }

        /// Every laid-out fragment's concrete type, whole document.
        private func fragmentTypes(_ textView: NSTextView) -> [ObjectIdentifier: String] {
            var types: [ObjectIdentifier: String] = [:]
            guard let layout = textView.textLayoutManager,
                  let content = layout.textContentManager
            else { return types }
            layout.ensureLayout(for: content.documentRange)
            layout.enumerateTextLayoutFragments(
                from: content.documentRange.location, options: [.ensuresLayout]
            ) { fragment in
                types[ObjectIdentifier(type(of: fragment))] = String(describing: type(of: fragment))
                return true
            }
            return types
        }

        private func names(_ textView: NSTextView) -> Set<String> {
            Set(fragmentTypes(textView).values)
        }

        private let plain: Set<String> = ["NSTextLayoutFragment", "HeadingFoldFragment"]

        private let decorations: Set<String> = [
            "CodeCardLayoutFragment", "TagChipLayoutFragment", "QuoteBarLayoutFragment",
            "RuleLayoutFragment", "ImageLayoutFragment", "TableRowLayoutFragment",
            "FrontmatterLayoutFragment",
        ]

        @Test func sourceCreatesNoDecoratingFragment() {
            let (textView, _) = editor(note, live: false)
            let found = names(textView)
            #expect(found.isSubset(of: plain), "\(found)")
        }

        @Test func liveStillDecorates() {
            let (textView, _) = editor(note, live: true)
            let found = names(textView)
            #expect(decorations.isSubset(of: found), "missing \(decorations.subtracting(found))")
        }

        @Test func switchingModesRebuildsTheFragmentsBothWays() {
            let (textView, coordinator) = editor(note, live: true)
            #expect(decorations.isSubset(of: names(textView)))
            coordinator.livePreview = false
            coordinator.restyle(textView)
            #expect(names(textView).isSubset(of: plain), "\(names(textView))")
            coordinator.livePreview = true
            coordinator.restyle(textView)
            let found = names(textView)
            #expect(decorations.isSubset(of: found), "missing \(decorations.subtracting(found))")
        }

        // MARK: table auto-align

        private func caret(_ textView: NSTextView, _ coordinator: MarkdownEditor.Coordinator, at needle: String) {
            let location = (textView.string as NSString).range(of: needle).location
            textView.setSelectedRange(NSRange(location: location, length: 0))
            coordinator.textViewDidChangeSelection(
                Notification(name: NSTextView.didChangeSelectionNotification, object: textView)
            )
        }

        /// Caret into the table, a cell edited, caret out; lets the
        /// asynchronous align hop run.
        private func editTableAndLeave(
            _ textView: MarkdownTextView, _ coordinator: MarkdownEditor.Coordinator
        ) async {
            caret(textView, coordinator, at: "Ada")
            let cell = (textView.string as NSString).range(of: "Ada")
            textView.insertText("Adam", replacementRange: cell)
            coordinator.restyle(textView)
            caret(textView, coordinator, at: "tail")
            for _ in 0 ..< 20 {
                await Task.yield()
            }
            try? await Task.sleep(for: .milliseconds(100))
        }

        @Test func leavingAnEditedTableAlignsInLive() async {
            let (textView, coordinator) = editor(misaligned, live: true)
            await editTableAndLeave(textView, coordinator)
            #expect(textView.string != misaligned.replacingOccurrences(of: "Ada", with: "Adam"))
            #expect(textView.string.contains("| Name | Role     |"), "\(textView.string)")
        }

        @Test func leavingAnEditedTableLeavesSourceAsTyped() async {
            let (textView, coordinator) = editor(misaligned, live: false)
            await editTableAndLeave(textView, coordinator)
            #expect(textView.string == misaligned.replacingOccurrences(of: "Ada", with: "Adam"))
        }

        @Test func aSourceEditIsNotAlignedLaterInLive() async {
            let (textView, coordinator) = editor(misaligned, live: false)
            await editTableAndLeave(textView, coordinator)
            let typed = textView.string
            coordinator.livePreview = true
            coordinator.restyle(textView)
            caret(textView, coordinator, at: "Engineer")
            caret(textView, coordinator, at: "Role")
            caret(textView, coordinator, at: "tail")
            for _ in 0 ..< 20 {
                await Task.yield()
            }
            try? await Task.sleep(for: .milliseconds(100))
            #expect(textView.string == typed)
        }

        @Test func alignTableCommandIsModeIndependent() {
            let edit = MarkdownEditing.apply(
                .tableAlign, to: misaligned, selection: NSRange(location: 10, length: 0)
            )
            #expect(edit != nil)
        }
    }
#endif
