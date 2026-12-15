# 01 — D1: a text edit restyles only the edited paragraph or block

> **Base: `main`** (`origin/main` @ `4e19355`; every file:line below was read there). Branch `fix/editor-restyle-on-edit`, PR into `main`, commit prefix `Editor:`, PROGRESS row **265**.
> Owner defect D1: "On a long page the screen starts flashing." Wave M2: start after specs 03 and 05 are merged to `main` (or start earlier in a worktree and rebase onto them before the final CI run; see `00-overview.md`).

## Scope

On a text edit, the editor re-parses once (unchanged) but re-applies attributes only to the paragraphs whose appearance can have changed, instead of the whole storage. A full pass remains for everything that is not a text edit. Both platforms. No visual change: the result is attribute-for-attribute identical to today's full pass, and a test proves it.

## Verified findings (`origin/main` @ `4e19355`)

- Every keystroke runs a whole-storage attribute pass. `textDidChange` (`MarkdownEditor.swift:606-609`) calls `scheduleRestyle` (`:445-460`), which calls `restyle` (`:399-443`) at once below 20,000 UTF-16 units and after 150 ms above (`debounceThresholdUTF16`, `:360`). `restyle` parses (`MarkdownStyler.styleRanges`, `:406`) and calls `MarkdownHighlighter.highlight`, which runs `applyAttributes` with `window: fullRange` (`MarkdownHighlighter.swift:96-108`); its first write is `storage.setAttributes(theme.baseAttributes, range: clip)` (`:258`).
- iOS has the same path: `textViewDidChange` `:1532-1535`, `scheduleRestyle` `:1510`, `restyle` `:1467`, threshold `:1429`.
- `applyAttributes` already takes a `window` and clips every write to it (`MarkdownHighlighter.swift:233-256`); `updateReveal` uses it for caret moves (`:125-159`) with paragraph-aligned windows (`paragraphWindows`, `:206-227`). Spec `specs/rendering/02-live-preview-core.md` §A left text edits as a full pass ("optional stretch"); this spec builds that stretch.
- The equivalence-test pattern exists: `RevealEquivalenceTests` in `Tests/EditorKitTests/RevealScopeTests.swift` (`attributeDump` `:185-192`, fixtures `:165-180`, `incrementalRevealMatchesFullRestyle` `:251-292`).
- `scheduleRestyle` clears `parseCache` (`:449`), and the caret path refuses to work without it (`applyRevealUpdate`, `:710-717`). Both behaviours stay.
- Custom layout fragments take their drawing parameters from coordinator arrays rebuilt in `restyle` (`codeRegions`, `tableRegions`, `tagChipRanges`, `headingInfos`, `frontmatterLength`, `:421-440`) and are created per paragraph in `textLayoutManager(_:textLayoutFragmentFor:in:)` (`:1077-1198`). A fragment is rebuilt only when its paragraph's attributes are edited, so a fragment whose parameters change without an attribute change (a code card's `roundsBottom` when a line is added below it) needs its paragraph in the window too.
- Not reproduced: no toolchain here. The cause is inferred from the code; acceptance 6 and the device check decide whether it is the whole story.

## Design

### New file `Packages/EditorKit/Sources/EditorKit/EditRestyle.swift` (platform-neutral, Foundation + MarkdownKit)

