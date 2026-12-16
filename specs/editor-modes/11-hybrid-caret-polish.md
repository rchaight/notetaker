# 11 — Hybrid polish: where a click lands next to hidden markers; optional same-line reveal

> **Base: `ui/program`** (file:line read at `c3e948d`; re-read after specs 01–09 are in). Branch `ui/e11-hybrid-caret`, PR into `ui/program`, commit prefix `UI E11:`, PROGRESS row **275**.
> Phase 2, last. Wave U4: after spec 09 has been used on the devices. **Part A is built. Part B is owner-gated**: build it only if Robert says reflow still bothers him after using the merged editor (open question 2 in `00-overview.md`).

## Scope

The review's option B said the hybrid needs "reflow work … and click-at-span-edge handling" to earn its place as the one editor. The market complaints behind that are text shifting when syntax reveals, and the caret landing inside markers after a click (`00-review.md` §2, sources 29–30). Reading is going away later, so this is where the polish belongs, but it is kept small.

- **Part A.** A mouse click next to hidden markers puts the caret outside them, never inside a marker run. macOS.
- **Part B (gated).** Moving the caret within one paragraph never changes any width: the paragraph's inline markers are all shown, dimmed, while the caret is in it, and only the touched span's markers take full colour.

## Verified findings (`ui/program` @ `c3e948d`)

- Hidden markers are a 0.01 pt clear run (`MarkdownTheme.swift:158-160`); a marker reveals when `RevealScope.reveals` says so (`MarkdownHighlighter.swift:42-57`): block markers for the caret's line, inline markers only for a span the selection contains or touches (`revealsSpan`, `:50-52`).
- A click at the visual end of `**bold**` can resolve to any offset from the end of `bold` to after the closing `**`: the hidden run has almost no width, so the hit test cannot tell them apart. Whichever it picks, the span then reveals (the caret touches it) and the line reflows. Inferred from the code; not observed.
- Caret moves go through `textViewDidChangeSelection` → `applyRevealUpdate` (`MarkdownEditor.swift:681-708`, `:714`); the coordinator has the marker groups in `parseCache` (`EditorParseCache.groups`, `:18-23`). There is no `willChangeSelection` hook today.
- Narrow reveal was a deliberate choice in `specs/rendering/02-live-preview-core.md` §B ("Typora-style"), with the note "a revealed span still changes width". Part B revisits that for the caret's own paragraph only.

## Part A — click target rule

### New file `Packages/EditorKit/Sources/EditorKit/RevealCaret.swift` (pure)

```swift
public enum RevealCaret {
    /// Where a click that resolved to `offset` should put the caret, given the marker groups of
    /// the current parse and the reveal scope the storage is styled with (markers it reveals
    /// are visible and are left alone).
    public static func clickTarget(
        _ offset: Int, groups: [SyntaxMarkers.MarkerGroup], revealed scope: RevealScope?
    ) -> Int
}
```

Rules, for **hidden inline** marker runs only (block markers and already-revealed markers return `offset` unchanged; `scope == nil`, Show Markdown, returns `offset`):

