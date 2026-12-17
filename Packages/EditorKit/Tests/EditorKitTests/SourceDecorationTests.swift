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
            _ text: String, live: Bool, theme: MarkdownTheme = .default
        ) -> (MarkdownTextView, MarkdownEditor.Coordinator) {
            let box = Box()
            box.text = text
            let binding = Binding(get: { box.text }, set: { box.text = $0 })
            let coordinator = MarkdownEditor.Coordinator(text: binding, theme: theme)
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
            // The order that needs the cleared anchor: caret in the table in
            // Live, switch to Source, edit, back to Live, move within the
            // table, then out.
            let (textView, coordinator) = editor(misaligned, live: true)
            caret(textView, coordinator, at: "Ada")
            coordinator.livePreview = false
            coordinator.restyle(textView)
            let cell = (textView.string as NSString).range(of: "Ada")
            textView.insertText("Adam", replacementRange: cell)
            coordinator.restyle(textView)
            caret(textView, coordinator, at: "Adam")
            caret(textView, coordinator, at: "tail")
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

        // MARK: reused (cached) editor

        /// What `makeNSView`'s cached branch and `updateNSView` both do:
        /// the coordinator already carries the new mode and theme.
        @Test func cachedEditorIntoSourceIsFullyRestyledBeforeAnyEdit() throws {
            let (textView, coordinator) = editor(note, live: true)
            let fresh = editor(note, live: false).0
            coordinator.livePreview = false
            #expect(coordinator.restyleIfStale(textView))
            #expect(try attributeDump(#require(textView.textStorage)) == attributeDump(#require(fresh.textStorage)))
            #expect(names(textView).isSubset(of: plain), "\(names(textView))")
        }

        @Test func cachedEditorIntoLiveIsFullyRestyledBeforeAnyEdit() throws {
            let (textView, coordinator) = editor(note, live: false)
            let fresh = editor(note, live: true).0
            coordinator.livePreview = true
            #expect(coordinator.restyleIfStale(textView))
            #expect(try attributeDump(#require(textView.textStorage)) == attributeDump(#require(fresh.textStorage)))
            #expect(decorations.isSubset(of: names(textView)))
        }

        @Test func aFontSizeChangeAcrossTheCachedPathIsApplied() throws {
            let (textView, coordinator) = editor(note, live: true)
            var bigger = MarkdownTheme.default
            bigger.baseFontSize += 6
            let fresh = editor(note, live: true, theme: bigger).0
            coordinator.theme = bigger
            #expect(coordinator.restyleIfStale(textView))
            #expect(try attributeDump(#require(textView.textStorage)) == attributeDump(#require(fresh.textStorage)))
        }

        @Test func aCachedEditorWithNothingChangedIsNotRestyled() {
            let (textView, coordinator) = editor(note, live: true)
            let marker = NSAttributedString.Key("sourceDecorationTestMarker")
            textView.textStorage?.addAttribute(
                marker, value: 1, range: NSRange(location: 0, length: 3)
            )
            #expect(!coordinator.restyleIfStale(textView))
            #expect(textView.textStorage?.attribute(marker, at: 0, effectiveRange: nil) != nil)
        }

        /// Two windows share the coordinator: one's update must not consume
        /// the other's pending change.
        // MARK: the record survives edits

        /// Attribute writes the storage reports while it is listened to.
        private final class AttributeRecorder: NSObject {
            private(set) var edits: [NSRange] = []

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
                edits.append(storage.editedRange)
            }
        }

        @Test func anEditedStorageIsNotStale() throws {
            let (textView, coordinator) = editor(note, live: true)
            let storage = try #require(textView.textStorage)
            storage.replaceCharacters(in: NSRange(location: storage.length, length: 0), with: " more")
            let recorder = AttributeRecorder(storage)
            #expect(!coordinator.restyleIfStale(textView))
            recorder.stop()
            #expect(recorder.edits.isEmpty)
        }

        @Test func aLongNoteKeepsItsWindowedRestyleAfterAnUpdateInTheDebounceWindow() throws {
            let paragraph = "A paragraph of **bold** and `code` words, with a #tag and more text.\n\n"
            let text = String(repeating: paragraph, count: 400)
            #expect((text as NSString).length > 20000)
            let (textView, coordinator) = editor(text, live: true)
            coordinator.parseBudget = .zero // always wait, however fast the parse
            let storage = try #require(textView.textStorage)
            let caret = (text as NSString).length / 2
            textView.setSelectedRange(NSRange(location: caret, length: 0))
            textView.insertText("x", replacementRange: NSRange(location: caret, length: 0))
            if coordinator.text.wrappedValue != textView.string {
                coordinator.textDidChange(Notification(name: NSText.didChangeNotification, object: textView))
            }
            let recorder = AttributeRecorder(storage)
            // updateNSView inside the 150 ms window.
            #expect(!coordinator.restyleIfStale(textView))
            coordinator.restyleAfterEdit(textView)
            recorder.stop()
            let written = recorder.edits.reduce(0) { $0 + $1.length }
            #expect(!recorder.edits.isEmpty)
            #expect(written < storage.length / 2, "wrote \(written) of \(storage.length)")
        }

        @Test func identicalStoragesKeepSeparateRecords() throws {
            let (first, coordinator) = editor(note, live: true)
            let second = MarkdownTextView.makeTextKit2()
            second.string = note
            // Same text, same attributes: nothing but identity tells them apart.
            try second.textStorage?
                .setAttributedString(NSAttributedString(attributedString: #require(first.textStorage)))
            #expect(coordinator.restyleIfStale(second))
            #expect(!coordinator.restyleIfStale(first))
            #expect(!coordinator.restyleIfStale(second))
        }

        @Test func eachStorageIsJudgedOnItsOwnRecord() {
            let (first, coordinator) = editor(note, live: true)
            let second = MarkdownTextView.makeTextKit2()
            second.textContentStorage?.delegate = coordinator
            second.textLayoutManager?.delegate = coordinator
            second.string = note
            coordinator.restyle(second)
            coordinator.livePreview = false
            #expect(coordinator.restyleIfStale(first))
            #expect(coordinator.restyleIfStale(second))
            #expect(!coordinator.restyleIfStale(first))
            #expect(!coordinator.restyleIfStale(second))
        }

        @Test func alignTableCommandIsModeIndependent() {
            let edit = MarkdownEditing.apply(
                .tableAlign, to: misaligned, selection: NSRange(location: 10, length: 0)
            )
            #expect(edit != nil)
        }
    }
#endif
