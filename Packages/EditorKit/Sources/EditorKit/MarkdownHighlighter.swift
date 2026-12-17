import Foundation
import MarkdownKit

#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

/// What Live Preview reveals around the caret, Typora-style: block syntax
/// (heading hashes, blockquote prefixes, code fences) reveals for the
/// caret's line, while inline syntax (`**`, `` ` ``, `~~`, `==`, `[[ ]]`,
/// `[text](url)`) reveals only for the span the selection contains or
/// touches. A caret in plain text between two bold spans reveals neither.
///
/// The block-level renderings that also swap with the caret's line —
/// frontmatter, tables, thematic breaks — key off `blockRange`.
public struct RevealScope: Equatable, Sendable {
    /// The selection that opens the scope; length 0 is a plain caret.
    public let selection: NSRange
    /// The paragraph(s) the selection touches.
    public let blockRange: NSRange

    public init(selection: NSRange, blockRange: NSRange) {
        self.selection = selection
        self.blockRange = blockRange
    }

    /// The scope for `selection` in `text`: the selection itself plus the
    /// paragraph(s) it touches.
    public static func at(_ selection: NSRange, in text: String) -> RevealScope {
        let ns = text as NSString
        let location = min(max(selection.location, 0), ns.length)
        let clamped = NSRange(
            location: location,
            length: min(max(selection.length, 0), ns.length - location)
        )
        return RevealScope(selection: clamped, blockRange: ns.paragraphRange(for: clamped))
    }

    /// Block syntax reveals when it sits on a line the selection touches.
    public func revealsBlock(_ range: NSRange) -> Bool {
        NSIntersectionRange(range, blockRange).length > 0
    }

    /// Inline syntax reveals only for a span the selection contains or
    /// touches — either delimiter counts, so a caret parked against a
    /// bold span opens it, but a caret in the plain text between two
    /// spans opens neither.
    public func revealsSpan(_ span: NSRange) -> Bool {
        NSMaxRange(span) >= selection.location && span.location <= NSMaxRange(selection)
    }

    /// Whether this scope reveals `marker`, given the group that owns it.
    ///
    /// A fenced code block's two fences reveal together, for a caret
    /// anywhere from the opening fence to the closing one: a fence that
    /// vanished the moment Return left its line read as deleted (owner
    /// report). Hidden fences keep their row, so this changes colour only.
    public func reveals(_ marker: NSRange, of group: SyntaxMarkers.MarkerGroup) -> Bool {
        if case .codeBlock = group.kind {
            return revealsBlock(group.markers.reduce(group.span) { NSUnionRange($0, $1) })
        }
        return group.isBlockLevel ? revealsBlock(marker) : revealsSpan(group.span)
    }

    /// The spans of `groups` whose markers this scope reveals — the shape
    /// of the reveal, for tests and debugging.
    public func revealedSpans(in groups: [SyntaxMarkers.MarkerGroup]) -> [NSRange] {
        groups.filter { group in
            group.markers.contains { reveals($0, of: group) }
        }.map(\.span)
    }
}

/// Applies theme attributes to an NSTextStorage from one MarkdownStyler
/// parse. Attribute-only edits: never mutates characters, so calling this
/// from a text-change callback cannot recurse.
public enum MarkdownHighlighter {
    /// The styled ranges the editor works from; every styled pass and lookup
    /// starts here. `MarkdownStyler.styleRanges` minus:
    /// - every range that starts inside the frontmatter block: metadata, not
    ///   markdown (`key: value` lines over the closing `---` read as a
    ///   heading);
    /// - every heading made only by an empty bullet under a text line.
    public static func parse(_ text: String) -> [StyledRange] {
        let ns = text as NSString
        let bodyStart = MarkdownDocument(source: text).bodyUTF16Offset
        return MarkdownStyler.styleRanges(in: text).filter { item in
            item.range.location >= bodyStart && !isEmptyBulletHeading(item, in: ns)
        }
    }

