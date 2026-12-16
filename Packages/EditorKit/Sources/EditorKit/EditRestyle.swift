import Foundation
import MarkdownKit

#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

// A text edit restyles only what it can have changed (spec
// editor-modes/01). `EditRestyle` works out the windows from the styled state
// before and after the edit; `MarkdownHighlighter.restyleEdit` writes them;
// `StyledStorage` remembers, for a coordinator, what the storage currently
// holds. The invariant: the result equals a full pass, attribute for
// attribute. Whenever that is in doubt the answer is nil = do a full pass.

/// What changed between two versions of the text, in UTF-16 offsets.
public struct EditDelta: Equatable, Sendable {
    /// The replaced range, in the OLD text.
    public let oldRange: NSRange
    /// What replaced it, in the NEW text. Starts where `oldRange` starts.
    public let newRange: NSRange

    public var changeInLength: Int {
        newRange.length - oldRange.length
    }

    /// The smallest replacement that turns `old` into `new` (common prefix
    /// and suffix); nil when the texts are equal.
    public static func between(_ old: String, _ new: String) -> EditDelta? {
        let before = Array(old.utf16)
        let after = Array(new.utf16)
        let shorter = min(before.count, after.count)
        var prefix = 0
        while prefix < shorter, before[prefix] == after[prefix] {
            prefix += 1
        }
        if prefix == before.count, prefix == after.count {
            return nil
        }
        var suffix = 0
        while suffix < shorter - prefix,
              before[before.count - 1 - suffix] == after[after.count - 1 - suffix] {
            suffix += 1
        }
        return EditDelta(
            oldRange: NSRange(location: prefix, length: before.count - suffix - prefix),
            newRange: NSRange(location: prefix, length: after.count - suffix - prefix)
        )
    }

    /// The delta for a known replaced range (`edited`, in the new text): what
    /// the text storage reported, rather than what the characters suggest.
    /// The two differ when text is replaced by a partly equal copy (a
    /// re-aligned table, a toggled task line) or repeats its surroundings (a
    /// line pasted above itself): those characters are new to the storage and
    /// carry no styling, which comparing strings cannot see. Nil when the
    /// texts also differ outside `edited`.
    static func covering(_ edited: NSRange, from old: String, to new: String) -> EditDelta? {
        let before = Array(old.utf16)
        let after = Array(new.utf16)
        let oldLength = edited.length - (after.count - before.count)
        guard edited.location >= 0, edited.length >= 0, oldLength >= 0,
              NSMaxRange(edited) <= after.count,
              before[..<edited.location] == after[..<edited.location],
              before[(edited.location + oldLength)...] == after[NSMaxRange(edited)...]
        else { return nil }
        return EditDelta(
            oldRange: NSRange(location: edited.location, length: oldLength),
            newRange: edited
        )
    }

    /// Maps an OLD offset to the NEW text: unchanged up to the start of
    /// `oldRange`, shifted from its end on, nil strictly inside it.
    public func mapped(_ offset: Int) -> Int? {
        if offset <= oldRange.location {
            return offset
        }
        return offset >= NSMaxRange(oldRange) ? offset + changeInLength : nil
    }

    /// Maps an OLD range to the NEW text. Text inserted exactly at an edge
    /// stays outside the range; an edge strictly inside `oldRange` moves to
    /// the matching edge of `newRange`.
    func mappedRange(_ range: NSRange) -> NSRange {
        let start = range.location >= NSMaxRange(oldRange)
            ? range.location + changeInLength
            : min(range.location, oldRange.location)
        let end = NSMaxRange(range) <= oldRange.location
            ? NSMaxRange(range)
            : max(NSMaxRange(range), NSMaxRange(oldRange)) + changeInLength
        return NSRange(location: start, length: max(end - start, 0))
    }
}

/// Everything one styled state of the storage was built from.
public struct StyleSnapshot: Sendable {
    public let text: String
    public let styled: [StyledRange]
    public let groups: [SyntaxMarkers.MarkerGroup]
    public let folds: [NSRange]
    /// Nil = Source.
    public var reveal: RevealScope?

    public init(
        text: String,
        styled: [StyledRange],
        groups: [SyntaxMarkers.MarkerGroup],
        folds: [NSRange],
        reveal: RevealScope?
    ) {
        self.text = text
        self.styled = styled
        self.groups = groups
        self.folds = folds
        self.reveal = reveal
    }
}

