import Foundation
import UniformTypeIdentifiers

// The editor's own NSTextView/UITextView subclass: owns paste and (macOS)
// drag-and-drop so browser/Word/Mail pastes come in as clean markdown,
// image pastes/drops land in the vault, and a URL pasted over a selection
// becomes a link. The decision ladder never loses a paste — any
// conversion failure falls back to the platform's default paste.
//
// `MarkdownEditor.makeNSView`/`makeUIView` construct this type in place
// of the stock text view (and it's what `SharedEditorCache` reuses on
// macOS), so paste/drop behavior travels with the cached view.
#if canImport(AppKit)
    import AppKit

    public final class MarkdownTextView: NSTextView {
        /// The editor's own undo history, returned by the coordinator's `undoManager(for:)`
        /// (see `MarkdownEditor.Coordinator.replaceTextFromOutside`).
        let editorUndoManager = UndoManager()

        /// nil = image import off (the default until the app wires it).
        /// Set by `MarkdownEditor` from its own `importAttachments` param.
        public var importAttachments: (([AttachmentDrop]) async -> [String])?

        /// Caps the text column: wider than this, the view pads both sides
        /// with `textContainerInset` so the text stays this wide and centred.
        /// nil = the stock 16 pt inset (the text fills the view). The gutters
        /// stay inside the view, so clicks there still focus the editor and
        /// the fold-margin and image hit tests (which subtract the inset)
        /// keep working.
        public var maxTextWidth: CGFloat? {
            didSet {
                guard maxTextWidth != oldValue else { return }
                applyColumnInset()
            }
        }

        /// Side inset for a view `viewWidth` wide: 16 pt, or whatever centres
        /// a `maxTextWidth` column (rounded down so the column is never
        /// squeezed by a fractional point).
        static func horizontalInset(viewWidth: CGFloat, maxTextWidth: CGFloat?) -> CGFloat {
            guard let maxTextWidth else { return 16 }
            return max(16, ((viewWidth - maxTextWidth) / 2).rounded(.down))
        }

        #if DEBUG
            /// Debug builds: ⌃⌥⌘D copies this report to the pasteboard, for
            /// reports that reproduce only on the owner's Mac. Set by
            /// `MarkdownEditor`.
            var diagnose: (() -> String)?
            /// How often AppKit delivered each step of a right-click here.
            nonisolated(unsafe) static var rightMouseDownCalls = 0
            nonisolated(unsafe) static var menuForEventCalls = 0
            nonisolated(unsafe) static var linkMonitorRightClicks = 0
            nonisolated(unsafe) static var linkMenusShown = 0

            override public func rightMouseDown(with event: NSEvent) {
                Self.rightMouseDownCalls += 1
                super.rightMouseDown(with: event)
            }

            override public func performKeyEquivalent(with event: NSEvent) -> Bool {
                let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if modifiers == [.control, .option, .command], event.keyCode == 2,
                   window?.firstResponder === self, let diagnose {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(diagnose(), forType: .string)
                    NSSound.beep()
                    return true
                }
                return super.performKeyEquivalent(with: event)
            }
        #endif

        /// The items a right-click at a character index puts above the
        /// standard context menu (the editor's Open Link / Open “Note”).
        /// Set by `MarkdownEditor`; nil or an empty result = standard menu.
        var linkMenuItems: ((Int, NSTextView) -> [NSMenuItem])?

        /// Right-click: the standard menu, with the link items on top. The
        /// index comes from `characterIndexForInsertion(at:)`, the lookup the
        /// ⌘-click wikilink monitor uses, so both find the same link. The
        /// menu is copied before items go in: AppKit may hand back a shared
        /// menu, and items must not pile up across right-clicks.
        override public func menu(for event: NSEvent) -> NSMenu? {
            #if DEBUG
                Self.menuForEventCalls += 1
            #endif
            let standard = super.menu(for: event)
            let point = convert(event.locationInWindow, from: nil)
            guard let linkMenuItems, bounds.contains(point) else { return standard }
            let items = linkMenuItems(characterIndexForInsertion(at: point), self)
            guard !items.isEmpty else { return standard }
            let menu = (standard?.copy() as? NSMenu) ?? NSMenu()
            for (position, item) in items.enumerated() {
                menu.insertItem(item, at: position)
            }
            if menu.items.count > items.count {
                menu.insertItem(.separator(), at: items.count)
            }
            return menu
        }

        override public func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            // With no cap the inset is whatever the owner set (the editor
            // uses 16); only a capped column recomputes on every resize.
            if maxTextWidth != nil {
                applyColumnInset()
            }
        }

        /// Typing, and every edit command that goes through here. New text
        /// takes the look of its line at once (the restyle may come later),
        /// and a typed code fence brings its closing line along.
        override public func insertText(_ string: Any, replacementRange: NSRange) {
            let coordinator = delegate as? MarkdownEditor.Coordinator
            let target = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
            if let storage = textStorage, let coordinator {
                typingAttributes = MarkdownHighlighter.typingAttributes(
                    in: storage, at: target.location, theme: coordinator.theme
                )
            }
            if coordinator != nil, string as? String == "`", target == selectedRange(), !hasMarkedText(),
               let edit = FenceTyping.backtick(in: self.string, selection: target) {
                scrollingNoFurtherThanTheCaret {
                    super.insertText(edit.replacement, replacementRange: edit.range)
                    setSelectedRange(edit.selection)
                }
                return
            }
            // An edit away from the caret (a ticked checkbox, a re-aligned
            // table) is no reason to scroll to it.
            guard target == selectedRange() else {
                super.insertText(string, replacementRange: replacementRange)
                return
            }
            scrollingNoFurtherThanTheCaret {
                super.insertText(string, replacementRange: replacementRange)
            }
        }

        // MARK: - Holding the page still

        /// How far `keepingCaretInPlace` moved the page during one insertion.
        private var placeShift: CGFloat = 0

        /// The caret's line in view coordinates.
        func caretRect() -> NSRect? {
            guard let layout = textLayoutManager, let content = layout.textContentManager,
                  let location = content.location(
                      content.documentRange.location, offsetBy: selectedRange().location
                  )
            else { return nil }
            var rect: NSRect?
            layout.enumerateTextSegments(
                in: NSTextRange(location: location), type: .standard, options: [.rangeNotRequired]
            ) { _, frame, _, _ in
                rect = frame
                return false
            }
            let origin = textContainerOrigin
            return rect?.offsetBy(dx: origin.x, dy: origin.y)
        }

        /// The caret's rect when its line is in view.
        private func visibleCaretRect(in clip: NSClipView) -> NSRect? {
            guard let caret = caretRect(), caret.maxY > clip.bounds.minY, caret.minY < clip.bounds.maxY
            else { return nil }
            return caret
        }

        private func scrollPage(_ clip: NSClipView, to y: CGFloat) {
            let wanted = NSRect(origin: NSPoint(x: clip.bounds.origin.x, y: y), size: clip.bounds.size)
            let target = clip.constrainBoundsRect(wanted).origin
            guard abs(target.y - clip.bounds.origin.y) >= 0.5 else { return }
            clip.scroll(to: target)
            enclosingScrollView?.reflectScrolledClipView(clip)
        }

        /// Runs an insertion and shows the caret with the smallest scroll
        /// that does. AppKit centres a caret that leaves the visible area, so
        /// Return on the last visible line threw the page up half a screen.
        /// A caret that was out of view before keeps AppKit's scroll.
        private func scrollingNoFurtherThanTheCaret(_ insert: () -> Void) {
            guard let clip = enclosingScrollView?.contentView, visibleCaretRect(in: clip) != nil else {
                insert()
                return
            }
            let before = clip.bounds.origin.y
            // A completion inserts from within an insertion.
            let outerShift = placeShift
            placeShift = 0
            insert()
            let shift = placeShift
            placeShift += outerShift
            guard let caret = caretRect() else { return }
            let margin = textContainerInset.height
            let insets = clip.contentInsets
            var y = before + shift
            y = max(y, caret.maxY + margin - (clip.bounds.height - insets.bottom))
            y = min(y, caret.minY - margin - insets.top)
            scrollPage(clip, to: y)
        }

        /// Runs a restyle and puts the caret's line back where it was on
        /// screen. Restyling many lines makes TextKit estimate the heights
        /// above the visible area afresh, which moved the page by hundreds of
        /// points. Nothing to hold when the caret is out of view.
        func keepingCaretInPlace(_ restyle: () -> Void) {
            guard let clip = enclosingScrollView?.contentView, let before = visibleCaretRect(in: clip) else {
                restyle()
                return
            }
            let origin = clip.bounds.origin.y
            restyle()
            textLayoutManager?.textViewportLayoutController.layoutViewport()
            guard let after = caretRect() else { return }
            let y = origin + after.minY - before.minY
            // A point or two is the line's own new font, not the page moving.
            guard abs(y - origin) >= 4 else { return }
            placeShift += y - origin
            scrollPage(clip, to: y)
        }

        private func applyColumnInset() {
            let width = Self.horizontalInset(viewWidth: frame.width, maxTextWidth: maxTextWidth)
            // Setting the inset can resize the view, which lands back here:
            // only a real change may proceed.
            guard textContainerInset.width != width else { return }
            textContainerInset = NSSize(width: width, height: textContainerInset.height)
        }

        override public init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
            super.init(frame: frameRect, textContainer: container)
            // Default NSTextView drag registration already covers plain
            // text; add file URLs and raw image data so Finder image
            // drags and screenshot drags are offered to us at all.
            registerForDraggedTypes(registeredDraggedTypes + [.fileURL, .tiff, .png])
        }

        @available(*, unavailable)
        public required init?(coder _: NSCoder) {
            fatalError("init(coder:) is not used by MarkdownEditor")
        }

        /// The TextKit 2 stack this view was built on. The view's public
        /// accessors reach it through weak links (container →
        /// layoutManager → contentManager), so the factory parks a strong
        /// reference here to keep the storage alive.
        private var ownedContentStorage: NSTextContentStorage?

        /// TextKit 2 construction. NSTextView's `usingTextLayoutManager`
        /// convenience initializer is not inherited by subclasses, so this
        /// builds the same stack that initializer does — fresh storage →
        /// layout manager → container — and adopts the container before it
        /// ever belongs to another view. (Adopting a container swapped off
        /// an existing view leaves that view as the render target: notes
        /// opened blank.)
        public static func makeTextKit2() -> MarkdownTextView {
            let contentStorage = NSTextContentStorage()
            let layoutManager = NSTextLayoutManager()
            contentStorage.addTextLayoutManager(layoutManager)
            contentStorage.primaryTextLayoutManager = layoutManager
            let container = NSTextContainer(
                size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
            )
            layoutManager.textContainer = container
            let view = MarkdownTextView(frame: .zero, textContainer: container)
            view.ownedContentStorage = contentStorage
            return view
        }

        // MARK: - Paste decision ladder

        override public func paste(_ sender: Any?) {
            let pasteboard = NSPasteboard.general
            if handleImagePaste(pasteboard) {
                return
            }

            let selectionRange = selectedRange()
            let plain = pasteboard.string(forType: .string)

            if let plain, !plain.isEmpty, selectionRange.length > 0 {
                let selectedText = (string as NSString).substring(with: selectionRange)
                if let wrapped = RichPaste.linkWrapping(selection: selectedText, pasted: plain) {
                    insertMarkdown(wrapped, replacing: selectionRange)
                    return
                }
            }

            if let plain, !plain.isEmpty, RichPaste.isProbablyMarkdown(plain) {
                super.paste(sender)
                return
            }

            if let converted = convertRichPasteboard(pasteboard) {
                insertMarkdown(converted, replacing: selectionRange)
                return
            }

            // Never lose a paste: no plain string, no convertible rich
            // flavor, and no image — hand it to AppKit's own paste.
            super.paste(sender)
        }

        // "Paste and Match Style" (`pasteAsPlainText:`) is intentionally
        // NOT overridden — the default implementation already inserts the
        // raw plain pasteboard string unmodified, which is the user's
        // escape hatch out of markdown conversion.

        private func convertRichPasteboard(_ pasteboard: NSPasteboard) -> String? {
            let candidates: [(NSPasteboard.PasteboardType, NSAttributedString.DocumentType)] = [
                (.html, .html), (.rtf, .rtf), (.rtfd, .rtfd),
            ]
            for (type, documentType) in candidates {
                guard let data = pasteboard.data(forType: type) else { continue }
                guard let attributed = try? NSAttributedString(
                    data: data,
                    options: [.documentType: documentType, .characterEncoding: String.Encoding.utf8.rawValue],
                    documentAttributes: nil
                ) else { continue }
                let markdown = RichPaste.markdown(fromAttributed: attributed)
                if !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return markdown
                }
            }
            return nil
        }

        // MARK: - Image paste

        private func handleImagePaste(_ pasteboard: NSPasteboard) -> Bool {
            guard let importAttachments else { return false }
            let drops = imageAttachmentDrops(from: pasteboard)
            guard !drops.isEmpty else { return false }
            let target = selectedRange()
            Task { [weak self] in
                let paths = await importAttachments(drops)
                await MainActor.run {
                    self?.insertImageMarkdown(paths, drops: drops, replacing: target)
                }
            }
            return true
        }

        private func imageAttachmentDrops(from pasteboard: NSPasteboard) -> [AttachmentDrop] {
            if let urls = pasteboard.readObjects(
                forClasses: [NSURL.self],
                options: [.urlReadingContentsConformToTypes: [UTType.image.identifier]]
            ) as? [URL], !urls.isEmpty {
                return urls.map { AttachmentDrop(source: .fileURL($0), suggestedName: $0.lastPathComponent) }
            }
            // Raw bitmap data only counts when no text flavor rides along:
            // Office apps put a TIFF rendition next to their string/RTF/HTML,
            // and importing that would hijack a text paste into an image.
            // A bare screenshot (TIFF only) still imports.
            let hasTextFlavor = pasteboard.string(forType: .string) != nil
                || pasteboard.data(forType: .html) != nil
                || pasteboard.data(forType: .rtf) != nil
            if !hasTextFlavor,
               let data = pasteboard.data(forType: .tiff) ?? pasteboard.data(forType: .png) {
                return [AttachmentDrop(source: .data(data), suggestedName: "pasted-image.png")]
            }
            return []
        }

        private func containsImportableImage(_ pasteboard: NSPasteboard) -> Bool {
            !imageAttachmentDrops(from: pasteboard).isEmpty
        }

        // MARK: - Drag and drop

        override public func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
            if importAttachments != nil, containsImportableImage(sender.draggingPasteboard) {
                return .copy
            }
            return super.draggingEntered(sender)
        }

        override public func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
            if importAttachments != nil, containsImportableImage(sender.draggingPasteboard) {
                return .copy
            }
            return super.draggingUpdated(sender)
        }

        override public func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
            let pasteboard = sender.draggingPasteboard
            guard let importAttachments else { return super.performDragOperation(sender) }
            let drops = imageAttachmentDrops(from: pasteboard)
            // Non-image files (or no importer wired) fall through to
            // whatever NSTextView already does with a drag.
            guard !drops.isEmpty else { return super.performDragOperation(sender) }
            let dropPoint = convert(sender.draggingLocation, from: nil)
            let index = characterIndexForInsertion(at: dropPoint)
            let target = NSRange(location: index, length: 0)
            Task { [weak self] in
                let paths = await importAttachments(drops)
                await MainActor.run {
                    self?.insertImageMarkdown(paths, drops: drops, replacing: target)
                }
            }
            return true
        }

        // MARK: - Shared insertion

        /// One undo group per paste/drop — `insertText(_:replacementRange:)`
        /// is the same entry point normal typing uses, so it fires the
        /// delegate's `textDidChange` and registers exactly one undo step.
        private func insertMarkdown(_ markdown: String, replacing range: NSRange) {
            guard NSMaxRange(range) <= (string as NSString).length else { return }
            insertText(markdown, replacementRange: range)
        }

        /// `paths` is index-aligned with `drops` — `importAttachments`
        /// returns an empty string for any drop it couldn't import, which
        /// this skips rather than mis-pairing a name with the wrong path.
        private func insertImageMarkdown(_ paths: [String], drops: [AttachmentDrop], replacing range: NSRange) {
            let lines = zip(paths, drops).compactMap { path, drop -> String? in
                guard !path.isEmpty else { return nil }
                return "![\((drop.suggestedName as NSString).deletingPathExtension)](\(path))"
            }
            guard !lines.isEmpty else { return }
            insertMarkdown(lines.joined(separator: "\n\n"), replacing: range)
        }
    }