```swift
/// What changed between two versions of the text, found by common prefix and suffix (UTF-16).
public struct EditDelta: Equatable, Sendable {
    public let oldRange: NSRange   // the replaced range, in the OLD text
    public let newRange: NSRange   // what replaced it, in the NEW text
    public var changeInLength: Int { newRange.length - oldRange.length }
    /// nil when the texts are equal.
    public static func between(_ old: String, _ new: String) -> EditDelta?
    /// Maps an OLD offset to the NEW text: unchanged before `oldRange`, shifted after it,
    /// nil strictly inside it.
    public func mapped(_ offset: Int) -> Int?
}

/// Everything one styled state of the storage was built from.
public struct StyleSnapshot: Sendable {
    public let text: String
    public let styled: [StyledRange]
    public let groups: [SyntaxMarkers.MarkerGroup]
    public let folds: [NSRange]
    public let reveal: RevealScope?     // nil = Source
}

public enum EditRestyle {
    /// Paragraph-aligned, coalesced windows in NEW coordinates outside which a full pass at
    /// `new` would write exactly the attributes the storage already holds. nil = do a full pass.
    public static func dirtyWindows(from old: StyleSnapshot, to new: StyleSnapshot) -> [NSRange]?
}
```

Deriving the delta from the two strings, not from edit notifications, makes it correct for typing, paste, undo, input-method commits, programmatic edits (`insertText` from a checkbox click or a command) and several keystrokes merged by the debounce.

### `dirtyWindows` rules

Let `d = EditDelta.between(old.text, new.text)`. Return nil (full pass) when the texts are equal but the snapshots differ in another way, or when a rule below says so. Otherwise the result is the union of these, each widened with `NSString.paragraphRange(for:)` in the new text, then coalesced:

- **R1 Edited paragraphs.** `d.newRange` (a deletion has length 0: its paragraph).
- **R2 Neighbours.** The paragraph before and the paragraph after R1. This covers fragments whose drawing depends on the next or previous line with no attribute change (code-card and frontmatter-card corners, table first/last row, quote bars).
- **R3 Changed parse ranges.** Map every old `StyledRange` into new coordinates with `d.mapped` on both endpoints. A range with an endpoint strictly inside `d.oldRange` counts as changed. Compare the mapped old list with `new.styled` as multisets of `(kind, range)`. Every range present in only one of them is dirty over its **full extent** (old-only ranges at their mapped extent, clamped to the new length). This is what catches a typed code fence restyling everything below it, a parent list item moving its children, and a setext underline turning the line above into a heading.
- **R4 Stable blocks.** If `d` touches a `.table` range (old or new), the whole table range. If it touches the frontmatter block (`FrontmatterStyling.blockRange`, old or new), the whole block in the new text plus the mapped end of the old block.
- **R5 Reveal.** Map `old.reveal`'s selection through `d` (an endpoint inside `d.oldRange` goes to `d.newRange.location`) and rebuild it with `RevealScope.at(_:in:)` on the new text; add `MarkdownHighlighter.revealDelta(in: new.text, styled: new.styled, groups: new.groups, from: mappedOld, to: new.reveal)`. One of the two scopes nil and the other not → full pass.
- **R6 Folds.** Map `old.folds` through `d`; if they differ from `new.folds` → full pass.
- **R7 Size guard.** If the windows cover more than half of the new text → full pass (same result, fewer calls).

### `MarkdownHighlighter` (`MarkdownHighlighter.swift`)

```swift
/// Re-styles `storage` (which already holds `new.text`) after a text edit. Writes only the dirty
/// windows when it can; otherwise runs the full pass. Returns the windows it wrote
/// (`[fullRange]` for a full pass).
@discardableResult
public static func restyleEdit(
    _ storage: NSTextStorage, theme: MarkdownTheme = .default,
    from old: StyleSnapshot?, to new: StyleSnapshot, dimOutside: NSRange? = nil
) -> [NSRange]
```

- Full pass when `old == nil`, when `dimOutside != nil` (Focus mode moves its dim with the caret), or when `dirtyWindows` returns nil.
- Otherwise one `beginEditing` / `endEditing` around `applyAttributes(…, window:)` per window, exactly as `updateReveal` does. Do not change the order or content of the writes inside `applyAttributes`.
- `highlight` and `updateReveal` keep their signatures and behaviour.
- Add the editor's one parse entry point, `public static func parse(_ text: String) -> [StyledRange]`, which for now only returns `MarkdownStyler.styleRanges(in: text)`. `highlight` uses it when `styled` is nil, and both coordinators call it instead of `MarkdownStyler.styleRanges` directly. Spec 06 changes its body (it drops ranges inside frontmatter) without touching `MarkdownEditor.swift`.

