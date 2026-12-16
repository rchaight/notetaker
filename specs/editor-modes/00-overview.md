# Editor modes (Track E) — overview

Track E of the M9.10 UI program. Builds on the review in `00-review.md` (read on `ui/program` @ `c3e948d`). Written 2026-12-15 on a Linux box with no Swift toolchain: nothing here was run or seen. Every spec is checkable by CI tests (EditorKit tests run in the macOS `build-and-test` job) plus a DEVICE-ONLY list for Robert.

## Decisions (Robert, 2026-12-15; not reopened in the specs)

| # | Date | Decision |
|---|---|---|
| 1 | 2026-12-15 | **Direction: "Fix Source, then merge".** Phase 1 = the review's option A Source fixes plus the D1–D3 bug fixes. Phase 2 = option B: one editing screen. Markers hide off the caret as Live does now; a "Show Markdown" toggle (⌘/) flips the same text view to raw source; Reading becomes a Preview button (⌘E on the Mac, the existing iPhone nav-bar button). `EditorMode` becomes two axes, migrated from the stored raw value. |
| 2 | 2026-12-15 | **Source look: light decoration.** One font and one size so characters line up: no 1.25× checkbox, no 0.88× chips, no enlarged headings. Keep bold headings, colour on tags / @people / ?kind, and clickable checkboxes. Draw nothing over raw syntax: no code cards, tag pills, quote bars, image thumbnails, rule hairlines, table grid or frontmatter card. Frontmatter is plain dimmed text, never a setext heading. No list paragraph indents beyond the literal characters. |
| 3 | 2026-12-15 | **Double indent fails in three places; fix all three.** Mac list items (structure-aware Tab / Shift-Tab, refuse with a beep instead of making a code block, Return on an empty nested item outdents). iPhone/iPad (accessory-bar buttons plus hardware-keyboard Tab / Shift-Tab). Plain paragraphs (behaviour is an open question, see below; whatever is picked never silently creates a code block). |
| 4 | 2026-12-15 | **Reading: "drop it later".** Phase 2's Preview keeps the ReadingKit renderer. Phase 3 (DEFERRED) retires ReadingKit once Robert says the hybrid is good enough to read in. Live/Reading parity fixes are low priority: only the cheap ones go into Phase 2. |
| 5 | 2026-12-15 | **Ship the editor bug fixes to `main` as standalone fixes.** The D1/D2/D3 fixes and the Source cleanup are each one PR into `main`, not into `ui/program`. `main` is merged into `ui/program` after each fix lands. D3 is split: D3a on `main`, D3b (accessory-bar buttons) on `ui/program` after B02. Phases 2 and 3 stay on `ui/program`. |

## Invariants (CLAUDE.md; every spec)

- The `.md` file is the truth. Styling stays attribute-only (`MarkdownHighlighter.swift:68-70`). Display-only glyph swaps stay equal-length in UTF-16 (`ListGlyphSubstitution.swift:4-8`).
- The file changes only on a user edit or an explicit command. Two automatic writers exist today: the checkbox click (a user action) and table auto-align on leaving an edited table. Spec 07 decides auto-align does **not** run in Source.
- No new dependency, no block model, no serialiser. `TaskTokenParser` stays the one token parser.
- Build products outside the repo; `Notetaker.xcodeproj` is generated; SwiftFormat lint clean.

## Phases and specs

Rows are fixed PROGRESS.md row numbers (264 is the last one taken; Track B reserved 257–264). A builder uses exactly its own row and never renumbers or rewrites another. A row added out of numeric order is fine.

| spec | phase | base | what | row | model |
|---|---|---|---|---|---|
| `01-restyle-on-edit.md` | 1 (D1) | **main** | Text edits restyle only the edited paragraph or block; incremental == full equivalence tests | **265** | opus |
| `02-keystroke-body-work.md` | 1 (D1) | **main** | Word count and autocomplete candidate arrays off the per-keystroke `NotesView.body` path | **266** | sonnet |
| `03-indent-commands.md` | 1 (D3a) | **main** | Structure-aware Tab / Shift-Tab, Return-outdent, iOS hardware keyboard, plain-paragraph Tab (OPEN QUESTION) | **267** | sonnet |
| `04-accessory-indent-buttons.md` | 1 (D3b) | ui/program | Indent / Outdent buttons on the iPhone and iPad accessory bar | **268** | sonnet |
| `05-list-indent-layout.md` | 1 (D2) | **main** | List indentation from the parse; wrapped lines hang under their text | **269** | opus |
| `06-source-attributes.md` | 1 (Source) | **main** | Source look: one font, one size, colour and weight only; frontmatter plain | **270** | opus |
| `07-source-no-decorations.md` | 1 (Source) | **main** | Source draws nothing over raw syntax; table auto-align off in Source | **271** | sonnet |
| `08-view-state-model.md` | 2 | ui/program | `EditorViewState` (two axes) + migration; caret box for place-keeping | **272** | sonnet |
| `09-one-editing-screen.md` | 2 | ui/program | Show Markdown toggle, Preview button, menus, Settings; iPhone keeps its place | **273** | sonnet |
| `10-checkbox-glyph-parity.md` | 2 | ui/program | Hybrid shows the checkbox bubble for `* [ ]`, `+ [ ]`, `1. [ ]` (the one cheap parity fix) | **274** | sonnet |
| `11-hybrid-caret-polish.md` | 2 | ui/program | Click-at-span-edge caret rule; optional same-line no-reflow reveal (owner-gated) | **275** | opus |
| `12-retire-reading-DEFERRED.md` | 3 | ui/program | DEFERRED. Retire ReadingKit; gate = Robert says so after using Phase 2 | 276 (reserved) | opus |