1. `offset` strictly inside a marker run → the run's outer edge (the end for a closing run, the start for an opening run).
2. `offset` at the inner edge of a closing run (the end of the span's content) → after the run. Typing there continues after the bold, not inside it, which is the complaint in source 30.
3. `offset` at the inner edge of an opening run (the start of the content) → before the run.
4. Adjacent runs (`***both***`, a link's `](url)`) are treated as one run.
5. Anything else → `offset`.

### macOS wiring (`MarkdownEditor.swift`)

Implement `textView(_:willChangeSelectionFromCharacterRange:toCharacterRange:)`: when the new range is a caret (length 0), the current event is a left mouse-down with click count 1 and no Shift, Live is on, and `parseCache` is valid for the storage length, return a caret at `RevealCaret.clickTarget(…)`; otherwise return the proposed range untouched. Arrow keys, drags, double-clicks and programmatic selection changes are never adjusted, so the user can still walk into a marker to edit it.

iOS: not wired in this spec (a tap's cause is not visible in the delegate); see Non-goals.

## Part B (gated) — the caret's paragraph shows its markers dimmed

- `RevealScope` gains nothing; the highlighter's marker-hiding loop (`MarkdownHighlighter.swift:301-305`) changes: an inline marker whose group's span lies in `reveal.blockRange` and is **not** revealed gets `theme.dimmedMarkerAttributes` (full size, `focusDimColor`) instead of `hiddenMarkerAttributes`. Markers in other paragraphs stay hidden; revealed markers stay as they are.
- `revealDelta` (`:166-201`) then reports, for a caret move inside one paragraph, the markers whose colour flips; a move between paragraphs reports both paragraphs' inline markers.
- Effect: reflow happens once, when the caret enters or leaves a paragraph, and never while moving or typing inside it.
- `MarkdownTheme.dimmedMarkerAttributes`: `[.foregroundColor: focusDimColor]` (no font: the marker keeps the font of the text it sits in).

## Acceptance criteria

Part A:

1. `RevealCaretTests.swift`: for `plain **bold** tail` with the caret scope in `plain`: offsets inside the closing `**` and at the end of `bold` → after the closing `**`; inside the opening `**` and at the start of `bold` → before the opening `**`; an offset in `plain` or `tail` → unchanged.
2. Same for `` `code` ``, `~~strike~~`, `==mark==`, `[[Wiki]]`, `[text](url)` (a click at the end of `text` → after `)`) and `***both***`.
3. A heading's `# ` and a list marker are never adjusted. With the span already revealed, or with `scope == nil`, every offset is returned unchanged.
4. Coordinator test: a proposed selection that is not a single mouse click (no current event in tests) is returned untouched, for every offset of a fixture.
5. All existing EditorKit tests green, including the reveal equivalence and parse-count tests.

Part B (only if built):

6. For every fixture and every pair of caret offsets inside one paragraph, the storage's fonts and paragraph styles are identical before and after the move (compare `attributeDump` with colour keys removed).
7. `RevealEquivalenceTests` (incremental == full) pass unchanged in structure, and spec 01's `EditRestyleTests` pass.
8. A caret in paragraph 1 leaves paragraph 2's inline markers hidden (0.01 pt).

Both: CI green.

## Files expected to change

- Part A: `Packages/EditorKit/Sources/EditorKit/RevealCaret.swift` (new), `MarkdownEditor.swift` (one new delegate method in the macOS coordinator), `Tests/EditorKitTests/RevealCaretTests.swift` (new).
- Part B: `MarkdownHighlighter.swift` (the marker loop in `applyAttributes`, `revealDelta`), `MarkdownTheme.swift` (one member), tests in `RevealScopeTests.swift` whose expectations change (the narrow-reveal tests that assert a neighbouring span on the same line is hidden).
- `PROGRESS.md` (row 275).

**Must NOT touch:** `ListGlyphSubstitution.swift`, the fragment delegate, `ListIndentation.swift`, ReadingKit, `App/`.

## Non-goals

- A tap rule on iOS. If Part A feels right on the Mac, a follow-up can apply `clickTarget` to taps.
- Removing reflow when the caret changes paragraph: hide-and-reveal cannot avoid it. If Robert finds that unacceptable too, the review's option C (always-visible dimmed markers) is the answer, and Show Markdown already gives it.
- Link-click policy, a formatting toolbar, anything in Preview.

## Tests

`RevealCaretTests` (1–4); for Part B the adjusted reveal tests (6–8).

## DEVICE-ONLY checks (Robert)

1. Mac, markers hidden: click just after the last letter of a bold word at the end of a line and type. The new text is not bold, and the caret was after the `**`.
2. Click at the very start of a bold word and type: the new text is before the `**`.
3. Arrow-key into a bold word: you can still step between the asterisks and delete one.
4. Part B, if built: move the caret along a line with several bold and code spans: nothing on the line moves; markers show in grey, the touched one in full colour. Moving to another line collapses the old line's markers.

## Builder model

opus (reveal path; Part B changes what the equivalence tests guard).