### Coordinators (`MarkdownEditor.swift`, macOS and iOS alike)

- Add `private var styledSnapshot: StyleSnapshot?`: the state the storage's attributes currently reflect. It is **not** cleared when the text changes (unlike `parseCache`). It is set at the end of every full `restyle` and every edit restyle, and its `reveal` is updated by `applyRevealUpdate` when a caret move changes the scope.
- Split `restyle` in two so the tail is shared:
  - `restyle(_:)` stays the full pass with today's signature. Callers that are not text edits keep using it: mode, theme or Focus changes (`updateNSView` `:251-272`), `replaceTextFromOutside` (`:393-397`), the Focus-mode paragraph change (`:689-694`), fold toggles, the find watcher, the first style of a new view, and the iOS command and `shouldChangeTextIn` paths (`:1386`, `:1552`).
  - `restyleAfterEdit(_:)` (internal, so tests can call it) is what `scheduleRestyle` runs, at once or after the debounce. It parses once, builds the new `StyleSnapshot`, calls `restyleEdit(from: styledSnapshot, to:)`, then does the same bookkeeping as `restyle` (`codeRegions`, `tableRegions`, `tagChipRanges`, `headingInfos`, `frontmatterLength`, `parseCache`, `revealScope`, `currentStyledRanges`, `exclusionCache = nil`, `publishSelectionContext`).
- `scheduleRestyle` keeps the 20,000-unit threshold, the 150 ms delay and the `parseCache = nil` line. Several keystrokes inside one debounce window need no extra tracking: the delta is taken against `styledSnapshot.text`.
- A theme, mode or Focus change sets `styledSnapshot = nil` before its full `restyle`, so a stale snapshot can never be diffed against a different theme.
- Do not hold a second parse: `EditorParseCache` and `StyleSnapshot` may share storage or be merged, as long as the caret path's length check (`:712`) and `caretMoveNeverReParses` keep working.

## Acceptance criteria

1. **Equivalence (the invariant).** New `EditRestyleTests.swift`: for every fixture in the fixture set (the eleven in `RevealScopeTests.swift:165-180` plus: a three-level nested list mixing `- `, `1. ` and `- [ ]`; a 4-space-nested list; a fenced code block inside a list item; two tables; a note with frontmatter and a folded heading) and for every edit in the edit matrix, styling the old text fully, replacing the characters in the storage, then calling `restyleEdit` gives a per-character `attributeDump` equal to a fresh full `highlight` of the new text at the new caret. Edit matrix, each applied at every probe offset from `probeSelections`: insert `x`; insert a space; insert `\n`; delete one character backwards; insert `**`; insert `` ` ``; insert "```\n" at a line start; insert `- ` at a line start; insert `# ` at a line start; insert `---\n` at offset 0; delete the whole line; replace a 10-character selection with `y`; paste three lines. Run with Live (`reveal` at the caret) and Source (`reveal: nil`).
2. **Chained edits.** Twenty successive edits from the matrix, applied with `restyleEdit` each time, equal one full pass at the end. A second variant applies three edits to the storage before one `restyleEdit` (the debounce case).
3. **No character changes.** After every `restyleEdit`, `storage.string` equals the new text.
4. **Parse count.** `aTextChangeStillReParses` (`RevealScopeTests.swift`, exactly one parse per edit) and `caretMoveNeverReParses` stay green.
5. **`EditDelta` and the rules.** Unit tests: equal texts → nil; pure insertion, pure deletion, replacement, edit at offset 0 and at the end; `mapped` before, inside and after. `dirtyWindows` returns nil for a fold change and for a Source ↔ Live snapshot pair; typing an opening fence dirties through the end of the text; typing inside a table dirties the whole table.
6. **The measurable bound.** A generated note of at least 50,000 UTF-16 units (about 400 paragraphs cycling through prose, a list, a table, a code block, a quote and an image line). Insert one character in the middle of a prose paragraph near the centre:
   - `restyleEdit` returns windows whose union lies inside the edited paragraph plus one paragraph on each side, and whose total length is under 1% of the text;
   - with a live `NSTextView` and coordinator (pattern: `RevealScopeTests.swift:378-390`), an `NSTextStorageDelegate` recorder sees no `.editedAttributes` range outside that same three-paragraph window during `restyleAfterEdit`.
   The same check for one character typed inside a code block, a list item and a table cell (bound: the table).