### Branches, prefixes, PRs

- **Main-based specs (01, 02, 03, 05, 06, 07):** `git fetch origin && git switch -c fix/editor-<slug> origin/main`; one draft PR **into `main`**; commit prefix **`Editor:`** (shakedown convention), e.g. `Editor: text edits restyle only the edited block`. The commit carries the code and the spec's PROGRESS row.
- **`ui/program` specs (04, 08–11):** `ui/e<nn>-<slug>` from `ui/program`, draft PR into `ui/program`, commit prefix `UI E<nn>:`.
- **After each main-based fix merges, `main` is merged into `ui/program`** (orchestrator, not the builder). See "Merge notes" for the two places that will conflict.
- CI runs only on pull requests: open the draft PR first. All three jobs green (`build-and-test`, `format`, `linux-packages`). Builder loop and failure-reading as in `specs/ux-phase3/00-overview.md` ("How builders work").
- These specs live on `editor/e-specs` (from `main`, docs-only PR #24 into `main`; they reach `ui/program` with the next main merge). A builder on a `main`-based branch reads its spec with `git show origin/editor/e-specs:specs/editor-modes/<file>` until #24 merges; the spec files themselves are not part of a fix PR.

### Model routing

sonnet by default. **opus for any spec that touches the incremental restyle or TextKit 2 layout**: 01 (restyle), 05 (paragraph styles feeding layout), 06 (edits `applyAttributes`, which the equivalence tests guard), 11 (reveal path), 12. Spec 07 only adds `guard livePreview` to the fragment delegate (no layout maths, no attribute pass), so sonnet; upgrade it if the orchestrator prefers the strict rule.

## Dependency graph and waves

```
main-based (Phase 1)
  wave M1 (parallel, disjoint files):   02 keystroke-body   03 indent-commands   05 list-indent-layout
  wave M2 (alone):                      01 restyle-on-edit          (after 03 and 05 are merged to main)
  wave M3 (parallel, disjoint files):   06 source-attributes   07 source-no-decorations   (after 01)

ui/program (after main is merged in)
  wave U1:                              04 accessory buttons (after 03 is in ui/program and B02 is merged — it is, b10a71d)
                                        10 checkbox glyph    (no dependency; any time after 05 is in ui/program)
  wave U2:                              08 view-state model  (after 04: both edit the iOS half of MarkdownEditor.swift)
  wave U3:                              09 one editing screen (after 08, after 02/06/07 are in ui/program)
  wave U4:                              11 hybrid caret polish (after 09 has been used on device; Part B owner-gated)
  deferred:                             12 retire Reading (gate: Robert)
```

Why this order:

- **01 runs after 03 and 05, not beside them.** 01 and 05 both edit `MarkdownHighlighter.swift`, and 01's equivalence tests must run against 05's parse-derived list indents. 01 and 03 both edit `MarkdownEditor.swift`. All three bugs are still first in line: 02 (the cheap half of D1), 03 (D3) and 05 (D2) ship in the first wave, and 01 (the main D1 fix, the riskiest change in the track) follows on a settled base.
- **Faster alternative, allowed:** start 01 in its own worktree during wave M1. Its regions are disjoint from 03's and 05's (table below). It must merge last and rebase onto `main` after 03 and 05, then re-run CI. Do not merge 01 before 05.
- **06 and 07 after 01.** 06 edits `applyAttributes` (01's guarded pipeline) and the body of the `parse` entry point 01 introduces; 07 edits the fragment delegate in `MarkdownEditor.swift` after 01 and 03 are in. 06 and 07 share no file.
- 02 is disjoint from everything in Phase 1 (`NotesView.swift` only).

### File-overlap matrix

`H` = `MarkdownHighlighter.swift`, `T` = `MarkdownTheme.swift`, `E` = `MarkdownEditor.swift`, `Ed` = `MarkdownEditing.swift`, `RT` = `MarkdownRichTextView.swift`, `N` = `App/Notes/NotesView.swift`. All EditorKit paths are under `Packages/EditorKit/Sources/EditorKit/`.

| spec | H | T | E | Ed | RT | N | other |
|---|---|---|---|---|---|---|---|
| 01 | new `restyleEdit`, `parse`; `highlight` plumbing | — | `restyle`, `scheduleRestyle`, parse call, snapshot (both coordinators) | — | — | — | new `EditRestyle.swift`, new `EditRestyleTests.swift` |
| 02 | — | — | — | — | — | editor call site, stats chip | new `App/Notes/EditorStatsChip.swift` |
| 03 | — | — | Mac `doCommandBy` Tab/Backtab/Return cases; iOS `shouldChangeTextIn`, one line in `makeUIView` | `EditorCommand`, `newlineContinuation`, `indentListItems` | iOS `keyCommands` | — | new `ListIndentation.swift`, new `ListIndentationTests.swift`, `MarkdownEditingTests.swift` |
| 04 | — | — | iOS coordinator only | — | — | — | `EditorAccessoryItems.swift` + its tests |
| 05 | `applyListIndents` + its regex only | `listIndentStyle` | — | — | — | — | new `ListIndentLayout.swift`, new `ListIndentLayoutTests.swift` |
| 06 | `applyAttributes` (Source branches), body of `parse` | new `source…` attributes | — | — | — | — | `ListIndentLayout.swift` (one line), new `SourceLookTests.swift`, `StableBlockTests.swift` |
| 07 | — | — | both `textLayoutManager(_:textLayoutFragmentFor:in:)`; Mac `updateTableTracking` | — | — | — | new `SourceDecorationTests.swift` |
| 08 | — | — | init + caret publish (both platforms) | — | — | — | `EditorMode.swift`, new `EditorViewStateTests.swift` |
| 09 | — | — | — | — | — | mode UI, `setMode`, fonts, zoom | `ShellCommands.swift`, `SettingsView.swift`, `NotetakerApp.swift` |
| 10 | — | — | — | — | — | — | `ListGlyphSubstitution.swift` + tests |
| 11 | reveal (Part B only) | Part B only | Mac selection delegate | — | — | — | new `RevealCaret.swift` + tests |

Must run in sequence (same file): **05 → 01 → 06** (`H`, `T`); **03 → 01 → 07** (`E`); on `ui/program` **04 → 08 → 11** (`E`) and **02 → 09** (`N`). Everything else may run concurrently.

### Merge notes (`main` → `ui/program`)

`ui/program` has B02, which rewrote the iOS half of `MarkdownEditor.swift` (`perform(_:on:)`, the accessory bar) and added `EditorCommand.insertToken`; `NotesView.swift` differs by about 500 lines. Expect these conflicts and resolve them this way:

1. **03's iOS key handling vs B02's `perform`.** Keep B02's `perform(_:on:)` and `performFromBar`. Keep 03's `shouldChangeTextIn` outcome switch and its Shift-Tab hook. Spec 04 then routes the hook through `perform` so the undo reset B02 added also covers keyboard indents.
2. **03's `EditorCommand.indent/.outdent` vs B02's `.insertToken`.** Both cases stay.
3. **02's `MarkdownEditor(…)` call site.** `ui/program` has one more argument (`accessoryBar:`); keep it and take 02's three candidate arguments.
4. 01's iOS `restyle` changes sit below B02's command block and should merge cleanly; if not, 01's version of `restyle`/`scheduleRestyle` wins and B02's `perform` keeps calling the full `restyle`.

## Decisions taken in the specs (Robert can override)

- **Table auto-align does not run in Source** (07). Source shows the file as typed; the explicit Align Table command still works there.
- **Source keeps a hanging wrap** (05): a wrapped list line continues under the item's text. The first line is never moved, so no literal character is displaced. Set `headIndent` to 0 in Source if this reads as an "indent beyond the literal characters".
- **Source = weight, slant and foreground colour only** (06): no backgrounds, underlines or strikethrough lines; `**bold**` stays bold and `*italic*` stays italic at the one size.
- **Heading fold chevrons stay in Source** (07): they draw in the margin, not over syntax.
- **Separate Source font stays** (08/09): Show Markdown uses the Source font row, the hybrid uses the Live row, Preview the Reading row. Three rows, relabelled.
- **Both axes are remembered globally** (08): Show Markdown and Preview each persist across notes and launches, as the single mode did.
- **⌘/ is disabled while Preview is on** (09).
- **Refusal on iOS is silent** (03): no beep API worth using and no `Haptics` on `main`.
- **Accessory-bar position** (04): Outdent and Indent follow Italic, so B02's "most used first five" stays as tested.

## Open questions for Robert

1. **Tab on a plain paragraph line** (spec 03, top of the file). Recommended default, built unless you say otherwise: **Tab turns the line into a list item** (`- `), and a second Tab nests it when there is an item above. Alternatives: refuse with a beep (a one-line change); blockquote `> `; leading em spaces (U+2003). Whichever is chosen never creates a code block.
2. **Spec 11 Part B** (same-line reveal without reflow): build it only if reflow still bothers you after using the merged editor. No answer needed until spec 09 is on your devices.
3. **Phase 3 gate** (spec 12): tell us when the hybrid is good enough to read in.

## Review claims checked

Every file:line in `00-review.md` was re-read on `ui/program` @ `c3e948d`; the main-based specs were then re-checked against `origin/main` @ `4e19355`. `MarkdownHighlighter.swift`, `MarkdownTheme.swift`, `ListGlyphSubstitution.swift`, `MarkdownRichTextView.swift`, `MarkdownKit/StyleRanges.swift` and all of ReadingKit are identical on both. The claims hold, with these corrections:

1. **Line numbers on `main` differ.** The Mac half of `MarkdownEditor.swift` is 4 lines earlier on `main` (`restyle` `:399`, `scheduleRestyle` `:445`, `textDidChange` `:606`, Tab case `:1031`, fragment delegate `:1077`); the iOS half differs more (`restyle` `:1467`, `shouldChangeTextIn` `:1537-1555`). `MarkdownEditing.swift`: `newlineContinuation` `:260`, `indentListItems` `:293`. `NotesView.swift`: editor call `:1642`, candidates `:1653-1655`, stats chip `:1671`, `wordCount` `:2785-2786`. Each main-based spec cites `main` numbers.
2. **"Table auto-align … `MarkdownEditor.swift:685` precedes the mode guard at `:688`"**: the call is at `:683` on `ui/program` (`:679` on `main`, guard `:684`). The substance is right.
3. **"Lines starting `- ` inside a fenced code block are indented as list items"**: only when the line has two or more leading spaces; `applyListIndents` skips level 0 (`MarkdownHighlighter.swift:345-346`).
4. **"With no list item directly above (… or after a heading or paragraph), 4 spaces turns the line into an indented code block"**: directly after a paragraph line (no blank line between) it becomes a continuation line of that paragraph, because indented code cannot interrupt a paragraph. It is still not a list item, so the conclusion stands. (From the CommonMark rules; not run.)
5. **"`* [ ]` and `1. [ ]` stay raw"**: for `* [ ]` and `+ [ ]` the bullet is swapped to `•` and only the `[ ]` stays raw (`ListGlyphSubstitution.swift:52-57`). Spec 10 fixes both.
6. **The iPhone nav-bar mode button and `lastEditingMode`** (`NotesView.swift:1759-1784`, `:42`) exist only on `ui/program` (B02). On `main` the phone still has the segmented picker, so "returning from Reading can pick the wrong mode" is a `ui/program`-only defect; spec 09 removes it. "Switching to Reading jumps to the top" exists on both (`editorCaretLine()` returns nil on iOS; `main` `:1829`).
7. **D1, an addition rather than a correction:** `mentionCandidates: indexService.allAssignees()` is a database read on every `NotesView.body` evaluation (`VaultIndexService.swift:1222-1224` on `main`), and `model.notes.map(noteTitle)` builds one `URL` per note (about 1,900) per evaluation. Spec 02 removes both.
8. **D3 on `main`:** there is no accessory bar at all on `main` (B02 is not there), hence the D3a/D3b split.

Not verifiable here: every "renders as" claim (frontmatter as a setext heading, the flashing itself, wrapped-line positions). The specs give each one a CI test where an attribute or a parse can prove it, and a DEVICE-ONLY check otherwise.

## Device checklist for Robert (collected; each spec has its own list)

- **D1 (01, 02):** a note of about 50,000 characters (8,000+ words in the stats chip). Type steadily in the middle for ten seconds on the Mac and on the phone: nothing outside the line being typed repaints; code cards, thumbnails and tables elsewhere do not flicker; the word count catches up within half a second of stopping.
- **D2 (05):** a long bullet, a long numbered item (`10. `) and a long task each wrap under their own text, at top level and nested, in Live and in Source.
- **D3 (03, 04):** Tab / Shift-Tab on the Mac and on an iPad hardware keyboard; the bar buttons on the phone; Tab on a first item beeps and changes nothing; Return on an empty nested item steps out one level.
- **Source (06, 07):** a note with frontmatter, a table, a code block, an image line, a rule and a task list reads as plain text in one size, with coloured tags and working checkboxes.
- **Merge (08–10):** ⌘/ and ⌘E on the Mac; the phone's Preview button keeps your place both ways; your previous mode survives the update.
