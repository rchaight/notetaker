# 07 — Source draws nothing over raw syntax; table auto-align stays out of Source

> **Base: `main`** (`origin/main` @ `4e19355`; every file:line below was read there). Branch `fix/editor-source-decorations`, PR into `main`, commit prefix `Editor:`, PROGRESS row **271**.
> Owner complaint: "rendering is off" in Source. Owner decision 2 (2026-12-15). Wave M3: after specs 03 and 01 are merged to `main`. Runs beside spec 06 (disjoint files: 06 does not touch `MarkdownEditor.swift`).

## Scope

The drawing half of the Source cleanup, plus the one decision about automatic writes.

- In Source the editor creates no decorating layout fragment: no code cards, tag pills, quote bars, image thumbnails or rule hairlines. (The table grid and the frontmatter card are already Live-only.)
- **Decision: table auto-align does not run in Source.** Source shows the file as typed; leaving a table you edited by hand must not re-pad it. The explicit Align Table command still works in Source.

## Verified findings (`origin/main` @ `4e19355`)

- macOS fragment delegate `textLayoutManager(_:textLayoutFragmentFor:in:)` (`MarkdownEditor.swift:1077-1198`). Gated on `livePreview`: the frontmatter card (`:1095-1100`) and the table grid (`:1112`). **Not gated**, so drawn in Source: `CodeCardLayoutFragment` (`:1127-1139`), `HeadingFoldFragment` (`:1140-1149`), `TagChipLayoutFragment` (`:1150-1170`), `QuoteBarLayoutFragment` (`:1174-1180`), `RuleLayoutFragment` (`:1181-1187`, a hairline through the visible `---`), `ImageLayoutFragment` (`:1188-1195`, a thumbnail under the raw `![…](…)`).
- iOS has the same delegate with the same gating (`:1571-1692`; code card `:1624`, fold `:1637`, chips `:1649`, quote `:1670`, rule `:1677`, image `:1684`).
- Glyph substitution is already Live-only on both (`guard livePreview`, `:1066`, `:1560`).
- Table auto-align: `textViewDidChangeSelection` calls `updateTableTracking` (`:679`) **before** the mode guard `guard livePreview || focusMode` (`:684`), so leaving an edited table in Source runs `alignTable` (`updateTableTracking` `:858-875`). macOS only; the iOS coordinator has no table tracking.
- A mode switch already rebuilds every fragment: `modeChanged` (`:251`) leads to a full `restyle` (`:270-271`), which rewrites all attributes.

## Design

### Fragment delegate (both platforms)

Inside the `if let contentManager …` block, after the frontmatter and table branches (which already check `livePreview`), and again before the `if let paragraph = textElement as? NSTextParagraph` block, Source falls through to the plain fragment for everything except heading folds:

- `CodeCardLayoutFragment`, `TagChipLayoutFragment`, `QuoteBarLayoutFragment`, `RuleLayoutFragment`, `ImageLayoutFragment`: created only when `livePreview`.
- `HeadingFoldFragment`: unchanged in both modes. Its chevron draws in the margin beside the heading, not over syntax, and folding is a function, not a decoration.

Keep the order of the checks. The simplest form is `if livePreview, let region = codeRegions.first(…)`, and so on, on each of the five.

Check the image click monitor (`installClickMonitors`, the `onOpenAttachment` path): with no `ImageLayoutFragment` in Source a click on an image line must just place the caret. If the monitor hit-tests by text rather than by fragment, gate it on `livePreview`.

### Table auto-align (macOS, `updateTableTracking`)

At the top of `updateTableTracking`:

```swift
guard livePreview else {
    tableAnchor = nil
    tableSnapshot = nil
    return
}
```

Clearing the anchor means a table edited in Source is not re-aligned later when the user switches to Live and moves the caret. `EditorCommand.tableAlign` and the other table commands are untouched; Tab / Return cell navigation in `doCommandBy` is untouched.

## Acceptance criteria