public enum EditRestyle {
    /// Above this share of the note, one full pass replaces the windows.
    static let fullPassShare = 0.5
    /// Every window repeats the pass's whole-note lookups, so many small
    /// windows cost more than one full pass.
    private static let maxWindows = 24

    /// Paragraph-aligned, coalesced windows in NEW coordinates outside which
    /// a full pass at `new` would write exactly the attributes the storage
    /// already holds. Nil = do a full pass.
    ///
    /// - Parameter edited: the range the storage reported as replaced, in the
    ///   new text. Without it the edit is derived from the two texts.
    public static func dirtyWindows(
        from old: StyleSnapshot, to new: StyleSnapshot, edited: NSRange? = nil
    ) -> [NSRange]? {
        dirtyWindows(from: old, to: new, edited: edited, fullPassShare: fullPassShare)
    }

    static func dirtyWindows(
        from old: StyleSnapshot, to new: StyleSnapshot, edited: NSRange?, fullPassShare: Double
    ) -> [NSRange]? {
        guard (old.reveal == nil) == (new.reveal == nil) else { return nil }
        let delta: EditDelta? = if let edited {
            EditDelta.covering(edited, from: old.text, to: new.text)
        } else {
            EditDelta.between(old.text, new.text)
        }
        guard let delta, old.folds.map(delta.mappedRange) == new.folds else { return nil }

        let ns = new.text as NSString
        let paragraphs = editedParagraphs(delta, from: old.text as NSString, to: ns)
        let neighbourhood = addingNeighbours(to: paragraphs, in: ns)
        var dirty = [neighbourhood]
        dirty += changedSpans(
            from: old, to: new, delta: delta, paragraphs: paragraphs, neighbourhood: neighbourhood
        )
        dirty += changedFrontmatter(from: old, to: new, delta: delta, paragraphs: paragraphs)
        dirty += changedHiding(from: old, to: new, delta: delta)

        let windows = MarkdownHighlighter.paragraphWindows(for: dirty, in: ns)
        let covered = windows.reduce(0) { $0 + $1.length }
        guard windows.count <= maxWindows,
              Double(covered) <= Double(ns.length) * fullPassShare
        else { return nil }
        return windows
    }

    // MARK: - The edited lines

    /// The paragraphs `delta` wrote into. The one starting at its end counts
    /// when it is the rest of a line the edit split, not when it was a line of
    /// its own before: AppKit reports a keystroke as replacing everything up
    /// to the end of its line.
    private static func editedParagraphs(
        _ delta: EditDelta, from old: NSString, to new: NSString
    ) -> NSRange {
        let paragraphs = new.paragraphRange(for: delta.newRange)
        let oldEnd = NSRange(location: NSMaxRange(delta.oldRange), length: 0)
        guard old.paragraphRange(for: oldEnd).location != oldEnd.location else { return paragraphs }
        let newEnd = NSRange(location: NSMaxRange(delta.newRange), length: 0)
        return NSUnionRange(paragraphs, new.paragraphRange(for: newEnd))
    }

    /// One paragraph more on each side: a layout fragment's drawing can
    /// depend on the line next to it (a card's rounded corners) with no
    /// attribute change.
    private static func addingNeighbours(to paragraphs: NSRange, in ns: NSString) -> NSRange {
        var result = paragraphs
        if result.location > 0 {
            result = NSUnionRange(
                result, ns.paragraphRange(for: NSRange(location: result.location - 1, length: 0))
            )
        }
        if NSMaxRange(result) < ns.length {
            result = NSUnionRange(
                result, ns.paragraphRange(for: NSRange(location: NSMaxRange(result), length: 0))
            )
        }
        return result
    }

    // MARK: - Parsed ranges

    /// The kinds sharing one range, in the order the parse lists them.
    private struct Span {
        /// In the new text.
        let range: NSRange
        /// Where the range started in the text it was parsed from.
        let source: Int
        var kinds: [MarkdownElementKind] = []
    }