    /// A setext heading underlined by a single `-`. CommonMark reads the line
    /// above a new, still empty bullet that way until its first character is
    /// typed; nobody means a heading by it. Two dashes or more stay one.
    private static func isEmptyBulletHeading(_ item: StyledRange, in ns: NSString) -> Bool {
        guard item.kind == .heading(level: 2), NSMaxRange(item.range) <= ns.length else { return false }
        let first = ns.paragraphRange(for: NSRange(location: item.range.location, length: 0))
        let indent = columns(from: first.location, to: item.range.location, in: ns)
        // The underline is the first line of nothing but dashes. The range can
        // run one line past it; a `##` heading has no second line at all.
        var location = NSMaxRange(first)
        while location < NSMaxRange(item.range) {
            let line = ns.paragraphRange(for: NSRange(location: location, length: 0))
            if let dashes = underlineDashes(in: line, headingIndent: indent, of: ns) {
                return dashes == 1
            }
            location = NSMaxRange(line)
        }
        return false
    }

    /// How many dashes `line` underlines with, after its blanks and quote
    /// marks; nil when it is text.
    private static func underlineDashes(
        in line: NSRange, headingIndent: Int, of ns: NSString
    ) -> Int? {
        let end = NSMaxRange(line)
        var index = line.location
        while index < end, [0x20, 0x09, 0x3E].contains(ns.character(at: index)) { // space, tab, >
            index += 1
        }
        // Four columns further in than the heading is a continuation line.
        guard columns(from: line.location, to: index, in: ns) < headingIndent + 4 else { return nil }
        let dashes = index
        while index < end, ns.character(at: index) == 0x2D { // -
            index += 1
        }
        let count = index - dashes
        while index < end, [0x20, 0x09, 0x0A, 0x0D].contains(ns.character(at: index)) {
            index += 1
        }
        return count > 0 && index == end ? count : nil
    }

    /// The width of a line's prefix in columns; a tab runs to the next
    /// multiple of four.
    private static func columns(from start: Int, to end: Int, in ns: NSString) -> Int {
        (start ..< end).reduce(0) { column, index in
            ns.character(at: index) == 0x09 ? column + 4 - column % 4 : column + 1
        }
    }

    /// - Parameter styled: a parse of `storage`'s text the caller already
    ///   has (the editor's coordinator caches one); nil parses here.
    /// - Parameter groups: marker groups for that parse; nil derives them.
    /// - Parameter reveal: Live Preview — syntax markers outside this scope
    ///   are rendered near-invisible. Pass nil for source mode (all markers
    ///   visible, one font and size, weight, slant and colour only).
    /// - Parameter dimOutside: Focus mode — text outside this range (the
    ///   cursor's paragraph) recedes to the theme's dim color.
    /// Returns the styled ranges it used so callers (the editor
    /// coordinators) can derive layout data without a second parse.
    @discardableResult
    public static func highlight(
        _ storage: NSTextStorage,
        theme: MarkdownTheme = .default,
        styled: [StyledRange]? = nil,
        groups: [SyntaxMarkers.MarkerGroup]? = nil,
        reveal: RevealScope? = nil,
        dimOutside: NSRange? = nil,
        foldRanges: [NSRange] = []
    ) -> [StyledRange] {
        let text = storage.string
        let parsed = styled ?? parse(text)
        let fullRange = NSRange(location: 0, length: (text as NSString).length)

        storage.beginEditing()
        applyAttributes(
            storage,
            text: text,
            theme: theme,
            styled: parsed,
            groups: groups ?? SyntaxMarkers.markerGroups(in: text, styled: parsed),
            reveal: reveal,
            dimOutside: dimOutside,
            foldRanges: foldRanges,
            window: fullRange
        )
        storage.endEditing()
        return parsed
    }