1. **No decorating fragments in Source** (`SourceDecorationTests.swift`, macOS; pattern: the live-`NSTextView` layout tests in `StableBlockTests.swift`). A note with frontmatter, a fenced code block, a `#tag @person ?waiting` task line, a blockquote, a `---` rule, a standalone image line, a table and a heading; `coordinator.livePreview = false`; `restyle`; force layout over the whole document; enumerate layout fragments. Every fragment's type is exactly `NSTextLayoutFragment` or `HeadingFoldFragment`.
2. **Live still decorates.** The same note with `livePreview = true` yields at least one each of `CodeCardLayoutFragment`, `TagChipLayoutFragment`, `QuoteBarLayoutFragment`, `RuleLayoutFragment`, `ImageLayoutFragment`, `TableRowLayoutFragment` and `FrontmatterLayoutFragment`.
3. **Switching rebuilds.** Live → Source on the same text view (set `livePreview`, `restyle`, layout): acceptance 1 holds. Source → Live: acceptance 2 holds.
4. **No auto-align in Source.** With `livePreview = false`: put the caret in a misaligned table, change a cell so the table is edited, move the caret out, let the main actor run (the align hop is asynchronous): `textView.string` still holds the misaligned table. The same sequence with `livePreview = true` aligns it (the existing behaviour, asserted so the test proves the gate and not a broken harness).
5. **No delayed align.** Edit a table in Source, switch to Live, move the caret within and out of the table without editing: the text is unchanged.
6. **Explicit command works in Source.** `MarkdownEditing.apply(.tableAlign, …)` on that text returns the aligned edit (pure; already covered by `TableEditingTests`; add one line asserting it is mode-independent only if the test file has a natural place).
7. `git diff origin/main` touches, in `MarkdownEditor.swift`, only the two fragment delegates, `updateTableTracking` and (if needed) the image click monitor. Existing EditorKit tests green. CI green.

## Files expected to change

- `Packages/EditorKit/Sources/EditorKit/MarkdownEditor.swift`: both `textLayoutManager(_:textLayoutFragmentFor:in:)`, macOS `updateTableTracking`, possibly the image click monitor
- `Packages/EditorKit/Tests/EditorKitTests/SourceDecorationTests.swift` (new)
- `PROGRESS.md` (row 271)

**Must NOT touch:** `MarkdownHighlighter.swift`, `MarkdownTheme.swift` (spec 06); `restyle` / `scheduleRestyle` / `restyleAfterEdit` (spec 01); `doCommandBy`; the fragment classes themselves (`CodeCardLayoutFragment.swift`, `QuoteLayoutFragment.swift`, `ImageLayoutFragment.swift`, `TableRendering.swift`, `FrontmatterLayoutFragment.swift`, `HeadingFolding.swift`); `TableEditing.swift`; `App/`.

## Non-goals

- Attributes (sizes, backgrounds, the 290 pt image spacing): spec 06. If only one of 06 and 07 is merged the result is briefly inconsistent (a reserved gap with no thumbnail, or a thumbnail with no gap); merge them in the same wave.
- A setting for auto-align. Auto-align on iOS (there is none).
- Removing fold chevrons from Source.

## Tests

`SourceDecorationTests` (acceptance 1–5) in the macOS CI job. If forcing offscreen TextKit 2 layout does not call the delegate in CI, call `textLayoutManager(_:textLayoutFragmentFor:in:)` directly with elements enumerated from the content manager, and say so in PROGRESS.

## DEVICE-ONLY checks (Robert), together with spec 06

1. Source: a code block has no card and no language badge; tags have no pill; a quote has no bar; `---` has no line through it; an image line shows only its markdown, with no thumbnail and no gap below.
2. Source: hovering a heading on the Mac still shows the fold chevron, and folding works.
3. Source: edit a table by hand so its pipes are ragged, click elsewhere: it stays ragged. Format › Align Table tidies it.
4. Live: everything above is drawn as before, and leaving an edited table still aligns it.
5. iPhone: checks 1 and 4.

## Builder model

sonnet. The change is five guards and one early return; no layout maths. (The track's routing rule sends TextKit 2 layout work to opus; upgrade if the orchestrator wants the strict reading.)