    /// The parsed ranges whose effect outside the edited lines changed, each
    /// over its full extent.
    private static func changedSpans(
        from old: StyleSnapshot, to new: StyleSnapshot, delta: EditDelta,
        paragraphs: NSRange, neighbourhood: NSRange
    ) -> [NSRange] {
        let oldText = old.text as NSString
        let newText = new.text as NSString
        var dirty: [NSRange] = []

        var before: [NSRange: Span] = [:]
        for item in old.styled where NSMaxRange(item.range) <= oldText.length {
            let range = delta.mappedRange(item.range)
            if delta.mapped(item.range.location) == nil {
                dirty.append(range)
            } else {
                before[range, default: Span(range: range, source: item.range.location)]
                    .kinds.append(styleKey(item.kind))
            }
        }
        var after: [NSRange: Span] = [:]
        for item in new.styled where NSMaxRange(item.range) <= newText.length {
            after[item.range, default: Span(range: item.range, source: item.range.location)]
                .kinds.append(styleKey(item.kind))
        }

        /// A range that is still there can matter when the edit is inside it.
        func checkKept(_ range: NSRange, was previous: Span) {
            guard NSIntersectionRange(range, paragraphs).length > 0 else { return }
            if !previous.kinds.allSatisfy(isContainer) {
                // Inline spans, headings, images and tables read their whole
                // text (delimiters, rows, "is this line only an image").
                dirty.append(range)
            } else if previous.kinds.contains(.listItem),
                      NSLocationInRange(range.location, paragraphs),
                      itemHead(at: previous.source, in: oldText) != itemHead(at: range.location, in: newText) {
                // The item's other lines hang under its marker.
                dirty.append(range)
            }
        }

        var gone: [Int: [Span]] = [:]
        for (range, span) in before where after[range]?.kinds != span.kinds {
            gone[range.location, default: []].append(span)
        }
        for (range, span) in after {
            if let previous = before[range], previous.kinds == span.kinds {
                checkKept(range, was: previous)
                continue
            }
            // A container that only grew or shrank at the edited lines covers
            // the same text everywhere else: typing at the end of the last
            // nested item must not restyle every list around it.
            let candidates = gone[range.location] ?? []
            if endsInEdit(range, paragraphs, neighbourhood), span.kinds.allSatisfy(isContainer),
               let index = candidates.firstIndex(where: {
                   $0.kinds == span.kinds && endsInEdit($0.range, paragraphs, neighbourhood)
               }) {
                checkKept(range, was: candidates[index])
                gone[range.location]?.remove(at: index)
                continue
            }
            dirty.append(range)
        }
        dirty += gone.values.joined().map(\.range)
        return dirty
    }

    /// The last character sits on an edited line or the one after. Then the
    /// line before it (a code card's last drawn line above a closing fence)
    /// is in the neighbourhood as well.
    private static func endsInEdit(
        _ range: NSRange, _ paragraphs: NSRange, _ neighbourhood: NSRange
    ) -> Bool {
        NSMaxRange(range) > paragraphs.location && NSMaxRange(range) <= NSMaxRange(neighbourhood)
    }

    /// Kinds that style each covered line on its own.
    private static func isContainer(_ kind: MarkdownElementKind) -> Bool {
        switch kind {
        case .listItem, .taskCheckbox, .blockQuote, .codeBlock: true
        default: false
        }
    }

    /// `kind` without the payload no attribute depends on. A wikilink's
    /// payload holds absolute offsets, so it would differ below every edit.
    private static func styleKey(_ kind: MarkdownElementKind) -> MarkdownElementKind {
        switch kind {
        case .wikilink: anyWikilink
        case .link: .link(destination: nil)
        case .image: .image(source: nil)
        default: kind
        }
    }

    private static let anyWikilink = MarkdownElementKind.wikilink(Wikilink(
        raw: "", target: "", heading: nil, blockId: nil, alias: nil, isEmbed: false,
        range: NSRange(location: 0, length: 0), targetRange: NSRange(location: 0, length: 0)
    ))

    /// An item's marker line up to its content: leading whitespace, marker,
    /// checkbox token and the whitespace between them. Its width places the
    /// item's continuation lines (`ListIndentLayout`).
    private static func itemHead(at location: Int, in ns: NSString) -> String {
        let line = ns.paragraphRange(for: NSRange(location: location, length: 0))
        let limit = NSMaxRange(line)
        var index = location
        func skipBlanks() {
            while index < limit, ns.character(at: index) == 0x20 || ns.character(at: index) == 0x09 {
                index += 1
            }
        }
        while index < limit, (0x30 ... 0x39).contains(ns.character(at: index)) {
            index += 1
        }
        index = min(index + 1, limit) // - * + . )
        skipBlanks()
        if index + 3 <= limit, ns.character(at: index) == 0x5B, ns.character(at: index + 2) == 0x5D {
            index += 3
            skipBlanks()
        }
        return ns.substring(with: NSRange(location: line.location, length: index - line.location))
    }