    /// Moves the reveal from one scope to another without re-parsing: the
    /// parse cannot change when only the caret moved. Only the paragraphs
    /// whose appearance actually flips are re-styled, so a caret move costs
    /// a line or two of attribute writes instead of a whole-note pass.
    ///
    /// `styled` must be the parse the storage's current text produced (the
    /// editor coordinator caches it and re-parses on every text change),
    /// and `dimOutside` must be the SAME focus region both scopes were
    /// styled with — focus mode moves its dim with the caret, so it does a
    /// full restyle instead of calling this.
    ///
    /// Returns true when something was re-styled.
    @discardableResult
    public static func updateReveal(
        _ storage: NSTextStorage,
        theme: MarkdownTheme = .default,
        styled: [StyledRange],
        groups: [SyntaxMarkers.MarkerGroup]? = nil,
        from old: RevealScope?,
        to new: RevealScope?,
        dimOutside: NSRange? = nil,
        foldRanges: [NSRange] = []
    ) -> Bool {
        let text = storage.string
        let markerGroups = groups ?? SyntaxMarkers.markerGroups(in: text, styled: styled)
        let changed = revealDelta(
            in: text, styled: styled, groups: markerGroups, from: old, to: new
        )
        let windows = paragraphWindows(for: changed, in: text as NSString)
        guard !windows.isEmpty else { return false }

        storage.beginEditing()
        for window in windows {
            applyAttributes(
                storage,
                text: text,
                theme: theme,
                styled: styled,
                groups: markerGroups,
                reveal: new,
                dimOutside: dimOutside,
                foldRanges: foldRanges,
                window: window
            )
        }
        storage.endEditing()
        return true
    }

    /// Re-styles `storage` (which already holds `new.text`) after a text
    /// edit. Writes only the windows `EditRestyle` finds dirty when it can;
    /// otherwise runs the full pass. Either way the attributes end up the
    /// same. Returns the windows it wrote (the full range for a full pass).
    ///
    /// - Parameter old: what `storage` was last styled from; nil = unknown.
    /// - Parameter edited: the range the storage reported as replaced since,
    ///   in the new text; nil derives it from the two texts, which is only
    ///   right when nothing was replaced by an equal copy of itself.
    /// - Parameter dimOutside: Focus mode, whose dim moves with the caret: a
    ///   full pass.
    @discardableResult
    public static func restyleEdit(
        _ storage: NSTextStorage,
        theme: MarkdownTheme = .default,
        from old: StyleSnapshot?,
        to new: StyleSnapshot,
        edited: NSRange? = nil,
        dimOutside: NSRange? = nil
    ) -> [NSRange] {
        restyleEdit(
            storage, theme: theme, from: old, to: new, edited: edited,
            dimOutside: dimOutside, fullPassShare: EditRestyle.fullPassShare
        )
    }

    static func restyleEdit(
        _ storage: NSTextStorage,
        theme: MarkdownTheme,
        from old: StyleSnapshot?,
        to new: StyleSnapshot,
        edited: NSRange?,
        dimOutside: NSRange?,
        fullPassShare: Double
    ) -> [NSRange] {
        guard let old, dimOutside == nil,
              let windows = EditRestyle.dirtyWindows(
                  from: old, to: new, edited: edited, fullPassShare: fullPassShare
              )
        else {
            highlight(
                storage, theme: theme, styled: new.styled, groups: new.groups,
                reveal: new.reveal, dimOutside: dimOutside, foldRanges: new.folds
            )
            return [NSRange(location: 0, length: storage.length)]
        }
        // One editing session per window: the storage reports a session as
        // one range from its first change to its last, so a shared session
        // would lay out everything between two windows again.
        for window in windows {
            storage.beginEditing()
            applyAttributes(
                storage,
                text: new.text,
                theme: theme,
                styled: new.styled,
                groups: new.groups,
                reveal: new.reveal,
                dimOutside: nil,
                foldRanges: new.folds,
                window: window
            )
            storage.endEditing()
        }
        return windows
    }

