import MarkdownKit
import SwiftUI
import TaskEngine

// TextKit 2 markdown editor with live syntax styling on every keystroke.
// The underlying storage is always the plain CommonMark source — styling is
// attributes only, so the file on disk stays valid markdown.
//
// Everything whose appearance depends on the caret (syntax markers, table
// and thematic-break bodies, frontmatter) is owned by `RevealScope` and
// `MarkdownHighlighter.updateReveal`: a caret move re-applies attributes
// only where the reveal actually flipped, and never re-parses.

/// One full parse of the note plus what the caret path derives from it.
/// Cleared the moment the text changes (and length-checked on use), so the
/// caret path either trusts it or leaves the work to the restyle that the
/// text change already scheduled.
struct EditorParseCache {
    let length: Int
    let styled: [StyledRange]
    let groups: [SyntaxMarkers.MarkerGroup]
    let folds: [NSRange]
}

#if canImport(AppKit)
    import AppKit

    public struct MarkdownEditor: NSViewRepresentable {
        @Binding var text: String
        @Binding var scrollTarget: NSRange?
        @Binding var command: EditorCommandRequest?
        var theme: MarkdownTheme
        var livePreview: Bool
        var focusMode: Bool
        var imageBase: URL?
        var tagCandidates: [String]
        var linkCandidates: [String]
        var mentionCandidates: [String]
        var findSignal: Int
        var importAttachments: (([AttachmentDrop]) async -> [String])?
        /// System continuous spell checking (squiggles + right-click
        /// suggestions + Learn Spelling), filtered so markdown syntax and
        /// task tokens never get flagged.
        var spellChecking: Bool
        /// System grammar checking; macOS only (iOS has spelling alone).
        var grammarChecking: Bool
        /// Autocorrect-as-you-type. OFF by default and by user decision:
        /// silently rewriting `#Amber1` or an identifier is worse than an
        /// underline the user can ignore.
        var autocorrect: Bool
        /// Fires on caret/selection change with the format bar's active
        /// state — never re-parses; reuses the coordinator's style ranges.
        var onSelectionContext: ((SelectionContext) -> Void)?
        /// Fires with an image fragment's raw markdown source when the user
        /// clicks a rendered thumbnail.
        var onOpenAttachment: ((String) -> Void)?
        /// Fires when the user ⌘-clicks a `[[wikilink]]` (Source and Live
        /// alike). A plain click still just places the caret.
        var onOpenWikilink: ((Wikilink) -> Void)?
        /// Caps the text column at this width, centred in a wider view; nil
        /// fills the view.
        var maxTextWidth: CGFloat?

        public init(
            text: Binding<String>,
            scrollTarget: Binding<NSRange?> = .constant(nil),
            command: Binding<EditorCommandRequest?> = .constant(nil),
            theme: MarkdownTheme = .default,
            livePreview: Bool = true,
            focusMode: Bool = false,
            imageBase: URL? = nil,
            tagCandidates: [String] = [],
            linkCandidates: [String] = [],
            mentionCandidates: [String] = [],
            findSignal: Int = 0,
            importAttachments: (([AttachmentDrop]) async -> [String])? = nil,
            spellChecking: Bool = true,
            grammarChecking: Bool = true,
            autocorrect: Bool = false,
            onSelectionContext: ((SelectionContext) -> Void)? = nil,
            onOpenAttachment: ((String) -> Void)? = nil,
            onOpenWikilink: ((Wikilink) -> Void)? = nil,
            maxTextWidth: CGFloat? = nil
        ) {
            _text = text
            _scrollTarget = scrollTarget
            _command = command
            self.theme = theme
            self.livePreview = livePreview
            self.focusMode = focusMode
            self.imageBase = imageBase
            self.tagCandidates = tagCandidates
            self.linkCandidates = linkCandidates
            self.mentionCandidates = mentionCandidates
            self.findSignal = findSignal
            self.importAttachments = importAttachments
            self.spellChecking = spellChecking
            self.grammarChecking = grammarChecking
            self.autocorrect = autocorrect
            self.onSelectionContext = onSelectionContext
            self.onOpenAttachment = onOpenAttachment
            self.onOpenWikilink = onOpenWikilink
            self.maxTextWidth = maxTextWidth
        }

        /// The flags as one value — what the coordinator diffs.
        var proofing: ProofingFlags {
            ProofingFlags(spelling: spellChecking, grammar: grammarChecking, autocorrect: autocorrect)
        }

        /// One cached editor per process: tab switches tear the SwiftUI
        /// view down and rebuilding NSTextView + a full restyle cost a
        /// visible beat (user-reported). Reuse skips both when the text
        /// hasn't changed. A second window (cache occupied) builds fresh.
        @MainActor
        enum SharedEditorCache {
            static var scrollView: NSScrollView?
            static var coordinator: Coordinator?
        }

        public func makeCoordinator() -> Coordinator {
            if let cached = SharedEditorCache.coordinator {
                cached.text = $text
                cached.theme = theme
                return cached
            }
            let coordinator = Coordinator(text: $text, theme: theme)
            SharedEditorCache.coordinator = coordinator
            return coordinator
        }

        public func makeNSView(context: Context) -> NSScrollView {
            if let cached = SharedEditorCache.scrollView,
               cached.superview == nil, cached.window == nil,
               let textView = cached.documentView as? MarkdownTextView,
               context.coordinator === SharedEditorCache.coordinator {
                context.coordinator.livePreview = livePreview
                context.coordinator.focusMode = focusMode
                context.coordinator.imageBase = imageBase
                context.coordinator.tagCandidates = tagCandidates
                context.coordinator.linkCandidates = linkCandidates
                context.coordinator.mentionCandidates = mentionCandidates
                textView.importAttachments = importAttachments
                textView.maxTextWidth = maxTextWidth
                var textSwapped = false
                if textView.string != text {
                    context.coordinator.replaceTextFromOutside(text, in: textView)
                    textSwapped = true
                } else {
                    // `makeCoordinator` already overwrote the theme, so
                    // compare against what this storage was styled with.
                    context.coordinator.restyleIfStale(textView)
                }
                context.coordinator.applyProofing(proofing, to: textView, recheck: textSwapped)
                // `dismantleNSView` removed them; a reused view needs its clicks back.
                context.coordinator.installClickMonitors(for: textView)
                return cached
            }
            // Construct the subclass on its own fresh TextKit 2 stack. The
            // earlier factory-then-swap approach reattached the stock
            // view's text container to a new view, but the layout manager
            // kept rendering into the detached original — notes opened
            // blank (user-reported).
            let textView = MarkdownTextView.makeTextKit2()
            textView.minSize = .zero
            textView.maxSize = NSSize(
                width: CGFloat.greatestFiniteMagnitude,
                height: CGFloat.greatestFiniteMagnitude
            )
            textView.isVerticallyResizable = true
            let scrollView = NSScrollView()
            scrollView.hasVerticalScroller = true
            scrollView.documentView = textView
            textView.importAttachments = importAttachments
            textView.delegate = context.coordinator
            textView.linkMenuItems = { [weak coordinator = context.coordinator] index, view in
                coordinator?.linkMenuItems(at: index, in: view) ?? []
            }
            #if DEBUG
                textView.diagnose = { [weak coordinator = context.coordinator, weak textView] in
                    guard let coordinator, let textView else { return "" }
                    return coordinator.diagnostics(for: textView)
                }
            #endif
            textView.allowsUndo = true
            textView.isRichText = false
            textView.usesFindBar = true
            textView.isAutomaticQuoteSubstitutionEnabled = false
            textView.isAutomaticDashSubstitutionEnabled = false
            // Apple Writing Tools (proofread/rewrite/summarize) — free on
            // TextKit 2; .complete allows full inline rewrites.
            textView.writingToolsBehavior = .complete
            textView.textContainerInset = NSSize(width: 16, height: 16)
            // Past this width the inset grows to centre a fixed-width column
            // (the fold-margin and image hit tests already subtract it).
            textView.maxTextWidth = maxTextWidth
            textView.drawsBackground = true
            textView.backgroundColor = theme.editorBackground
            scrollView.drawsBackground = false
            textView.insertionPointColor = theme.accentColor
            // Checkbox toggles ride on .link — the system's blue underline
            // must not restyle them (theme attributes already do).
            textView.linkTextAttributes = [.cursor: NSCursor.pointingHand]
            textView.selectedTextAttributes = [.backgroundColor: theme.selectionBackground]
            // Hard-wrap to the view: long lines must never widen the
            // window (SwiftUI windows grow to content ideal width).
            textView.isHorizontallyResizable = false
            textView.textContainer?.widthTracksTextView = true
            textView.autoresizingMask = [.width]
            scrollView.hasHorizontalScroller = false
            textView.string = text
            // Display-only glyph rendering (• bullets, ○/● check bubbles).
            textView.textContentStorage?.delegate = context.coordinator
            // Custom fragment drawing (blockquote accent bar).
            textView.textLayoutManager?.delegate = context.coordinator
            // Margin clicks fold/unfold headings. A click gesture cannot
            // work here: NSTextView's mouseDown runs a modal tracking loop
            // that swallows the mouseUp, so recognition never completes. A
            // local monitor sees the mouseDown before dispatch and consumes
            // it for margin clicks on heading lines only.
            context.coordinator.installFoldClickMonitor(for: textView)
            // Expanded chevrons draw hover-only — track the pointer so the
            // hovered heading line can reveal its ▾.
            textView.addTrackingArea(NSTrackingArea(
                rect: .zero,
                options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                owner: context.coordinator,
                userInfo: nil
            ))
            context.coordinator.hoverTextView = textView
            context.coordinator.livePreview = livePreview
            context.coordinator.focusMode = focusMode
            context.coordinator.imageBase = imageBase
            context.coordinator.tagCandidates = tagCandidates
            context.coordinator.linkCandidates = linkCandidates
            context.coordinator.mentionCandidates = mentionCandidates
            context.coordinator.restyle(textView)
            context.coordinator.applyProofing(proofing, to: textView, recheck: true)
            if SharedEditorCache.scrollView == nil {
                SharedEditorCache.scrollView = scrollView
            }
            return scrollView
        }

        /// The image and wikilink click monitors are app-wide (`NSEvent` local monitors), so
        /// they come off when the editor leaves the window. A cached view reinstalls them in
        /// `makeNSView`.
        ///
        /// An editor that is not the cached one (a second window's) is never shown again, so its
        /// undo history goes with it: the history lives on the text view, and its actions must
        /// not be what keeps a closed window's editor in memory.
        public static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
            coordinator.removeClickMonitors()
            if scrollView !== SharedEditorCache.scrollView,
               let textView = scrollView.documentView as? MarkdownTextView {
                textView.editorUndoManager.removeAllActions()
            }
        }

        public func updateNSView(_ scrollView: NSScrollView, context: Context) {
            guard let textView = scrollView.documentView as? NSTextView else { return }
            (textView as? MarkdownTextView)?.importAttachments = importAttachments
            (textView as? MarkdownTextView)?.maxTextWidth = maxTextWidth
            context.coordinator.theme = theme
            context.coordinator.livePreview = livePreview
            context.coordinator.focusMode = focusMode
            context.coordinator.imageBase = imageBase
            context.coordinator.tagCandidates = tagCandidates
            context.coordinator.linkCandidates = linkCandidates
            context.coordinator.mentionCandidates = mentionCandidates
            context.coordinator.onSelectionContext = onSelectionContext
            context.coordinator.onOpenAttachment = onOpenAttachment
            context.coordinator.onOpenWikilink = onOpenWikilink
            var textSwapped = false
            if textView.string != text {
                context.coordinator.replaceTextFromOutside(text, in: textView)
                textSwapped = true
            } else {
                context.coordinator.restyleIfStale(textView)
            }
            // Replacing the whole string (switching notes) resets the
            // layout manager's spelling annotations, and nothing the user
            // did asks for them back — so re-check after the swap, not
            // just when a settings toggle changed a flag.
            context.coordinator.applyProofing(proofing, to: textView, recheck: textSwapped)
            if let target = scrollTarget,
               NSMaxRange(target) <= (textView.string as NSString).length {
                textView.scrollRangeToVisible(target)
                textView.setSelectedRange(NSRange(location: target.location, length: 0))
                Task { @MainActor in scrollTarget = nil }
            }
            // ⌘F: pop the native find bar (one-shot by signal) and start
            // our own bold match highlighting — NSTextFinder's colors are
            // not customizable, so we tint every match ourselves from the
            // system find pasteboard while the bar is open.
            if findSignal != context.coordinator.lastFindSignal {
                context.coordinator.lastFindSignal = findSignal
                let item = NSMenuItem()
                item.tag = NSTextFinder.Action.showFindInterface.rawValue
                textView.window?.makeFirstResponder(textView)
                textView.performTextFinderAction(item)
                context.coordinator.startFindWatcher(textView)
            }
            // One-shot by token: text mutation re-enters this method before
            // the async binding clear lands — un-stamped commands loop the
            // main thread forever (44s hang, user-reported).
            if let pending = command, context.coordinator.lastCommandID != pending.id {
                context.coordinator.lastCommandID = pending.id
                if let edit = MarkdownEditing.apply(
                    pending.command, to: textView.string, selection: textView.selectedRange()
                ) {
                    textView.insertText(edit.replacement, replacementRange: edit.range)
                    textView.setSelectedRange(edit.selection)
                }
                Task { @MainActor in command = nil }
            }
        }

        @MainActor
        public final class Coordinator: NSObject, NSTextViewDelegate, @preconcurrency NSTextContentStorageDelegate,
            @preconcurrency NSTextLayoutManagerDelegate {
            var text: Binding<String>
            var theme: MarkdownTheme
            var livePreview = true
            var focusMode = false
            var imageBase: URL?
            var tagCandidates: [String] = []
            var linkCandidates: [String] = []
            var mentionCandidates: [String] = []
            var codeRegions: [CodeCardRegions.Region] = []
            var tableRegions: [TableGrid.Region] = []
            var tagChipRanges: [(range: NSRange, color: PlatformColor)] = []
            var foldedKeys: Set<String> = []
            var headingInfos: [HeadingFolding.HeadingInfo] = []
            var hoveredHeadingKey: String?
            weak var hoverTextView: NSTextView?
            var frontmatterLength = 0
            var lastCommandID: UUID?
            var lastFindSignal = 0
            var lastTextLength = 0
            var findWatcher: Task<Void, Never>?
            var lastFindTerm = ""
            var onSelectionContext: ((SelectionContext) -> Void)?
            var onOpenAttachment: ((String) -> Void)?
            var onOpenWikilink: ((Wikilink) -> Void)?
            /// Style ranges from the last restyle pass — SelectionContext
            /// reuses these on every caret move instead of re-parsing.
            private var currentStyledRanges: [StyledRange] = []
            /// The last full parse; caret moves reuse it instead of parsing.
            private var parseCache: EditorParseCache?
            /// The reveal the storage's attributes currently reflect.
            private var revealScope: RevealScope?
            /// The styled state the storage holds, so a text edit restyles
            /// only what it changed.
            private let styledStorage = StyledStorage()
            private var lastPublishedContext: SelectionContext?
            private var imageClickMonitor: Any?
            private var wikilinkClickMonitor: Any?
            private var linkMenuMonitor: Any?
            private var lastCursorLine: NSRange?
            private var pendingRestyle: Task<Void, Never>?
            /// What the text view's proofing flags were last set to — the
            /// diff that decides whether a re-check is owed.
            private var appliedProofing: ProofingFlags?
            /// Exclusion spans for the text as of the last parse. Cleared
            /// whenever the parse is, so `didCheckTextIn` (which can fire
            /// several times per typed word) doesn't recompute them.
            private var exclusionCache: (length: Int, ranges: [NSRange])?

            /// Above this size, a note whose parse takes longer than
            /// `parseBudget` is restyled after a typing pause, so typing never
            /// waits on a full re-parse. Until then the new text is only
            /// approximately styled, which shows; so the size alone does not
            /// decide.
            private static let debounceThresholdUTF16 = 20000
            /// One 60 Hz frame. Tests set it to force either path.
            var parseBudget: Duration = .milliseconds(16)
            private var lastParseTime: Duration = .zero

            init(text: Binding<String>, theme: MarkdownTheme) {
                self.text = text
                self.theme = theme
                super.init()
                styledStorage.onEdit = { [weak self] edit in
                    self?.charactersEdited(edit)
                }
            }

            /// The editor's own undo manager, not the window's: the window's is shared with every
            /// other field in the window, and a cached editor that is off screen has no window at
            /// all, so its history could be neither cleared alone nor cleared at the moment of a
            /// swap. It lives on the text view (per view, because a second window shares this
            /// coordinator but must not share ⌘Z with the first; freed with the view). Any other
            /// text view falls back to the window's.
            public func undoManager(for view: NSTextView) -> UndoManager? {
                (view as? MarkdownTextView)?.editorUndoManager ?? view.window?.undoManager
            }

            /// Replaces the whole text of the view with text that did NOT come from typing: the
            /// app swapped the note (another note, or an automatic edit such as a meeting link).
            /// Typing never lands here, because every keystroke is pushed into the binding first,
            /// so the view and the binding already agree.
            ///
            /// `NSTextView.string = …` registers no undo of its own and leaves the existing undo
            /// stack in place, and those entries hold ranges and substrings of the OLD text; the
            /// next ⌘Z would apply them to the new text. So the history is dropped with the swap:
            /// there is nothing coherent left to undo. The editor's own undo manager exists with
            /// or without a window, so this happens at once, and nothing else in the window loses
            /// its history.
            ///
            /// An input-method composition in progress is dropped by the assignment itself, which
            /// reports the NEW text to `textDidChange`. Never `unmarkText()` first: that commits
            /// the composition and reports the OLD text plus it, which the binding would save
            /// into the note that is now open.
            func replaceTextFromOutside(_ text: String, in textView: NSTextView) {
                textView.string = text
                undoManager(for: textView)?.removeAllActions()
                restyle(textView)
            }

            /// A full pass: anything that is not a text edit (mode, theme,
            /// folds, a swapped note, the first styling).
            func restyle(_ textView: NSTextView) {
                restyle(textView, afterEdit: false)
            }

            /// Everything that decides how a storage is styled: the mode,
            /// focus mode and the theme fields the attributes depend on.
            struct StyleKey: Equatable {
                var livePreview: Bool
                var focusMode: Bool
                var baseFontSize: CGFloat
                var fontDesign: String
                var headingScale: CGFloat
                var findHighlightName: String
                var textColor: PlatformColor
                var accentColor: PlatformColor
                var codeBackground: PlatformColor
                var secondaryColor: PlatformColor
            }

            private final class StyleKeyBox {
                let key: StyleKey
                init(_ key: StyleKey) {
                    self.key = key
                }
            }

            /// What each text storage was last styled with. The cached
            /// editor and a second window share this coordinator, so the
            /// record is per storage, never a coordinator-wide flag that
            /// the first window to update would consume.
            /// Keyed by identity: NSTextStorage hashes and compares by its
            /// contents, so a default map table would lose the record at
            /// the first keystroke. A storage with no record has never been
            /// styled here and gets a full pass; one that was styled and
            /// then edited keeps its record (the edit path restyles it).
            private let styledWith = NSMapTable<NSTextStorage, StyleKeyBox>(
                keyOptions: [.weakMemory, .objectPointerPersonality], valueOptions: .strongMemory
            )

            var currentStyleKey: StyleKey {
                StyleKey(
                    livePreview: livePreview, focusMode: focusMode,
                    baseFontSize: theme.baseFontSize, fontDesign: theme.fontDesign,
                    headingScale: theme.headingScale, findHighlightName: theme.findHighlightName,
                    textColor: theme.textColor, accentColor: theme.accentColor,
                    codeBackground: theme.codeBackground, secondaryColor: theme.secondaryColor
                )
            }

            /// A full pass when the storage was styled with something other
            /// than what the coordinator wants now (a reused editor, or a
            /// view update). No-op, and false, when nothing differs.
            @discardableResult
            func restyleIfStale(_ textView: NSTextView) -> Bool {
                guard let storage = textView.textStorage,
                      styledWith.object(forKey: storage)?.key != currentStyleKey
                else { return false }
                restyle(textView)
                return true
            }

            /// After a text edit: the same result, written only where the
            /// edit can have changed something.
            func restyleAfterEdit(_ textView: NSTextView) {
                holdingThePage(textView) { restyle(textView, afterEdit: true) }
            }

            private func holdingThePage(_ textView: NSTextView, _ restyle: () -> Void) {
                if let textView = textView as? MarkdownTextView {
                    textView.keepingCaretInPlace(restyle)
                } else {
                    restyle()
                }
            }

            private func restyle(_ textView: NSTextView, afterEdit: Bool) {
                guard let storage = textView.textStorage else { return }
                installClickMonitors(for: textView)
                let source = textView.string
                let cursor = cursorParagraph(textView)
                lastCursorLine = cursor
                let scope = livePreview ? RevealScope.at(textView.selectedRange(), in: source) : nil
                let started = ContinuousClock.now
                let styled = MarkdownHighlighter.parse(source)
                let groups = SyntaxMarkers.markerGroups(in: source, styled: styled)
                lastParseTime = ContinuousClock.now - started
                headingInfos = HeadingFolding.headings(in: source, styled: styled)
                let folds = HeadingFolding.foldRanges(
                    foldedKeys: foldedKeys, in: source, styled: styled
                )
                styledStorage.restyle(
                    storage,
                    theme: theme,
                    to: StyleSnapshot(
                        text: source, styled: styled, groups: groups, folds: folds, reveal: scope
                    ),
                    afterEdit: afterEdit,
                    dimOutside: focusMode ? cursor : nil
                )
                codeRegions = CodeCardRegions.regions(in: textView.string, styled: styled)
                tableRegions = TableGrid.regions(in: textView.string, styled: styled)
                parseCache = EditorParseCache(
                    length: (source as NSString).length, styled: styled, groups: groups, folds: folds
                )
                revealScope = scope
                tagChipRanges = styled.compactMap { item in
                    switch item.kind {
                    case let .tag(name):
                        (item.range, MarkdownTheme.tagColor(name))
                    case .mention:
                        (item.range, MarkdownTheme.mentionColor)
                    case let .kindToken(kind):
                        (item.range, MarkdownTheme.kindColor(kind))
                    default:
                        nil
                    }
                }
                frontmatterLength = MarkdownDocument(source: textView.string).bodyUTF16Offset
                currentStyledRanges = styled
                exclusionCache = nil
                styledWith.setObject(StyleKeyBox(currentStyleKey), forKey: storage)
                publishSelectionContext(for: textView)
            }

            private func scheduleRestyle(_ textView: NSTextView) {
                pendingRestyle?.cancel()
                // The text moved: the cached parse no longer describes it,
                // so the caret path must not build on it.
                parseCache = nil
                exclusionCache = nil
                guard (textView.string as NSString).length > Self.debounceThresholdUTF16,
                      lastParseTime > parseBudget
                else {
                    restyleAfterEdit(textView)
                    return
                }
                pendingRestyle = Task { [weak self, weak textView] in
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled, let self, let textView else { return }
                    restyleAfterEdit(textView)
                }
            }

            /// The storage's characters changed (its restyle comes later).
            /// The cached parse is void at once, also for an edit that keeps
            /// the length, and the layout positions move with the text: a
            /// windowed restyle does not lay out the lines below again.
            private func charactersEdited(_ edit: EditDelta) {
                parseCache = nil
                guard edit.changeInLength != 0 else { return }
                codeRegions = edit.moved(codeRegions)
                tableRegions = edit.moved(tableRegions)
                tagChipRanges = edit.moved(tagChipRanges)
                headingInfos = edit.moved(headingInfos)
                frontmatterLength = edit.moved(frontmatterLength: frontmatterLength)
            }

            private func cursorParagraph(_ textView: NSTextView) -> NSRange {
                let ns = textView.string as NSString
                let selection = textView.selectedRange()
                let location = min(selection.location, ns.length)
                return ns.paragraphRange(for: NSRange(location: location, length: 0))
            }

            /// Polls the find pasteboard while the find bar is visible and
            /// paints all matches in the theme's find color; closing the
            /// bar restyles clean and stops the watcher.
            func startFindWatcher(_ textView: NSTextView) {
                findWatcher?.cancel()
                lastFindTerm = ""
                findWatcher = Task { [weak self, weak textView] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .milliseconds(350))
                        guard let self, let textView else { return }
                        let visible = textView.enclosingScrollView?.isFindBarVisible ?? false
                        let term = visible
                            ? (NSPasteboard(name: .findPboard).string(forType: .string) ?? "")
                            : ""
                        if term != lastFindTerm {
                            lastFindTerm = term
                            restyle(textView)
                            if !term.isEmpty {
                                highlightFindMatches(term, in: textView)
                            }
                        }
                        if !visible, lastFindTerm.isEmpty {
                            return
                        }
                    }
                }
            }

            private func highlightFindMatches(_ term: String, in textView: NSTextView) {
                guard let storage = textView.textStorage else { return }
                let ns = textView.string as NSString
                var searchRange = NSRange(location: 0, length: ns.length)
                storage.beginEditing()
                while true {
                    let found = ns.range(
                        of: term, options: [.caseInsensitive], range: searchRange
                    )
                    guard found.location != NSNotFound else { break }
                    storage.addAttribute(
                        .backgroundColor, value: theme.findHighlightColor, range: found
                    )
                    let next = NSMaxRange(found)
                    guard next < ns.length else { break }
                    searchRange = NSRange(location: next, length: ns.length - next)
                }
                storage.endEditing()
                // Tints are not styling: the next edit clears them all.
                styledStorage.invalidate()
            }

            private var foldClickMonitor: Any?

            func installFoldClickMonitor(for textView: NSTextView) {
                if let existing = foldClickMonitor {
                    NSEvent.removeMonitor(existing)
                }
                foldClickMonitor = NSEvent.addLocalMonitorForEvents(
                    matching: .leftMouseDown
                ) { [weak self, weak textView] event in
                    guard let self, let textView, event.window === textView.window
                    else { return event }
                    let point = textView.convert(event.locationInWindow, from: nil)
                    // Only the left margin folds — normal clicks edit.
                    guard textView.bounds.contains(point),
                          point.x < textView.textContainerInset.width,
                          let heading = heading(at: point, in: textView)
                    else { return event }
                    if foldedKeys.contains(heading.key) {
                        foldedKeys.remove(heading.key)
                    } else {
                        foldedKeys.insert(heading.key)
                    }
                    restyle(textView)
                    return nil
                }
            }

            private func heading(
                at point: NSPoint, in textView: NSTextView
            ) -> HeadingFolding.HeadingInfo? {
                // The view point includes textContainerInset; fragment
                // hit-testing wants layout coordinates, which start below
                // the inset — unconverted, every hit lands one line off.
                let inset = textView.textContainerInset
                let layoutPoint = NSPoint(x: point.x - inset.width, y: point.y - inset.height)
                guard let layoutManager = textView.textLayoutManager,
                      let contentManager = layoutManager.textContentManager,
                      let fragment = layoutManager.textLayoutFragment(for: layoutPoint),
                      let elementRange = fragment.textElement?.elementRange
                else { return nil }
                let start = contentManager.offset(
                    from: contentManager.documentRange.location, to: elementRange.location
                )
                return headingInfos.first(where: {
                    ($0.range.location ..< NSMaxRange($0.range)).contains(start)
                        || (textView.string as NSString)
                        .paragraphRange(for: $0.range).location == start
                })
            }

            /// Explicit selectors: AppKit messages the tracking-area owner
            /// with `mouseMoved:`/`mouseExited:`; Swift would otherwise
            /// export these as `mouseMovedWith:` and they'd never fire.
            @objc(mouseMoved:) func mouseMoved(with event: NSEvent) {
                guard let textView = hoverTextView, event.window === textView.window
                else { return }
                let point = textView.convert(event.locationInWindow, from: nil)
                setHoveredHeading(heading(at: point, in: textView)?.key, in: textView)
            }

            @objc(mouseExited:) func mouseExited(with _: NSEvent) {
                guard let textView = hoverTextView else { return }
                setHoveredHeading(nil, in: textView)
            }

            private func setHoveredHeading(_ key: String?, in textView: NSTextView) {
                guard key != hoveredHeadingKey else { return }
                let previous = hoveredHeadingKey
                hoveredHeadingKey = key
                for changed in Set([previous, key].compactMap(\.self)) {
                    invalidateHeadingParagraph(changed, in: textView)
                }
            }

            /// Re-lays-out one heading paragraph so its fold fragment is
            /// rebuilt with the current hover state. Direct
            /// invalidateLayout never repaints TextKit 2 fragment surfaces;
            /// an attributes-changed edit routes through the same pipeline
            /// keystrokes use, which reliably recreates the fragment.
            private func invalidateHeadingParagraph(_ key: String, in textView: NSTextView) {
                guard let heading = headingInfos.first(where: { $0.key == key }),
                      let storage = textView.textStorage else { return }
                let paragraph = (textView.string as NSString).paragraphRange(for: heading.range)
                guard NSMaxRange(paragraph) <= storage.length else { return }
                storage.beginEditing()
                storage.edited(.editedAttributes, range: paragraph, changeInLength: 0)
                storage.endEditing()
            }

            public func textDidChange(_ notification: Notification) {
                guard let textView = notification.object as? NSTextView else { return }
                text.wrappedValue = textView.string
                scheduleRestyle(textView)
                // Auto-offer tag/[[link completions while a token is open —
                // but ONLY when we have matching candidates (an empty list
                // lets AppKit substitute its own lexicon), and ONLY on
                // INSERTION: re-triggering on deletion trapped users trying
                // to backspace "#Header" into a heading (user-reported).
                let newLength = (textView.string as NSString).length
                let grew = newLength > lastTextLength
                lastTextLength = newLength
                let selection = textView.selectedRange()
                if grew, selection.length == 0,
                   let match = AutocompleteContext.match(
                       in: textView.string, cursor: selection.location
                   ),
                   hasCandidates(for: match) {
                    textView.complete(nil)
                }
            }

            private func candidatePool(_ kind: AutocompleteContext.Kind) -> [String] {
                switch kind {
                case .tag: tagCandidates
                case .wikilink: linkCandidates
                case .mention: mentionCandidates
                case .kindToken: AutocompleteContext.kindVocabulary
                }
            }

            private func hasCandidates(for match: AutocompleteContext.Match) -> Bool {
                !AutocompleteContext.completionStrings(
                    query: match.query, partialLength: 0,
                    candidates: candidatePool(match.kind)
                ).isEmpty
            }

            public func textView(
                _ textView: NSTextView,
                completions _: [String],
                forPartialWordRange charRange: NSRange,
                indexOfSelectedItem _: UnsafeMutablePointer<Int>?
            ) -> [String] {
                let cursor = textView.selectedRange().location
                guard let match = AutocompleteContext.match(in: textView.string, cursor: cursor)
                else { return [] }
                return switch match.kind {
                case .tag:
                    AutocompleteContext.completionStrings(
                        query: match.query, partialLength: charRange.length,
                        candidates: tagCandidates, substringMatch: true
                    )
                case .wikilink:
                    AutocompleteContext.completionStrings(
                        query: match.query, partialLength: charRange.length,
                        candidates: linkCandidates, appending: "]]"
                    )
                case .mention:
                    AutocompleteContext.completionStrings(
                        query: match.query, partialLength: charRange.length,
                        candidates: mentionCandidates
                    )
                case .kindToken:
                    AutocompleteContext.completionStrings(
                        query: match.query, partialLength: charRange.length,
                        candidates: AutocompleteContext.kindVocabulary
                    )
                }
            }

            public func textViewDidChangeSelection(_ notification: Notification) {
                guard let textView = notification.object as? NSTextView else { return }
                updateTableTracking(textView)
                // Format-bar state tracks the caret independent of live
                // preview / focus mode — publish first, then fall through to
                // the (mode-gated) layout-restyle decision below.
                publishSelectionContext(for: textView)
                guard livePreview || focusMode else { return }
                let cursor = cursorParagraph(textView)
                // Focus mode's dim region moves with the caret's paragraph,
                // so it stays a whole-document pass — but only when the
                // paragraph actually changed.
                if focusMode {
                    if cursor != lastCursorLine {
                        // The dim region moved with the paragraph: whole-
                        // document pass.
                        holdingThePage(textView) { restyle(textView) }
                    } else {
                        // Same paragraph, so the dim region is unchanged —
                        // exactly updateReveal's precondition — and the
                        // narrow reveal must still follow the caret
                        // (critic-caught: it was frozen in Focus mode).
                        applyRevealUpdate(textView, cursor: cursor, dimOutside: cursor)
                    }
                    return
                }
                applyRevealUpdate(textView, cursor: cursor)
            }

            /// Live Preview caret move: the parse cannot have changed, so
            /// reuse the cached one and re-apply attributes only where the
            /// reveal flipped (the caret's line for block syntax, the
            /// touched span for inline). No parse, no whole-note restyle.
            private func applyRevealUpdate(_ textView: NSTextView, cursor: NSRange, dimOutside: NSRange? = nil) {
                guard let storage = textView.textStorage,
                      let cache = parseCache, cache.length == storage.length
                else {
                    // No parse to trust: the text just changed, and its own
                    // restyle (already scheduled, possibly debounced) owns
                    // the reveal. Parsing here too would double the work of
                    // every keystroke.
                    return
                }
                lastCursorLine = cursor
                // Source mode has no reveal scope (restyle stored nil) — the
                // Focus-mode path must not conjure one (critic-caught).
                let scope = livePreview
                    ? RevealScope.at(textView.selectedRange(), in: textView.string) : nil
                guard scope != revealScope else { return }
                MarkdownHighlighter.updateReveal(
                    storage,
                    theme: theme,
                    styled: cache.styled,
                    groups: cache.groups,
                    from: revealScope,
                    to: scope,
                    dimOutside: dimOutside,
                    foldRanges: cache.folds
                )
                styledStorage.revealMoved(in: storage, from: revealScope, to: scope)
                revealScope = scope
            }

            // MARK: Proofing (system spell + grammar checking)

            /// Mirrors the three settings onto the text view, and asks for
            /// a fresh pass when the flags changed or the text was swapped
            /// wholesale — the system otherwise only checks what the user
            /// types, so flipping "Check spelling" on would show nothing
            /// until the next keystroke.
            ///
            /// Empirically (step-0 probe, macOS 27): a TextKit 2 NSTextView
            /// keeps the squiggle as a `.spellingState` RENDERING attribute
            /// on its `NSTextLayoutManager`, not in the text storage and
            /// not as a TextKit 1 temporary attribute. `restyle`'s
            /// `NSTextStorage.setAttributes` therefore cannot clobber it,
            /// and re-requesting after every restyle would be waste — so
            /// this runs on make/update only. Turning spelling OFF clears
            /// the existing annotations on its own (also verified), so
            /// there is nothing to undo here.
            func applyProofing(_ flags: ProofingFlags, to textView: NSTextView, recheck: Bool = false) {
                textView.isContinuousSpellCheckingEnabled = flags.spelling
                textView.isGrammarCheckingEnabled = flags.grammar
                textView.isAutomaticSpellingCorrectionEnabled = flags.autocorrect
                let changed = appliedProofing != flags
                appliedProofing = flags
                guard flags.spelling, changed || recheck else { return }
                // NOT `checkTextInDocument(nil)`: that requests the
                // text-replacement types (dashes, quotes, substitutions)
                // and leaves the spelling bit clear — verified in the
                // probe, where it came back with orthography only.
                textView.checkText(
                    in: NSRange(location: 0, length: (textView.string as NSString).length),
                    types: flags.checkingTypes,
                    options: [:]
                )
            }

            /// The spans of the current text that must not be proofread.
            /// Prefers the last parse; a stale one (the text changed and
            /// its restyle is still debounced) is re-derived rather than
            /// trusted, because a wrong range would silence a real
            /// misspelling.
            func exclusionRanges(for textView: NSTextView) -> [NSRange] {
                let source = textView.string
                let length = (source as NSString).length
                if let cached = exclusionCache, cached.length == length {
                    return cached.ranges
                }
                let ranges = ProofingExclusions.ranges(in: source, styled: styledRanges(for: source))
                exclusionCache = (length, ranges)
                return ranges
            }

            /// The last parse when it still describes `source` (restyle
            /// stores it with its length and clears it on every text
            /// change), otherwise a fresh one.
            private func styledRanges(for source: String) -> [StyledRange] {
                if let cache = parseCache, cache.length == (source as NSString).length {
                    return cache.styled
                }
                return MarkdownHighlighter.parse(source)
            }

            /// The system hands us every result it found; we return the
            /// ones to keep. This is the whole token-awareness mechanism —
            /// dropping a result here means no squiggle is drawn for it
            /// (verified in the step-0 probe), so `#Amber1`, `>friday` and
            /// the contents of a code fence stay unmarked.
            public func textView(
                _ textView: NSTextView,
                didCheckTextIn _: NSRange,
                types _: NSTextCheckingTypes,
                options _: [NSSpellChecker.OptionKey: Any],
                results: [NSTextCheckingResult],
                orthography _: NSOrthography?,
                wordCount _: Int
            ) -> [NSTextCheckingResult] {
                ProofingExclusions.keeping(results, excluding: exclusionRanges(for: textView))
            }

            /// Belt to the view flag's braces: `isGrammarCheckingEnabled`
            /// governs the continuous pass, but a check requested with an
            /// explicit type mask (Edit ▸ Spelling and Grammar, or our own
            /// re-request) can still carry the grammar bit. Clearing it
            /// here makes "Check grammar: off" hold on every path.
            public func textView(
                _: NSTextView,
                willCheckTextIn _: NSRange,
                options: [NSSpellChecker.OptionKey: Any],
                types: UnsafeMutablePointer<NSTextCheckingTypes>
            ) -> [NSSpellChecker.OptionKey: Any] {
                if appliedProofing?.grammar == false {
                    types.pointee &= ~NSTextCheckingResult.CheckingType.grammar.rawValue
                }
                return options
            }

            /// Writing Tools (proofread / rewrite / summarize) must leave
            /// syntax alone too, or a rewrite silently eats a task's
            /// tokens. See `ProofingExclusions.writingToolsIgnoredRanges`
            /// for the coordinate contract.
            public func textView(
                _ textView: NSTextView,
                writingToolsIgnoredRangesInEnclosingRange enclosingRange: NSRange
            ) -> [NSValue] {
                let source = textView.string
                return ProofingExclusions.writingToolsIgnoredRanges(
                    in: source, styled: styledRanges(for: source), enclosing: enclosingRange
                ).map { NSValue(range: $0) }
            }

            // MARK: Table auto-align

            /// The table the cursor is inside: where it starts, plus its
            /// text as of the moment we entered. Leaving a table whose text
            /// changed while we were in it re-aligns the pipes; nothing is
            /// ever rewritten while the cursor is still in the table,
            /// because that would shove the caret around mid-edit.
            private var tableAnchor: Int?
            private var tableSnapshot: String?

            private func updateTableTracking(_ textView: NSTextView) {
                // Source shows the file as typed: no automatic re-pad, and
                // forget the anchor so a hand edit made in Source is not
                // aligned later after a switch to Live.
                guard livePreview else {
                    tableAnchor = nil
                    tableSnapshot = nil
                    return
                }
                let ns = textView.string as NSString
                let location = textView.selectedRange().location
                // tableRegions refreshes in restyle, which runs AFTER this
                // notification (and debounced on large notes) — after a
                // deletion a stale region can reach past the current text.
                let region = tableRegions.first {
                    NSMaxRange($0.range) <= ns.length
                        && location >= $0.range.location && location <= NSMaxRange($0.range)
                }
                guard region?.range.location != tableAnchor else { return }
                let leaving = tableAnchor
                let snapshot = tableSnapshot
                tableAnchor = region?.range.location
                tableSnapshot = region.map { ns.substring(with: $0.range) }
                guard let leaving, let snapshot else { return }
                alignTable(anchoredAt: leaving, changedFrom: snapshot, in: textView)
            }

            /// One step out of the selection notification: mutating text
            /// from inside a delegate callback re-enters that same
            /// callback, and the hop lets the click that moved the cursor
            /// settle first.
            private func alignTable(
                anchoredAt anchor: Int, changedFrom snapshot: String, in textView: NSTextView
            ) {
                Task { @MainActor [weak textView] in
                    guard let textView else { return }
                    let ns = textView.string as NSString
                    let cursor = textView.selectedRange().location
                    guard let region = TableEditing.regions(in: textView.string)
                        .first(where: { $0.range.location == anchor }),
                        NSMaxRange(region.range) <= ns.length,
                        ns.substring(with: region.range) != snapshot,
                        cursor < region.range.location || cursor > NSMaxRange(region.range),
                        let edit = TableEditing.align(
                            in: textView.string, region: region, selection: textView.selectedRange()
                        )
                    else { return }
                    // One undo group: the align is a single ⌘Z away and
                    // never coalesces with whatever gets typed next.
                    textView.undoManager?.beginUndoGrouping()
                    textView.insertText(edit.replacement, replacementRange: edit.range)
                    textView.setSelectedRange(edit.selection)
                    textView.undoManager?.endUndoGrouping()
                }
            }

            /// Computed from the ranges the last restyle already produced —
            /// never a fresh parse — and skipped when unchanged so the
            /// format bar doesn't republish on every no-op caret tick.
            private func publishSelectionContext(for textView: NSTextView) {
                guard let onSelectionContext else { return }
                let context = SelectionContext.at(textView.selectedRange(), ranges: currentStyledRanges)
                guard context != lastPublishedContext else { return }
                lastPublishedContext = context
                onSelectionContext(context)
            }

            func installClickMonitors(for textView: NSTextView) {
                installImageClickMonitorIfNeeded(for: textView)
                installWikilinkClickMonitorIfNeeded(for: textView)
                installLinkMenuMonitorIfNeeded(for: textView)
            }

            func removeClickMonitors() {
                if let monitor = imageClickMonitor {
                    NSEvent.removeMonitor(monitor)
                    imageClickMonitor = nil
                }
                if let monitor = wikilinkClickMonitor {
                    NSEvent.removeMonitor(monitor)
                    wikilinkClickMonitor = nil
                }
                if let monitor = linkMenuMonitor {
                    NSEvent.removeMonitor(monitor)
                    linkMenuMonitor = nil
                }
            }

            /// Images aren't NSLinks, so clicks on their rendered thumbnail
            /// need their own hit test — mirrors the fold-click monitor's
            /// approach (NSTextView's mouseDown runs a modal tracking loop
            /// that swallows a click gesture's mouseUp).
            private func installImageClickMonitorIfNeeded(for textView: NSTextView) {
                guard imageClickMonitor == nil else { return }
                imageClickMonitor = NSEvent.addLocalMonitorForEvents(
                    matching: .leftMouseDown
                ) { [weak self, weak textView] event in
                    guard let self, let textView, event.window === textView.window,
                          let onOpenAttachment,
                          let source = imageSource(at: event, in: textView)
                    else { return event }
                    onOpenAttachment(source)
                    return nil
                }
            }

            /// ⌘-click on a `[[wikilink]]` opens it. Same reason as the image
            /// monitor for not using a gesture recognizer; the monitor also
            /// swallows the event, so the caret doesn't move and AppKit's
            /// ⌘-click (discontiguous selection) never starts. Plain clicks,
            /// drags and shift-clicks fall through untouched.
            private func installWikilinkClickMonitorIfNeeded(for textView: NSTextView) {
                guard wikilinkClickMonitor == nil else { return }
                wikilinkClickMonitor = NSEvent.addLocalMonitorForEvents(
                    matching: .leftMouseDown
                ) { [weak self, weak textView] event in
                    guard let self, let textView, event.window === textView.window,
                          event.modifierFlags.contains(.command),
                          let onOpenWikilink,
                          let link = wikilink(at: event, in: textView)
                    else { return event }
                    onOpenWikilink(link)
                    return nil
                }
            }

            /// Right-click or Control-click on a link shows the link menu from
            /// here, before AppKit dispatches the event. `MarkdownTextView`'s
            /// `menu(for:)` adds the same items when AppKit asks it, and does on
            /// the CI Mac (macOS 26), but on the owner's Mac the item never
            /// appeared (two builds, two different AppKit hooks), while the
            /// ⌘-click monitor works there. Off a link the event passes through
            /// untouched and AppKit shows its standard menu.
            private func installLinkMenuMonitorIfNeeded(for textView: NSTextView) {
                guard linkMenuMonitor == nil else { return }
                linkMenuMonitor = NSEvent.addLocalMonitorForEvents(
                    matching: [.rightMouseDown, .leftMouseDown]
                ) { [weak self, weak textView] event in
                    #if DEBUG
                        if event.type == .rightMouseDown, event.window === textView?.window {
                            MarkdownTextView.linkMonitorRightClicks += 1
                        }
                    #endif
                    guard let self, let textView,
                          let menu = linkContextMenu(for: event, in: textView)
                    else { return event }
                    #if DEBUG
                        MarkdownTextView.linkMenusShown += 1
                    #endif
                    NSMenu.popUpContextMenu(menu, with: event, for: textView)
                    return nil
                }
            }

            #if DEBUG
                /// The ⌃⌥⌘D report: the caret's line and the three above it,
                /// character by character, with their fonts, what the parse
                /// and the filter make of them, and how far right-clicks got.
                func diagnostics(for textView: NSTextView) -> String {
                    let ns = textView.string as NSString
                    let caret = min(textView.selectedRange().location, ns.length)
                    var lines: [NSRange] = []
                    var location = caret
                    for _ in 0 ..< 4 {
                        let line = ns.paragraphRange(for: NSRange(location: location, length: 0))
                        lines.insert(line, at: 0)
                        guard line.location > 0 else { break }
                        location = line.location - 1
                    }
                    let span = NSUnionRange(lines[0], lines[lines.count - 1])
                    let build = Bundle.main.executableURL
                        .flatMap {
                            try? FileManager.default.attributesOfItem(atPath: $0.path)[.modificationDate] as? Date
                        }
                        .map { $0.formatted(date: .abbreviated, time: .standard) } ?? "?"
                    var out = [
                        "Notetaker editor diagnostics (built \(build))",
                        "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
                        "mode \(livePreview ? "Live" : "Source"), caret \(caret), length \(ns.length)",
                    ]
                    for line in lines {
                        out.append("line @\(line.location)+\(line.length): \(Self.escaped(ns.substring(with: line)))")
                        textView.textStorage?.enumerateAttribute(.font, in: line) { value, range, _ in
                            guard let font = value as? NSFont else { return }
                            let bold = font.fontDescriptor.symbolicTraits.contains(.bold) ? " BOLD" : ""
                            let run = "@\(range.location)+\(range.length)"
                            out.append("  font \(run) \(font.fontName) \(font.pointSize)\(bold)")
                        }
                    }
                    func near(_ ranges: [StyledRange]) -> String {
                        ranges.filter { NSIntersectionRange($0.range, span).length > 0 }
                            .map { "\($0.kind)@\($0.range.location)+\($0.range.length)" }
                            .joined(separator: ", ")
                    }
                    out.append("parse: \(near(MarkdownStyler.styleRanges(in: textView.string)))")
                    out.append("kept: \(near(MarkdownHighlighter.parse(textView.string)))")
                    let folds = headingInfos.filter { NSIntersectionRange($0.range, span).length > 0 }
                        .map { "h\($0.level)@\($0.range.location)+\($0.range.length)" }
                    out.append("fold headings: \(folds.joined(separator: ", "))")
                    out.append(
                        "right-click: rightMouseDown \(MarkdownTextView.rightMouseDownCalls), "
                            + "menu(for:) \(MarkdownTextView.menuForEventCalls), "
                            + "monitor saw \(MarkdownTextView.linkMonitorRightClicks), "
                            + "link menus shown \(MarkdownTextView.linkMenusShown)"
                    )
                    return out.joined(separator: "\n")
                }

                /// Spaces as ·, tabs as →, line ends as ⏎, anything outside
                /// printable ASCII as \u{…}.
                private static func escaped(_ text: String) -> String {
                    text.unicodeScalars.map { scalar -> String in
                        switch scalar {
                        case " ": "·"
                        case "\t": "→"
                        case "\n": "⏎"
                        case "\r": "\\r"
                        case _ where scalar.value >= 0x21 && scalar.value < 0x7F: String(scalar)
                        default: "\\u{\(String(scalar.value, radix: 16, uppercase: true))}"
                        }
                    }.joined()
                }
            #endif

            /// The menu a right-click or Control-click gets when it lands on
            /// a link in `textView`: the link items above the standard menu.
            /// Nil for any other event, place or window.
            func linkContextMenu(for event: NSEvent, in textView: NSTextView) -> NSMenu? {
                let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                let menuClick = event.type == .rightMouseDown
                    || (event.type == .leftMouseDown && modifiers.contains(.control)
                        && !modifiers.contains(.command))
                guard menuClick, let window = textView.window, event.window === window else { return nil }
                let point = textView.convert(event.locationInWindow, from: nil)
                guard textView.visibleRect.contains(point),
                      !linkMenuItems(at: textView.characterIndexForInsertion(at: point), in: textView).isEmpty
                else { return nil }
                return textView.menu(for: event)
            }

            private func wikilink(at event: NSEvent, in textView: NSTextView) -> Wikilink? {
                let point = textView.convert(event.locationInWindow, from: nil)
                guard textView.bounds.contains(point) else { return nil }
                // Hidden syntax markers keep their characters, so the index
                // lands inside the link's range in Source and Live alike.
                let index = textView.characterIndexForInsertion(at: point)
                return WikilinkHitTest.link(at: index, in: textView.string)
            }

            private func imageSource(at event: NSEvent, in textView: NSTextView) -> String? {
                let point = textView.convert(event.locationInWindow, from: nil)
                guard textView.bounds.contains(point) else { return nil }
                let inset = textView.textContainerInset
                let layoutPoint = NSPoint(x: point.x - inset.width, y: point.y - inset.height)
                guard let layoutManager = textView.textLayoutManager,
                      let fragment = layoutManager.textLayoutFragment(for: layoutPoint) as? ImageLayoutFragment,
                      let source = fragment.source
                else { return nil }
                let origin = fragment.layoutFragmentFrame.origin
                let localPoint = NSPoint(x: layoutPoint.x - origin.x, y: layoutPoint.y - origin.y)
                return fragment.hitTestsImage(at: localPoint) ? source : nil
            }

            public func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
                let selection = textView.selectedRange()
                func apply(_ edit: EditResult) -> Bool {
                    textView.insertText(edit.replacement, replacementRange: edit.range)
                    textView.setSelectedRange(edit.selection)
                    return true
                }
                /// Tab/Shift-Tab inside a table: select the target cell, or
                /// apply the edit that had to grow the table first.
                func tableMove(_ move: TableEditing.CellMove?) -> Bool {
                    switch move {
                    case let .select(range):
                        textView.setSelectedRange(range)
                        return true
                    case let .edit(edit):
                        return apply(edit)
                    case nil:
                        return false
                    }
                }
                // Tab/Return in a table move between cells instead of
                // indenting or breaking the line — but only a pipe on the
                // cursor's line unlocks the parse, so list and prose typing
                // costs nothing.
                let inTable = TableEditing.lineCouldBeTableRow(
                    in: textView.string, location: selection.location
                )
                switch commandSelector {
                case #selector(NSResponder.insertNewline(_:)):
                    if inTable, let edit = TableEditing.edit(
                        for: .tableInsertRow, in: textView.string, selection: selection
                    ) {
                        return apply(edit)
                    }
                    if let edit = MarkdownEditing.newlineContinuation(in: textView.string, selection: selection) {
                        return apply(edit)
                    }
                case #selector(NSResponder.deleteBackward(_:)):
                    if let edit = FenceTyping.deleteBackward(in: textView.string, selection: selection) {
                        return apply(edit)
                    }
                case #selector(NSResponder.insertTab(_:)):
                    if inTable, tableMove(
                        TableEditing.nextCell(in: textView.string, selection: selection)
                    ) {
                        return true
                    }
                    switch ListIndentation.indent(in: textView.string, selection: selection) {
                    case let .edit(edit): return apply(edit)
                    case .refused:
                        NSSound.beep()
                        return true
                    case .notApplicable: break
                    }
                case #selector(NSResponder.insertBacktab(_:)):
                    if inTable, tableMove(
                        TableEditing.previousCell(in: textView.string, selection: selection)
                    ) {
                        return true
                    }
                    switch ListIndentation.outdent(in: textView.string, selection: selection) {
                    case let .edit(edit): return apply(edit)
                    case .refused:
                        NSSound.beep()
                        return true
                    case .notApplicable: break
                    }
                default:
                    break
                }
                return false
            }

            public func textContentStorage(
                _ textContentStorage: NSTextContentStorage, textParagraphWith range: NSRange
            ) -> NSTextParagraph? {
                guard livePreview,
                      !codeRegions.contains(where: { NSIntersectionRange($0.range, range).length > 0 }),
                      let storage = textContentStorage.textStorage,
                      NSMaxRange(range) <= storage.length,
                      let swapped = ListGlyphSubstitution.substituted(
                          paragraph: storage.attributedSubstring(from: range)
                      )
                else { return nil }
                return NSTextParagraph(attributedString: swapped)
            }

            public func textLayoutManager(
                _ textLayoutManager: NSTextLayoutManager,
                textLayoutFragmentFor _: NSTextLocation,
                in textElement: NSTextElement
            ) -> NSTextLayoutFragment {
                if let contentManager = textLayoutManager.textContentManager,
                   let elementRange = textElement.elementRange {
                    let start = contentManager.offset(
                        from: contentManager.documentRange.location, to: elementRange.location
                    )
                    let end = contentManager.offset(
                        from: contentManager.documentRange.location, to: elementRange.endLocation
                    )
                    let paragraphRange = NSRange(location: start, length: max(end - start, 0))
                    // Frontmatter renders as one rounded properties card
                    // sliced across its paragraphs: never a divider (its
                    // "---" fences are not thematic breaks) and never
                    // collapsed, so entering the block moves nothing.
                    if start < frontmatterLength {
                        guard livePreview else {
                            return NSTextLayoutFragment(
                                textElement: textElement, range: textElement.elementRange
                            )
                        }
                        let fragment = FrontmatterLayoutFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.roundsTop = start == 0
                        fragment.roundsBottom = end >= frontmatterLength
                        fragment.fillColor = theme.frontmatterCardBackground
                        return fragment
                    }
                    // The grid draws in BOTH caret states (the pipes stay
                    // visible as the column separators), so there is no
                    // flip between a drawn grid and raw pipes on entry.
                    if livePreview, let table = tableRegions.first(where: {
                        NSIntersectionRange($0.range, paragraphRange).length > 0
                    }), let row = table.rows.first(where: {
                        NSIntersectionRange($0.range, paragraphRange).length > 0
                    }) {
                        let fragment = TableRowLayoutFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.isSeparator = row.isSeparator
                        fragment.isHeader = row.range == table.rows.first?.range
                        fragment.isFirstRow = fragment.isHeader
                        fragment.isLastRow = row.range == table.rows.last?.range
                        fragment.theme = theme
                        return fragment
                    }
                    if livePreview, let region = codeRegions.first(where: {
                        NSIntersectionRange($0.range, paragraphRange).length > 0
                    }) {
                        let fragment = CodeCardLayoutFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.roundsTop = paragraphRange.location <= region.range.location
                        fragment.roundsBottom = NSMaxRange(paragraphRange) >= NSMaxRange(region.range)
                        fragment.badge = fragment.roundsTop ? region.language : nil
                        fragment.fillColor = theme.surfaceBackground
                        fragment.badgeColor = theme.secondaryColor
                        return fragment
                    }
                    if let heading = headingInfos.first(where: {
                        NSIntersectionRange($0.range, paragraphRange).length > 0
                    }) {
                        let fragment = HeadingFoldFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.folded = foldedKeys.contains(heading.key)
                        fragment.hovered = heading.key == hoveredHeadingKey
                        return fragment
                    }
                    let chipHits = !livePreview ? [] : tagChipRanges.filter {
                        NSIntersectionRange($0.range, paragraphRange).length > 0
                    }
                    if !chipHits.isEmpty {
                        let fragment = TagChipLayoutFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.chips = chipHits.map { hit in
                            (
                                NSRange(
                                    location: hit.range.location - paragraphRange.location,
                                    length: hit.range.length
                                ),
                                hit.color
                            )
                        }
                        let chipFont = theme.tagChipFont
                        fragment.glyphAscent = chipFont.ascender
                        fragment.glyphDescent = chipFont.descender
                        return fragment
                    }
                }
                // Source draws nothing over the raw syntax (spec E07).
                if livePreview, let paragraph = textElement as? NSTextParagraph {
                    let content = paragraph.attributedString.string
                    if BlockquoteDetection.isQuoteParagraph(content) {
                        let fragment = QuoteBarLayoutFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.barColor = theme.quoteAccent
                        return fragment
                    }
                    if ThematicBreakDetection.isRuleParagraph(content) {
                        let fragment = RuleLayoutFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.lineColor = theme.focusDimColor
                        return fragment
                    }
                    if let source = ImageThumbnails.standaloneImageSource(content) {
                        let fragment = ImageLayoutFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.source = source
                        fragment.baseURL = imageBase
                        return fragment
                    }
                }
                return NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
            }

            public func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
                guard let url = link as? URL else { return false }
                // The link names the token's place in its line; the reported
                // index says which line, the pointer only if that fails.
                let source = textView.string
                let ns = source as NSString
                guard let range = MarkdownHighlighter.toggleRange(
                    for: url, clickedAt: charIndex,
                    orPointer: { self.clickedIndex(in: textView) }, in: source
                ),
                    let updated = RecurrenceEngine.completeTask(in: source, tokenRange: range)
                else { return false }
                // Replace just the affected paragraph so undo works and
                // textDidChange fires (binding + restyle).
                let lineRange = ns.paragraphRange(for: range)
                let newLineRange = (updated as NSString)
                    .paragraphRange(for: NSRange(location: lineRange.location, length: 0))
                let newLine = (updated as NSString).substring(with: newLineRange)
                textView.insertText(newLine, replacementRange: lineRange)
                return true
            }

            /// The character under the window's last mouse event, which is not
            /// necessarily the event being handled: a fallback only.
            private func clickedIndex(in textView: NSTextView) -> Int? {
                guard let window = textView.window, let event = window.currentEvent,
                      event.window === window,
                      [.leftMouseDown, .leftMouseUp, .leftMouseDragged].contains(event.type)
                else { return nil }
                let point = textView.convert(event.locationInWindow, from: nil)
                guard textView.bounds.contains(point) else { return nil }
                return textView.characterIndexForInsertion(at: point)
            }

            /// Right-click on a link, Source and Live alike: "Open Link" and
            /// "Copy Link" for a web link (`LinkHitTest`), or "Open “Note”"
            /// for a `[[wikilink]]` (what ⌘-click does). `MarkdownTextView`
            /// puts these above the standard menu; an empty result leaves the
            /// standard menu unchanged. `charIndex` comes from the same
            /// point-to-index lookup ⌘-click uses, so the two cannot disagree
            /// about which link is under the pointer.
            func linkMenuItems(at charIndex: Int, in view: NSTextView) -> [NSMenuItem] {
                let source = view.string
                var items: [NSMenuItem] = []
                if onOpenWikilink != nil, let link = WikilinkHitTest.link(at: charIndex, in: source) {
                    // The note's title (or alias / heading), not the whole
                    // folder path: a vault-relative target is too wide for a menu.
                    let name = link.label.isEmpty ? "Link" : "“\(link.label)”"
                    let item = NSMenuItem(
                        title: "Open \(name)", action: #selector(openWikilinkFromMenu(_:)), keyEquivalent: ""
                    )
                    item.target = self
                    item.representedObject = link
                    items.append(item)
                } else if let url = LinkHitTest.url(
                    at: charIndex, in: source, styled: styledRanges(for: source)
                ) {
                    let open = NSMenuItem(
                        title: "Open Link", action: #selector(openURLFromMenu(_:)), keyEquivalent: ""
                    )
                    let copy = NSMenuItem(
                        title: "Copy Link", action: #selector(copyURLFromMenu(_:)), keyEquivalent: ""
                    )
                    // The menu title stays "Open Link" (the macOS wording);
                    // the tooltip shows where it goes before it opens.
                    open.toolTip = url.absoluteString
                    for item in [open, copy] {
                        item.target = self
                        item.representedObject = url
                        items.append(item)
                    }
                }
                return items
            }

            @objc private func openWikilinkFromMenu(_ sender: NSMenuItem) {
                guard let link = sender.representedObject as? Wikilink else { return }
                onOpenWikilink?(link)
            }

            @objc private func openURLFromMenu(_ sender: NSMenuItem) {
                guard let url = sender.representedObject as? URL else { return }
                NSWorkspace.shared.open(url)
            }

            @objc private func copyURLFromMenu(_ sender: NSMenuItem) {
                guard let url = sender.representedObject as? URL else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            }
        }
    }