    // MARK: - Frontmatter

    /// The whole block (and where the old one was) when the edit is inside
    /// it, its extent changed, or the caret entered or left it.
    private static func changedFrontmatter(
        from old: StyleSnapshot, to new: StyleSnapshot, delta: EditDelta, paragraphs: NSRange
    ) -> [NSRange] {
        let before = FrontmatterStyling.blockRange(in: old.text)
        let after = FrontmatterStyling.blockRange(in: new.text)
        guard before != nil || after != nil else { return [] }
        let mapped = before.map(delta.mappedRange)
        let touched = [mapped, after].contains { block in
            block.map { NSIntersectionRange($0, paragraphs).length > 0 } ?? false
        }
        let focusBefore = before.flatMap { old.reveal?.revealsBlock($0) }
        let focusAfter = after.flatMap { new.reveal?.revealsBlock($0) }
        guard touched || mapped != after || focusBefore != focusAfter else { return [] }
        return [mapped, after].compactMap(\.self)
    }

    // MARK: - Hidden syntax

    private struct HiddenMark: Hashable {
        let range: NSRange
        /// A thematic break's dashes go clear at full size; markers collapse.
        let isRule: Bool
    }

    /// Markers hidden in one state and not in the other: the edit changed
    /// them, or the caret moved onto or off them.
    private static func changedHiding(
        from old: StyleSnapshot, to new: StyleSnapshot, delta: EditDelta
    ) -> [NSRange] {
        let before = Set(hiddenMarks(in: old).map {
            HiddenMark(range: delta.mappedRange($0.range), isRule: $0.isRule)
        })
        return before.symmetricDifference(hiddenMarks(in: new)).map(\.range)
    }

    /// What `applyAttributes` hides for this state.
    private static func hiddenMarks(in snapshot: StyleSnapshot) -> Set<HiddenMark> {
        guard let reveal = snapshot.reveal else { return [] }
        var marks = Set<HiddenMark>()
        for group in snapshot.groups {
            for marker in group.markers where !reveal.reveals(marker, of: group) {
                marks.insert(HiddenMark(range: marker, isRule: false))
            }
        }
        for item in snapshot.styled
            where item.kind == .thematicBreak && !reveal.revealsBlock(item.range) {
            marks.insert(HiddenMark(range: item.range, isRule: true))
        }
        return marks
    }
}

// MARK: - What the storage holds

/// One coordinator's record of the styled state its text storage holds, and of
/// the characters replaced since. It listens to the storage itself, so typing,
/// paste, undo, input methods and commands are all seen, and several edits
/// before one restyle (the typing debounce) add up.
@MainActor
final class StyledStorage: NSObject {
    private weak var storage: NSTextStorage?
    /// The state the attributes reflect, apart from `edited`. Nil = unknown,
    /// so the next pass is a full one.
    private var snapshot: StyleSnapshot?
    private var theme: MarkdownTheme?
    private var tagColors: [String: PlatformColor] = [:]
    /// The characters replaced since `snapshot`, in the current text.
    private var edited: NSRange?

    /// Called while the storage processes a character edit, before layout.
    var onEdit: (@MainActor (EditDelta) -> Void)?
    /// `EditRestyle.fullPassShare`; tests raise it to reach the windowed path
    /// on short texts.
    var fullPassShare = EditRestyle.fullPassShare

    /// Styles `storage` for `new`. `afterEdit` allows the windowed pass, which
    /// still needs this very storage to hold a known state in the same theme
    /// and tag colours (a colour picked elsewhere in the app); anything else
    /// is a full pass. Returns the windows written.
    @discardableResult
    func restyle(
        _ storage: NSTextStorage, theme: MarkdownTheme, to new: StyleSnapshot,
        afterEdit: Bool, dimOutside: NSRange? = nil
    ) -> [NSRange] {
        let colors = Self.tagColors(in: new.styled)
        let sameColors = colors.allSatisfy { name, color in
            tagColors[name].map { $0 == color } ?? true
        }
        let isKnown = afterEdit && storage === self.storage && edited != nil && sameColors
            && self.theme.map { Self.styleAlike($0, theme) } ?? false
        let windows = MarkdownHighlighter.restyleEdit(
            storage, theme: theme, from: isKnown ? snapshot : nil, to: new,
            edited: edited, dimOutside: dimOutside, fullPassShare: fullPassShare
        )
        observe(storage)
        // Focus mode's dimming is not part of the snapshot.
        snapshot = dimOutside == nil ? new : nil
        self.theme = theme
        tagColors = colors
        edited = nil
        return windows
    }