    /// The ranges whose appearance differs between two reveal scopes for one
    /// parse: markers that flip hidden/visible, plus the block renderings
    /// (thematic breaks, frontmatter) keyed to the caret's line — tables
    /// render identically in both states, so they never enter the delta. An
    /// empty result means the caret move cannot change a single pixel.
    public static func revealDelta(
        in text: String,
        styled: [StyledRange],
        groups: [SyntaxMarkers.MarkerGroup]? = nil,
        from old: RevealScope?,
        to new: RevealScope?
    ) -> [NSRange] {
        let length = (text as NSString).length
        var changed: [NSRange] = []
        /// A nil scope is source mode: everything is revealed.
        func flipped(_ revealed: (RevealScope) -> Bool) -> Bool {
            (old.map(revealed) ?? true) != (new.map(revealed) ?? true)
        }
        for group in groups ?? SyntaxMarkers.markerGroups(in: text, styled: styled) {
            for marker in group.markers where NSMaxRange(marker) <= length {
                if flipped({ $0.reveals(marker, of: group) }) {
                    changed.append(marker)
                }
            }
        }
        for item in styled
            where item.kind == .thematicBreak
            && NSMaxRange(item.range) <= length {
            if flipped({ $0.revealsBlock(item.range) }) {
                changed.append(item.range)
            }
        }
        let frontmatterLength = MarkdownDocument(source: text).bodyUTF16Offset
        if frontmatterLength > 0 {
            let block = NSRange(location: 0, length: min(frontmatterLength, length))
            if flipped({ $0.revealsBlock(block) }) {
                changed.append(block)
            }
        }
        return changed
    }

    /// Paragraph-aligned, coalesced windows covering `ranges`. Attribute
    /// re-application has to be paragraph-aligned because paragraph styles
    /// (list indents, image rows) are per-paragraph attributes.
    static func paragraphWindows(for ranges: [NSRange], in ns: NSString) -> [NSRange] {
        var expanded: [NSRange] = []
        for range in ranges where range.location >= 0 && range.location <= ns.length {
            let clamped = NSRange(
                location: range.location,
                length: min(max(range.length, 0), ns.length - range.location)
            )
            expanded.append(ns.paragraphRange(for: clamped))
        }
        guard !expanded.isEmpty else { return [] }
        expanded.sort { $0.location < $1.location }
        var merged = [expanded[0]]
        for range in expanded.dropFirst() {
            let last = merged[merged.count - 1]
            if range.location <= NSMaxRange(last) {
                merged[merged.count - 1] = NSUnionRange(last, range)
            } else {
                merged.append(range)
            }
        }
        return merged.filter { $0.length > 0 }
    }