7. `grep -n 'MarkdownStyler.styleRanges' Packages/EditorKit/Sources/EditorKit/MarkdownEditor.swift` returns nothing (the coordinators parse through `MarkdownHighlighter.parse`).
8. All existing EditorKit tests green. CI green on the draft PR (`build-and-test`, `format`, `linux-packages`).

## Files expected to change

- `Packages/EditorKit/Sources/EditorKit/EditRestyle.swift` (new)
- `Packages/EditorKit/Sources/EditorKit/MarkdownHighlighter.swift`: add `restyleEdit` and `parse`; make `paragraphWindows` reachable from `restyleEdit`. No change to the body of `applyAttributes`.
- `Packages/EditorKit/Sources/EditorKit/MarkdownEditor.swift`: in both coordinators only `restyle`, `scheduleRestyle`, the new `restyleAfterEdit`, the snapshot property, the one-line `reveal` update in `applyRevealUpdate`, `styledSnapshot = nil` where the theme or mode changes, and the parse call (`MarkdownHighlighter.parse`).
- `Packages/EditorKit/Tests/EditorKitTests/EditRestyleTests.swift` (new). Move `attributeDump`, `describe` and `probeSelections` to a shared test-support file rather than copying them.
- `PROGRESS.md` (row 265).

**Must NOT touch:** `applyListIndents` and `MarkdownTheme.swift` (spec 05); `doCommandBy`, `shouldChangeTextIn`, key handling (spec 03); the fragment delegate `textLayoutManager(_:textLayoutFragmentFor:in:)` and `updateTableTracking` (spec 07); `NotesView.swift` (spec 02); MarkdownKit; anything in `App/`.

## Non-goals

- Incremental parsing: swift-markdown re-parses the whole note; this spec removes the whole-note attribute write and layout rebuild, not the parse.
- Changing the debounce threshold or delay. If the device check shows stale-looking text for 150 ms is the remaining complaint, that is a follow-up.
- Focus mode: it keeps its full pass per paragraph change (`:689-694`).
- Follow-up 7 in `specs/rendering/00-overview.md` (reveal not updated during the debounce window).
- Making the iOS command paths (`:1380-1393`, `:1549-1554`) use the edit path.

## Tests

`cd Packages/EditorKit && swift test` in CI. New: `EditRestyleTests` (acceptance 1–3, 5, 6). The matrix is large; cap probes per fixture as `probeSelections` does (8 offsets) so the suite stays under a few seconds.

## DEVICE-ONLY checks (Robert)

1. Mac, a real note of about 50,000 characters (8,000+ words in the stats chip): type steadily in the middle for ten seconds, then paste a paragraph, then undo. Nothing outside the edited lines repaints; code cards, image thumbnails and tables elsewhere do not flicker.
2. Same on the iPhone.
3. Type an opening code fence in the middle of that note, then delete it: everything below turns into code and back, with no leftover styling.
4. A short note (under 20,000 characters): typing feels the same as before.
5. Focus mode on: still dims as before.

## Builder model

opus. The risk is a missed dependency in the dirty rules; when in doubt, widen a window or return nil (a full pass is always correct). Acceptance 1 is the judge: do not weaken the edit matrix to make it pass.