    /// A caret move re-styled `storage` from one reveal to another.
    func revealMoved(in storage: NSTextStorage, from old: RevealScope?, to new: RevealScope?) {
        if storage === self.storage, snapshot?.reveal == old {
            snapshot?.reveal = new
        } else {
            invalidate()
        }
    }

    /// Something else wrote attributes: the next pass is a full one.
    func invalidate() {
        snapshot = nil
    }

    private func observe(_ storage: NSTextStorage) {
        guard storage !== self.storage else { return }
        NotificationCenter.default.removeObserver(self)
        NotificationCenter.default.addObserver(
            self, selector: #selector(storageDidProcessEditing(_:)),
            name: NSTextStorage.didProcessEditingNotification, object: storage
        )
        self.storage = storage
    }

    @objc private func storageDidProcessEditing(_ notification: Notification) {
        guard let storage, notification.object as? NSTextStorage === storage,
              storage.editedMask.contains(.editedCharacters)
        else { return }
        let range = storage.editedRange
        let edit = EditDelta(
            oldRange: NSRange(
                location: range.location, length: max(range.length - storage.changeInLength, 0)
            ),
            newRange: range
        )
        edited = edited.map { NSUnionRange(edit.mappedRange($0), range) } ?? range
        onEdit?(edit)
    }

    private static func tagColors(in styled: [StyledRange]) -> [String: PlatformColor] {
        var colors: [String: PlatformColor] = [:]
        for item in styled {
            if case let .tag(name) = item.kind, colors[name] == nil {
                colors[name] = MarkdownTheme.tagColor(name)
            }
        }
        return colors
    }

    /// Same attributes for every kind (the find colour is not one of them).
    private static func styleAlike(_ one: MarkdownTheme, _ other: MarkdownTheme) -> Bool {
        one.baseFontSize == other.baseFontSize && one.fontDesign == other.fontDesign
            && one.headingScale == other.headingScale
            && one.textColor == other.textColor && one.accentColor == other.accentColor
            && one.codeBackground == other.codeBackground && one.secondaryColor == other.secondaryColor
    }
}

// MARK: - Layout positions

/// The positions the layout-fragment delegate reads, moved with an edit. A
/// windowed restyle leaves the fragments below the edit alone, so one built
/// between the edit and its (possibly debounced) restyle has to be right.
extension EditDelta {
    /// Nil when the range starts inside the replaced text: nothing is left of
    /// it, and the lines it was on are being restyled.
    private func moved(_ range: NSRange) -> NSRange? {
        mapped(range.location) == nil ? nil : mappedRange(range)
    }

    func moved(_ regions: [CodeCardRegions.Region]) -> [CodeCardRegions.Region] {
        regions.compactMap { region in
            moved(region.range).map { CodeCardRegions.Region(range: $0, language: region.language) }
        }
    }

    /// Only tables below the edit. One the edit reaches into is restyled whole
    /// anyway, and the caret tracking that aligns a table on leaving it relies
    /// on that region staying put until then.
    func moved(_ regions: [TableGrid.Region]) -> [TableGrid.Region] {
        regions.map { region in
            guard region.range.location >= NSMaxRange(oldRange) else { return region }
            return TableGrid.Region(range: mappedRange(region.range), rows: region.rows.map { row in
                TableGrid.Row(
                    range: mappedRange(row.range), cells: row.cells, isSeparator: row.isSeparator
                )
            })
        }
    }

    func moved(_ headings: [HeadingFolding.HeadingInfo]) -> [HeadingFolding.HeadingInfo] {
        headings.compactMap { heading in
            moved(heading.range).map {
                HeadingFolding.HeadingInfo(range: $0, level: heading.level, title: heading.title)
            }
        }
    }

    func moved(_ chips: [(range: NSRange, color: PlatformColor)]) -> [(range: NSRange, color: PlatformColor)] {
        chips.compactMap { chip in
            moved(chip.range).map { (range: $0, color: chip.color) }
        }
    }

    /// The frontmatter's length; 0 = none.
    func moved(frontmatterLength length: Int) -> Int {
        length > 0 ? NSMaxRange(mappedRange(NSRange(location: 0, length: length))) : 0
    }
}