    /// The one attribute pipeline, limited to `window`. `highlight` runs it
    /// over the whole storage; `updateReveal` and `restyleEdit` run it over
    /// the paragraphs that changed — same order, same values, so the result is
    /// identical to a full pass.
    private static func applyAttributes(
        _ storage: NSTextStorage,
        text: String,
        theme: MarkdownTheme,
        styled: [StyledRange],
        groups: [SyntaxMarkers.MarkerGroup],
        reveal: RevealScope?,
        dimOutside: NSRange?,
        foldRanges: [NSRange],
        window: NSRange
    ) {
        let ns = text as NSString
        let fullRange = NSRange(location: 0, length: ns.length)
        let clip = NSIntersectionRange(window, fullRange)
        guard clip.length > 0 else { return }
        /// Every write is bounds-guarded (styled ranges can outlive the text
        /// they came from) and clipped to the window.
        func write(_ attributes: [NSAttributedString.Key: Any], _ range: NSRange) {
            guard !attributes.isEmpty, range.location >= 0, NSMaxRange(range) <= fullRange.length
            else { return }
            let target = NSIntersectionRange(range, clip)
            guard target.length > 0 else { return }
            storage.addAttributes(attributes, range: target)
        }

        let source = reveal == nil
        storage.setAttributes(theme.baseAttributes, range: clip)
        for item in styled {
            write(source ? theme.sourceAttributes(for: item.kind) : theme.attributes(for: item.kind), item.range)
        }
        // List lines: indentation from the parsed structure; wrapped lines
        // hang under the item's text. Live amplifies nesting.
        Self.applyListIndents(
            text: text, styled: styled, theme: theme, live: !source, window: clip, write: write
        )
        // Live: standalone image lines reserve room below for the thumbnail
        // the layout fragment draws.
        for item in styled where !source {
            guard case .image = item.kind, NSMaxRange(item.range) <= fullRange.length else { continue }
            let paragraph = ns.paragraphRange(for: item.range)
            guard ImageThumbnails.standaloneImageSource(
                ns.substring(with: paragraph)
            ) != nil else { continue }
            write([.paragraphStyle: theme.imageParagraphStyle], paragraph)
        }
        for token in TaskCheckboxes.tokens(in: text, styled: styled) {
            var attributes = source
                ? theme.sourceCheckboxTokenAttributes(checked: token.checked)
                : theme.checkboxTokenAttributes(checked: token.checked)
            let line = ns.paragraphRange(for: token.range)
            attributes[.link] = Self.toggleURL(at: token.range.location - line.location)
            write(attributes, token.range)
        }
        if let focus = dimOutside {
            let clamped = NSIntersectionRange(focus, fullRange)
            let head = NSRange(location: 0, length: clamped.location)
            let tail = NSRange(
                location: NSMaxRange(clamped),
                length: fullRange.length - NSMaxRange(clamped)
            )
            for region in [head, tail] where region.length > 0 {
                write([.foregroundColor: theme.focusDimColor], region)
            }
        }
        // Source: frontmatter is plain dimmed text, Focus mode or not.
        if source, let block = FrontmatterStyling.blockRange(in: text) {
            write(theme.sourceFrontmatterAttributes, block)
        }
        // Marker hiding comes last so its .clear color survives focus dim.
        if let reveal {
            // Thematic breaks: the drawn divider carries the meaning, so the
            // dashes go clear at FULL size (0.01pt would collapse the row).
            for item in styled
                where item.kind == .thematicBreak
                && !reveal.revealsBlock(item.range)
                && NSMaxRange(item.range) <= fullRange.length {
                write([.foregroundColor: PlatformColor.clear], item.range)
            }
            for group in groups {
                // A fence keeps its row: collapsing it moved the code below
                // by a line whenever the caret came or went.
                let hidden: [NSAttributedString.Key: Any] = if case .codeBlock = group.kind {
                    [.foregroundColor: PlatformColor.clear]
                } else {
                    theme.hiddenMarkerAttributes
                }
                for marker in group.markers where !reveal.reveals(marker, of: group) {
                    write(hidden, marker)
                }
            }
            // The two stable blocks go LAST so nothing inside them can be
            // left collapsed: a 0.01pt run would knock a table's columns out
            // of alignment and resize the frontmatter card.
            //
            // Tables: ONE rendering in both caret states — monospaced lines
            // with dimmed, full-size pipe separators, the rules drawn over
            // them by TableRowLayoutFragment. Entering a table changes
            // nothing but the caret.
            TableStyling.apply(to: storage, text: text, styled: styled, theme: theme, clip: clip)
            // Frontmatter: a properties card (FrontmatterLayoutFragment
            // draws the background). Identical metrics inside and outside —
            // only the colors change — so the block never collapses.
            FrontmatterStyling.apply(
                to: storage, text: text, theme: theme,
                focused: FrontmatterStyling.blockRange(in: text)
                    .map { reveal.revealsBlock($0) } ?? false,
                clip: clip
            )
        }
        // Heading folds hide whole sections (hair-height, like markers) —
        // applied last so nothing re-reveals them.
        for fold in foldRanges {
            write(theme.hiddenMarkerAttributes, fold)
        }
    }