#else
    import UIKit

    public final class MarkdownUITextView: UITextView {
        /// nil = image import off (the default until the app wires it).
        public var importAttachments: (([AttachmentDrop]) async -> [String])?
        /// Shift-Tab from a hardware keyboard; the editor wires it to the
        /// structure-aware outdent.
        public var onOutdent: (@MainActor () -> Void)?

        override public var keyCommands: [UIKeyCommand]? {
            var commands = super.keyCommands ?? []
            let outdent = UIKeyCommand(
                input: "\t", modifierFlags: .shift, action: #selector(outdentFromKeyboard)
            )
            outdent.wantsPriorityOverSystemBehavior = true
            commands.append(outdent)
            return commands
        }

        @objc private func outdentFromKeyboard() {
            onOutdent?()
        }

        // MARK: - Paste decision ladder

        override public func paste(_ sender: Any?) {
            let pasteboard = UIPasteboard.general
            if handleImagePaste(pasteboard) {
                return
            }

            let range = selectedRange
            let plain = pasteboard.string

            if let plain, !plain.isEmpty, range.length > 0 {
                let selectedText = (text as NSString).substring(with: range)
                if let wrapped = RichPaste.linkWrapping(selection: selectedText, pasted: plain) {
                    insertMarkdown(wrapped, replacing: range)
                    return
                }
            }

            if let plain, !plain.isEmpty, RichPaste.isProbablyMarkdown(plain) {
                super.paste(sender)
                return
            }

            if let converted = convertRichPasteboard(pasteboard) {
                insertMarkdown(converted, replacing: range)
                return
            }

            super.paste(sender)
        }

        private func convertRichPasteboard(_ pasteboard: UIPasteboard) -> String? {
            let candidates: [(String, NSAttributedString.DocumentType)] = [
                (UTType.html.identifier, .html),
                (UTType.rtf.identifier, .rtf),
                (UTType.flatRTFD.identifier, .rtfd),
            ]
            for (type, documentType) in candidates {
                guard let data = pasteboard.data(forPasteboardType: type) else { continue }
                guard let attributed = try? NSAttributedString(
                    data: data,
                    options: [.documentType: documentType, .characterEncoding: String.Encoding.utf8.rawValue],
                    documentAttributes: nil
                ) else { continue }
                let markdown = RichPaste.markdown(fromAttributed: attributed)
                if !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return markdown
                }
            }
            return nil
        }

        // MARK: - Image paste (iOS: paste only — drop stays default per spec)

        private func handleImagePaste(_ pasteboard: UIPasteboard) -> Bool {
            guard let importAttachments else { return false }
            let drops = imageAttachmentDrops(from: pasteboard)
            guard !drops.isEmpty else { return false }
            let target = selectedRange
            Task { [weak self] in
                let paths = await importAttachments(drops)
                await MainActor.run {
                    self?.insertImageMarkdown(paths, drops: drops, replacing: target)
                }
            }
            return true
        }

        private func imageAttachmentDrops(from pasteboard: UIPasteboard) -> [AttachmentDrop] {
            if let data = pasteboard.data(forPasteboardType: UTType.png.identifier) {
                return [AttachmentDrop(source: .data(data), suggestedName: "pasted-image.png")]
            }
            if let data = pasteboard.data(forPasteboardType: UTType.jpeg.identifier) {
                return [AttachmentDrop(source: .data(data), suggestedName: "pasted-image.jpg")]
            }
            if let image = pasteboard.image, let data = image.pngData() {
                return [AttachmentDrop(source: .data(data), suggestedName: "pasted-image.png")]
            }
            return []
        }

        // MARK: - Shared insertion

        /// Direct `textStorage` edits don't fire UITextViewDelegate
        /// automatically (the command-apply path elsewhere in this file
        /// has the same shape) — the manual `textViewDidChange` call is
        /// what re-styles and syncs the text binding.
        func insertMarkdown(_ markdown: String, replacing range: NSRange) {
            guard NSMaxRange(range) <= textStorage.length else { return }
            let previous = textStorage.attributedSubstring(from: range).string
            let insertedLength = (markdown as NSString).length
            textStorage.replaceCharacters(in: range, with: markdown)
            selectedRange = NSRange(location: range.location + insertedLength, length: 0)
            undoManager?.registerUndo(withTarget: self) { target in
                target.insertMarkdown(previous, replacing: NSRange(location: range.location, length: insertedLength))
            }
            delegate?.textViewDidChange?(self)
        }

        /// `paths` is index-aligned with `drops` — `importAttachments`
        /// returns an empty string for any drop it couldn't import, which
        /// this skips rather than mis-pairing a name with the wrong path.
        private func insertImageMarkdown(_ paths: [String], drops: [AttachmentDrop], replacing range: NSRange) {
            let lines = zip(paths, drops).compactMap { path, drop -> String? in
                guard !path.isEmpty else { return nil }
                return "![\((drop.suggestedName as NSString).deletingPathExtension)](\(path))"
            }
            guard !lines.isEmpty else { return }
            insertMarkdown(lines.joined(separator: "\n\n"), replacing: range)
        }
    }
#endif