#else
    import UIKit

    public struct MarkdownEditor: UIViewRepresentable {
        @Binding var text: String
        @Binding var scrollTarget: NSRange?
        @Binding var command: EditorCommandRequest?
        var theme: MarkdownTheme
        var livePreview: Bool
        var focusMode: Bool
        var imageBase: URL?
        var tagCandidates: [String]
        var linkCandidates: [String]
        var mentionCandidates: [String]
        var findSignal: Int
        var importAttachments: (([AttachmentDrop]) async -> [String])?
        /// System spell checking (red underline + suggestion menu).
        var spellChecking: Bool
        /// Accepted for API parity: UIKit has no grammar checking, so this
        /// is inert on iOS. Settings hides the toggle there.
        var grammarChecking: Bool
        /// Autocorrect-as-you-type; OFF by default, same reasoning as
        /// macOS (it rewrites `#tags` and identifiers).
        var autocorrect: Bool
        /// Mirrors the macOS callback (cheap: reuses ranges from the last
        /// restyle). Bar UI is macOS-first but nothing here is iOS-unsafe.
        var onSelectionContext: ((SelectionContext) -> Void)?
        /// Unused on iOS this pass — kept for API parity with macOS so
        /// callers don't need platform-conditional construction.
        var onOpenAttachment: ((String) -> Void)?
        /// Unused on iOS this pass (tap-to-follow in the editor is Phase 3) —
        /// kept for API parity with macOS.
        var onOpenWikilink: ((Wikilink) -> Void)?
        /// Unused on iOS this pass — kept for API parity with macOS.
        var maxTextWidth: CGFloat?

        public init(
            text: Binding<String>,
            scrollTarget: Binding<NSRange?> = .constant(nil),
            command: Binding<EditorCommandRequest?> = .constant(nil),
            theme: MarkdownTheme = .default,
            livePreview: Bool = true,
            focusMode: Bool = false,
            imageBase: URL? = nil,
            tagCandidates: [String] = [],
            linkCandidates: [String] = [],
            mentionCandidates: [String] = [],
            findSignal: Int = 0,
            importAttachments: (([AttachmentDrop]) async -> [String])? = nil,
            spellChecking: Bool = true,
            grammarChecking: Bool = true,
            autocorrect: Bool = false,
            onSelectionContext: ((SelectionContext) -> Void)? = nil,
            onOpenAttachment: ((String) -> Void)? = nil,
            onOpenWikilink: ((Wikilink) -> Void)? = nil,
            maxTextWidth: CGFloat? = nil
        ) {
            _text = text
            _scrollTarget = scrollTarget
            _command = command
            self.theme = theme
            self.livePreview = livePreview
            self.focusMode = focusMode
            self.imageBase = imageBase
            self.tagCandidates = tagCandidates
            self.linkCandidates = linkCandidates
            self.mentionCandidates = mentionCandidates
            self.findSignal = findSignal
            self.importAttachments = importAttachments
            self.spellChecking = spellChecking
            self.grammarChecking = grammarChecking
            self.autocorrect = autocorrect
            self.onSelectionContext = onSelectionContext
            self.onOpenAttachment = onOpenAttachment
            self.onOpenWikilink = onOpenWikilink
            self.maxTextWidth = maxTextWidth
        }

        /// The flags as one value — what the coordinator diffs.
        var proofing: ProofingFlags {
            ProofingFlags(spelling: spellChecking, grammar: grammarChecking, autocorrect: autocorrect)
        }

        public func makeCoordinator() -> Coordinator {
            Coordinator(text: $text, theme: theme)
        }

        public func makeUIView(context: Context) -> UITextView {
            // usingTextLayoutManager: TextKit 2 storage/layout.
            let textView = MarkdownUITextView(usingTextLayoutManager: true)
            textView.importAttachments = importAttachments
            textView.delegate = context.coordinator
            textView.onOutdent = { [weak coordinator = context.coordinator, weak textView] in
                guard let coordinator, let textView else { return }
                coordinator.performIndent(outdent: true, on: textView)
            }
            textView.smartQuotesType = .no
            textView.smartDashesType = .no
            textView.writingToolsBehavior = .complete
            textView.alwaysBounceVertical = true
            textView.isFindInteractionEnabled = true
            textView.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
            textView.backgroundColor = theme.editorBackground
            textView.tintColor = theme.accentColor
            textView.linkTextAttributes = [:]
            textView.text = text
            (textView.textLayoutManager?.textContentManager as? NSTextContentStorage)?
                .delegate = context.coordinator
            textView.textLayoutManager?.delegate = context.coordinator
            // Editable UITextViews don't tap links, so checkbox toggles get a
            // gesture that only fires when the touch lands on a token.
            let tap = UITapGestureRecognizer(
                target: context.coordinator,
                action: #selector(Coordinator.handleCheckboxTap(_:))
            )
            tap.delegate = context.coordinator
            textView.addGestureRecognizer(tap)
            context.coordinator.livePreview = livePreview
            context.coordinator.focusMode = focusMode
            context.coordinator.imageBase = imageBase
            context.coordinator.tagCandidates = tagCandidates
            context.coordinator.linkCandidates = linkCandidates
            context.coordinator.mentionCandidates = mentionCandidates
            context.coordinator.applyProofing(proofing, to: textView)
            context.coordinator.restyle(textView)
            return textView
        }

        public func updateUIView(_ textView: UITextView, context: Context) {
            (textView as? MarkdownUITextView)?.importAttachments = importAttachments
            if findSignal != context.coordinator.lastFindSignal {
                context.coordinator.lastFindSignal = findSignal
                textView.findInteraction?.presentFindNavigator(showingReplace: false)
            }
            let modeChanged = context.coordinator.livePreview != livePreview
                || context.coordinator.focusMode != focusMode
                || context.coordinator.theme.baseFontSize != theme.baseFontSize
                || context.coordinator.theme.fontDesign != theme.fontDesign
            context.coordinator.theme = theme
            context.coordinator.livePreview = livePreview
            context.coordinator.focusMode = focusMode
            context.coordinator.imageBase = imageBase
            context.coordinator.tagCandidates = tagCandidates
            context.coordinator.linkCandidates = linkCandidates
            context.coordinator.mentionCandidates = mentionCandidates
            context.coordinator.onSelectionContext = onSelectionContext
            context.coordinator.applyProofing(proofing, to: textView)
            if textView.text != text {
                // A swap from outside (another note, an automatic edit), never typing: typing
                // pushes into the binding first. The old history's ranges point into text
                // that is gone, so ⌘Z must not replay them (same rule as the Mac editor).
                textView.text = text
                textView.undoManager?.removeAllActions()
                context.coordinator.restyle(textView)
            } else if modeChanged {
                context.coordinator.restyle(textView)
            }
            if let target = scrollTarget,
               NSMaxRange(target) <= ((textView.text ?? "") as NSString).length {
                textView.scrollRangeToVisible(target)
                textView.selectedRange = NSRange(location: target.location, length: 0)
                Task { @MainActor in scrollTarget = nil }
            }
            if let pending = command, context.coordinator.lastCommandID != pending.id {
                context.coordinator.lastCommandID = pending.id
                let current = textView.text ?? ""
                if let edit = MarkdownEditing.apply(pending.command, to: current, selection: textView.selectedRange) {
                    textView.textStorage.replaceCharacters(in: edit.range, with: edit.replacement)
                    textView.selectedRange = edit.selection
                    context.coordinator.restyle(textView)
                    Task { @MainActor in
                        text = textView.text
                        command = nil
                    }
                } else {
                    Task { @MainActor in command = nil }
                }
            }
        }

        @MainActor
        public final class Coordinator: NSObject, UITextViewDelegate, UIGestureRecognizerDelegate,
            @preconcurrency NSTextContentStorageDelegate, @preconcurrency NSTextLayoutManagerDelegate {
            var text: Binding<String>
            var theme: MarkdownTheme
            var livePreview = true
            var focusMode = false
            var imageBase: URL?
            var tagCandidates: [String] = []
            var linkCandidates: [String] = []
            var mentionCandidates: [String] = []
            var codeRegions: [CodeCardRegions.Region] = []
            var tableRegions: [TableGrid.Region] = []
            var tagChipRanges: [(range: NSRange, color: PlatformColor)] = []
            var foldedKeys: Set<String> = []
            var headingInfos: [HeadingFolding.HeadingInfo] = []
            var frontmatterLength = 0
            var lastCommandID: UUID?
            var lastFindSignal = 0
            var lastTextLength = 0
            var onSelectionContext: ((SelectionContext) -> Void)?
            private var currentStyledRanges: [StyledRange] = []
            /// The last full parse; caret moves reuse it instead of parsing.
            private var parseCache: EditorParseCache?
            /// The reveal the storage's attributes currently reflect.
            private var revealScope: RevealScope?
            /// The styled state the storage holds, so a text edit restyles
            /// only what it changed.
            private let styledStorage = StyledStorage()
            private var lastPublishedContext: SelectionContext?
            private var lastCursorLine: NSRange?
            private var pendingRestyle: Task<Void, Never>?

            /// Above this size, a note whose parse takes longer than
            /// `parseBudget` is restyled after a typing pause (see the Mac
            /// coordinator).
            private static let debounceThresholdUTF16 = 20000
            /// One 60 Hz frame.
            var parseBudget: Duration = .milliseconds(16)
            private var lastParseTime: Duration = .zero

            init(text: Binding<String>, theme: MarkdownTheme) {
                self.text = text
                self.theme = theme
                super.init()
                styledStorage.onEdit = { [weak self] edit in
                    self?.charactersEdited(edit)
                }
            }

            // MARK: Proofing

            /// UIKit exposes only the two keyboard traits — there is no
            /// grammar checking and no `didCheckTextIn` hook to filter
            /// results with, so on iOS the underline is unfiltered system
            /// spelling. What IS filtered is Writing Tools (below), which
            /// is the path that can actually rewrite the text.
            func applyProofing(_ flags: ProofingFlags, to textView: UITextView) {
                textView.spellCheckingType = flags.spelling ? .yes : .no
                textView.autocorrectionType = flags.autocorrect ? .yes : .no
            }

            /// Writing Tools must not rewrite markdown syntax or task
            /// tokens. Same exclusion oracle and same coordinate contract
            /// as macOS.
            public func textView(
                _ textView: UITextView,
                writingToolsIgnoredRangesInEnclosingRange enclosingRange: NSRange
            ) -> [NSValue] {
                let source = textView.text ?? ""
                let styled: [StyledRange] = if let cache = parseCache,
                                               cache.length == (source as NSString).length {
                    cache.styled
                } else {
                    MarkdownHighlighter.parse(source)
                }
                return ProofingExclusions.writingToolsIgnoredRanges(
                    in: source, styled: styled, enclosing: enclosingRange
                ).map { NSValue(range: $0) }
            }

            /// A full pass: anything that is not a text edit (mode, theme,
            /// folds, a swapped note, the first styling).
            func restyle(_ textView: UITextView) {
                restyle(textView, afterEdit: false)
            }

            /// After a text edit: the same result, written only where the
            /// edit can have changed something.
            func restyleAfterEdit(_ textView: UITextView) {
                restyle(textView, afterEdit: true)
            }

            private func restyle(_ textView: UITextView, afterEdit: Bool) {
                let source = textView.text ?? ""
                let cursor = cursorParagraph(textView)
                lastCursorLine = cursor
                let scope = livePreview ? RevealScope.at(textView.selectedRange, in: source) : nil
                let started = ContinuousClock.now
                let styled = MarkdownHighlighter.parse(source)
                let groups = SyntaxMarkers.markerGroups(in: source, styled: styled)
                lastParseTime = ContinuousClock.now - started
                headingInfos = HeadingFolding.headings(in: source, styled: styled)
                let folds = HeadingFolding.foldRanges(
                    foldedKeys: foldedKeys, in: source, styled: styled
                )
                styledStorage.restyle(
                    textView.textStorage,
                    theme: theme,
                    to: StyleSnapshot(
                        text: source, styled: styled, groups: groups, folds: folds, reveal: scope
                    ),
                    afterEdit: afterEdit,
                    dimOutside: focusMode ? cursor : nil
                )
                codeRegions = CodeCardRegions.regions(in: textView.text ?? "", styled: styled)
                tableRegions = TableGrid.regions(in: textView.text ?? "", styled: styled)
                parseCache = EditorParseCache(
                    length: (source as NSString).length, styled: styled, groups: groups, folds: folds
                )
                revealScope = scope
                tagChipRanges = styled.compactMap { item in
                    switch item.kind {
                    case let .tag(name):
                        (item.range, MarkdownTheme.tagColor(name))
                    case .mention:
                        (item.range, MarkdownTheme.mentionColor)
                    case let .kindToken(kind):
                        (item.range, MarkdownTheme.kindColor(kind))
                    default:
                        nil
                    }
                }
                frontmatterLength = MarkdownDocument(source: textView.text ?? "").bodyUTF16Offset
                currentStyledRanges = styled
                publishSelectionContext(for: textView)
            }

            private func scheduleRestyle(_ textView: UITextView) {
                pendingRestyle?.cancel()
                // The text moved: the cached parse no longer describes it,
                // so the caret path must not build on it.
                parseCache = nil
                guard ((textView.text ?? "") as NSString).length > Self.debounceThresholdUTF16,
                      lastParseTime > parseBudget
                else {
                    restyleAfterEdit(textView)
                    return
                }
                pendingRestyle = Task { [weak self, weak textView] in
                    try? await Task.sleep(for: .milliseconds(150))
                    guard !Task.isCancelled, let self, let textView else { return }
                    restyleAfterEdit(textView)
                }
            }

            /// The storage's characters changed (its restyle comes later).
            /// The cached parse is void at once, also for an edit that keeps
            /// the length, and the layout positions move with the text: a
            /// windowed restyle does not lay out the lines below again.
            private func charactersEdited(_ edit: EditDelta) {
                parseCache = nil
                guard edit.changeInLength != 0 else { return }
                codeRegions = edit.moved(codeRegions)
                tableRegions = edit.moved(tableRegions)
                tagChipRanges = edit.moved(tagChipRanges)
                headingInfos = edit.moved(headingInfos)
                frontmatterLength = edit.moved(frontmatterLength: frontmatterLength)
            }

            private func cursorParagraph(_ textView: UITextView) -> NSRange {
                let ns = (textView.text ?? "") as NSString
                let location = min(textView.selectedRange.location, ns.length)
                return ns.paragraphRange(for: NSRange(location: location, length: 0))
            }

            public func textViewDidChange(_ textView: UITextView) {
                text.wrappedValue = textView.text
                scheduleRestyle(textView)
            }

            /// Tab / Shift-Tab (hardware keyboard): the structure-aware indent.
            /// A refusal is silent on iOS.
            @discardableResult
            func performIndent(outdent: Bool, on textView: UITextView) -> IndentOutcome {
                let full = textView.text ?? ""
                let selection = textView.selectedRange
                let outcome = outdent
                    ? ListIndentation.outdent(in: full, selection: selection)
                    : ListIndentation.indent(in: full, selection: selection)
                if case let .edit(edit) = outcome {
                    textView.textStorage.replaceCharacters(in: edit.range, with: edit.replacement)
                    textView.selectedRange = edit.selection
                    restyle(textView)
                    Task { @MainActor in text.wrappedValue = textView.text }
                }
                return outcome
            }

            /// A typed backtick or Backspace that concerns a code fence.
            private func fenceEdit(
                in text: String, replacing range: NSRange, with replacement: String, view: UITextView
            ) -> EditResult? {
                guard view.markedTextRange == nil else { return nil }
                let selection = view.selectedRange
                if replacement == "`", range == selection {
                    return FenceTyping.backtick(in: text, selection: selection)
                }
                if replacement.isEmpty, range.length == 1,
                   selection == NSRange(location: NSMaxRange(range), length: 0) {
                    return FenceTyping.deleteBackward(in: text, selection: selection)
                }
                return nil
            }

            public func textView(
                _ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText replacement: String
            ) -> Bool {
                if replacement == "\t" {
                    switch performIndent(outdent: false, on: textView) {
                    case .edit, .refused: return false
                    case .notApplicable: return true
                    }
                }
                let full = textView.text ?? ""
                // Through the view's own undo: the typed backticks before it
                // are in UIKit's, which would otherwise undo them alone.
                if let view = textView as? MarkdownUITextView,
                   let edit = fenceEdit(in: full, replacing: range, with: replacement, view: view) {
                    view.insertMarkdown(edit.replacement, replacing: edit.range)
                    view.selectedRange = edit.selection
                    return false
                }
                let edit: EditResult? = switch replacement {
                case "\n" where range.length == 0:
                    MarkdownEditing.newlineContinuation(in: full, selection: range)
                default:
                    nil
                }
                guard let edit else {
                    // New text takes the look of its line at once.
                    if !replacement.isEmpty, textView.markedTextRange == nil {
                        textView.typingAttributes = MarkdownHighlighter.typingAttributes(
                            in: textView.textStorage, at: range.location, theme: theme
                        )
                    }
                    return true
                }
                textView.textStorage.replaceCharacters(in: edit.range, with: edit.replacement)
                textView.selectedRange = edit.selection
                restyle(textView)
                Task { @MainActor in text.wrappedValue = textView.text }
                return false
            }

            public func textContentStorage(
                _ textContentStorage: NSTextContentStorage, textParagraphWith range: NSRange
            ) -> NSTextParagraph? {
                guard livePreview,
                      !codeRegions.contains(where: { NSIntersectionRange($0.range, range).length > 0 }),
                      let storage = textContentStorage.textStorage,
                      NSMaxRange(range) <= storage.length,
                      let swapped = ListGlyphSubstitution.substituted(
                          paragraph: storage.attributedSubstring(from: range)
                      )
                else { return nil }
                return NSTextParagraph(attributedString: swapped)
            }

            public func textLayoutManager(
                _ textLayoutManager: NSTextLayoutManager,
                textLayoutFragmentFor _: NSTextLocation,
                in textElement: NSTextElement
            ) -> NSTextLayoutFragment {
                if let contentManager = textLayoutManager.textContentManager,
                   let elementRange = textElement.elementRange {
                    let start = contentManager.offset(
                        from: contentManager.documentRange.location, to: elementRange.location
                    )
                    let end = contentManager.offset(
                        from: contentManager.documentRange.location, to: elementRange.endLocation
                    )
                    let paragraphRange = NSRange(location: start, length: max(end - start, 0))
                    // Frontmatter renders as one rounded properties card
                    // sliced across its paragraphs: never a divider (its
                    // "---" fences are not thematic breaks) and never
                    // collapsed, so entering the block moves nothing.
                    if start < frontmatterLength {
                        guard livePreview else {
                            return NSTextLayoutFragment(
                                textElement: textElement, range: textElement.elementRange
                            )
                        }
                        let fragment = FrontmatterLayoutFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.roundsTop = start == 0
                        fragment.roundsBottom = end >= frontmatterLength
                        fragment.fillColor = theme.frontmatterCardBackground
                        return fragment
                    }
                    // The grid draws in BOTH caret states (the pipes stay
                    // visible as the column separators), so there is no
                    // flip between a drawn grid and raw pipes on entry.
                    if livePreview, let table = tableRegions.first(where: {
                        NSIntersectionRange($0.range, paragraphRange).length > 0
                    }), let row = table.rows.first(where: {
                        NSIntersectionRange($0.range, paragraphRange).length > 0
                    }) {
                        let fragment = TableRowLayoutFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.isSeparator = row.isSeparator
                        fragment.isHeader = row.range == table.rows.first?.range
                        fragment.isFirstRow = fragment.isHeader
                        fragment.isLastRow = row.range == table.rows.last?.range
                        fragment.theme = theme
                        return fragment
                    }
                    if livePreview, let region = codeRegions.first(where: {
                        NSIntersectionRange($0.range, paragraphRange).length > 0
                    }) {
                        let fragment = CodeCardLayoutFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.roundsTop = paragraphRange.location <= region.range.location
                        fragment.roundsBottom = NSMaxRange(paragraphRange) >= NSMaxRange(region.range)
                        fragment.badge = fragment.roundsTop ? region.language : nil
                        fragment.fillColor = theme.surfaceBackground
                        fragment.badgeColor = theme.secondaryColor
                        return fragment
                    }
                    if let heading = headingInfos.first(where: {
                        NSIntersectionRange($0.range, paragraphRange).length > 0
                    }) {
                        let fragment = HeadingFoldFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.folded = foldedKeys.contains(heading.key)
                        // Touch has no hover — chevrons stay visible on iOS.
                        fragment.hovered = true
                        return fragment
                    }
                    let chipHits = !livePreview ? [] : tagChipRanges.filter {
                        NSIntersectionRange($0.range, paragraphRange).length > 0
                    }
                    if !chipHits.isEmpty {
                        let fragment = TagChipLayoutFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.chips = chipHits.map { hit in
                            (
                                NSRange(
                                    location: hit.range.location - paragraphRange.location,
                                    length: hit.range.length
                                ),
                                hit.color
                            )
                        }
                        let chipFont = theme.tagChipFont
                        fragment.glyphAscent = chipFont.ascender
                        fragment.glyphDescent = chipFont.descender
                        return fragment
                    }
                }
                // Source draws nothing over the raw syntax (spec E07).
                if livePreview, let paragraph = textElement as? NSTextParagraph {
                    let content = paragraph.attributedString.string
                    if BlockquoteDetection.isQuoteParagraph(content) {
                        let fragment = QuoteBarLayoutFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.barColor = theme.quoteAccent
                        return fragment
                    }
                    if ThematicBreakDetection.isRuleParagraph(content) {
                        let fragment = RuleLayoutFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.lineColor = theme.focusDimColor
                        return fragment
                    }
                    if let source = ImageThumbnails.standaloneImageSource(content) {
                        let fragment = ImageLayoutFragment(
                            textElement: textElement, range: textElement.elementRange
                        )
                        fragment.source = source
                        fragment.baseURL = imageBase
                        return fragment
                    }
                }
                return NSTextLayoutFragment(textElement: textElement, range: textElement.elementRange)
            }

            public func textViewDidChangeSelection(_ textView: UITextView) {
                publishSelectionContext(for: textView)
                guard livePreview || focusMode else { return }
                let cursor = cursorParagraph(textView)
                // Focus mode's dim region moves with the caret's paragraph,
                // so it stays a whole-document pass.
                if focusMode {
                    if cursor != lastCursorLine {
                        // The dim region moved with the paragraph: whole-
                        // document pass.
                        restyle(textView)
                    } else {
                        // Same paragraph, so the dim region is unchanged —
                        // exactly updateReveal's precondition — and the
                        // narrow reveal must still follow the caret
                        // (critic-caught: it was frozen in Focus mode).
                        applyRevealUpdate(textView, cursor: cursor, dimOutside: cursor)
                    }
                    return
                }
                applyRevealUpdate(textView, cursor: cursor)
            }

            /// Live Preview caret move: reuse the cached parse and re-apply
            /// attributes only where the reveal flipped — no parse, no
            /// whole-note restyle. Mirrors the macOS coordinator.
            private func applyRevealUpdate(_ textView: UITextView, cursor: NSRange, dimOutside: NSRange? = nil) {
                let storage = textView.textStorage
                guard let cache = parseCache, cache.length == storage.length else {
                    // The text just changed; its own (possibly debounced)
                    // restyle owns the reveal.
                    return
                }
                lastCursorLine = cursor
                let scope = livePreview
                    ? RevealScope.at(textView.selectedRange, in: textView.text ?? "") : nil
                guard scope != revealScope else { return }
                MarkdownHighlighter.updateReveal(
                    storage,
                    theme: theme,
                    styled: cache.styled,
                    groups: cache.groups,
                    from: revealScope,
                    to: scope,
                    dimOutside: dimOutside,
                    foldRanges: cache.folds
                )
                styledStorage.revealMoved(in: storage, from: revealScope, to: scope)
                revealScope = scope
            }

            private func publishSelectionContext(for textView: UITextView) {
                guard let onSelectionContext else { return }
                let context = SelectionContext.at(textView.selectedRange, ranges: currentStyledRanges)
                guard context != lastPublishedContext else { return }
                lastPublishedContext = context
                onSelectionContext(context)
            }

            // MARK: Checkbox taps

            private func checkboxToken(at point: CGPoint, in textView: UITextView) -> TaskCheckboxToken? {
                guard let position = textView.closestPosition(to: point) else { return nil }
                let index = textView.offset(from: textView.beginningOfDocument, to: position)
                let text = textView.text ?? ""
                let tokens = TaskCheckboxes.tokens(in: text, styled: MarkdownHighlighter.parse(text))
                // A tap "on" the token includes its trailing edge.
                return tokens.first {
                    NSLocationInRange(index, $0.range) || NSMaxRange($0.range) == index
                }
            }

            public func gestureRecognizer(
                _ gestureRecognizer: UIGestureRecognizer,
                shouldReceive touch: UITouch
            ) -> Bool {
                guard let textView = gestureRecognizer.view as? UITextView else { return false }
                return checkboxToken(at: touch.location(in: textView), in: textView) != nil
            }

            @objc func handleCheckboxTap(_ gesture: UITapGestureRecognizer) {
                guard let textView = gesture.view as? UITextView,
                      let token = checkboxToken(at: gesture.location(in: textView), in: textView),
                      let updated = RecurrenceEngine.completeTask(in: textView.text ?? "", tokenRange: token.range)
                else { return }
                textView.text = updated
                text.wrappedValue = updated
                restyle(textView)
            }
        }
    }
#endif