    /// One paragraph style per list line of the parse (`ListIndentLayout`),
    /// for the lines touching `window`. `live` = Live Preview: glyph
    /// substitution and amplified nesting; Source adds no first-line indent.
    static func applyListIndents(
        text: String,
        styled: [StyledRange],
        theme: MarkdownTheme,
        live: Bool,
        window: NSRange,
        write: ([NSAttributedString.Key: Any], NSRange) -> Void
    ) {
        var metrics = ListIndentLayout.Metrics(text: text, theme: theme, live: live)
        for line in ListIndentLayout.lines(in: text, styled: styled, within: window) {
            write([.paragraphStyle: metrics.paragraphStyle(for: line)], line.paragraph)
        }
    }

    /// What text typed at `location` should look like until its restyle runs:
    /// the font, colour and paragraph style of the line it lands on. A plain
    /// text view otherwise types in its own default font, whose other line
    /// height moved everything below for a moment.
    static func typingAttributes(
        in storage: NSTextStorage, at location: Int, theme: MarkdownTheme
    ) -> [NSAttributedString.Key: Any] {
        var result = theme.baseAttributes
        guard location >= 0, location <= storage.length else { return result }
        let line = storage.mutableString.paragraphRange(for: NSRange(location: location, length: 0))
        guard line.length > 0 else { return result }
        let source = storage.attributes(
            at: location > line.location ? location - 1 : location, effectiveRange: nil
        )
        if let style = source[.paragraphStyle] {
            result[.paragraphStyle] = style
        }
        // Next to hidden syntax the base look stands.
        guard let font = source[.font] as? PlatformFont, font.pointSize >= 1,
              let color = source[.foregroundColor] as? PlatformColor, color != PlatformColor.clear
        else { return result }
        result[.font] = font
        result[.foregroundColor] = color
        return result
    }

    /// Custom scheme the editor intercepts to flip a checkbox token. The
    /// offset counts from the start of the token's line, so an edit above a
    /// task leaves its link (and its layout) alone.
    public static func toggleURL(at lineOffset: Int) -> URL {
        URL(string: "notetaker-task://toggle/\(lineOffset)")!
    }

    /// The token's offset in its line if `url` is a checkbox-toggle link.
    public static func toggleOffset(from url: URL) -> Int? {
        guard url.scheme == "notetaker-task", url.host() == "toggle" else { return nil }
        return Int(url.lastPathComponent)
    }

    /// The token a click on a checkbox-toggle link means. `index`, the
    /// character the click was reported at, decides; `pointer` (where the
    /// last mouse event was) is asked only when no token is there, because
    /// the last mouse event need not be this click: an accessibility press
    /// has none of its own, and another task's line fits the link as well.
    static func toggleRange(
        for url: URL, clickedAt index: Int, orPointer pointer: () -> Int?, in text: String
    ) -> NSRange? {
        toggleRange(for: url, at: index, in: text)
            ?? pointer().flatMap { toggleRange(for: url, at: $0, in: text) }
    }

    /// The `[ ]` token a checkbox-toggle link means, for a click at `index`
    /// (any position on the token's line); nil when no token is there.
    static func toggleRange(for url: URL, at index: Int, in text: String) -> NSRange? {
        let ns = text as NSString
        guard let offset = toggleOffset(from: url), offset >= 0, index >= 0, index <= ns.length
        else { return nil }
        let line = ns.paragraphRange(for: NSRange(location: index, length: 0))
        let token = NSRange(location: line.location + offset, length: 3)
        guard NSMaxRange(token) <= NSMaxRange(line),
              ns.character(at: token.location) == 0x5B, // [
              ns.character(at: token.location + 2) == 0x5D // ]
        else { return nil }
        return token
    }
}
