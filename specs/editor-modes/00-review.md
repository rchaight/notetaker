# Editor modes review: Source / Live / Reading

Basis: code read on `ui/program` at `c3e948d` (paths relative to `/home/claude/Developer/Notetaker`). Nothing was run: this machine has no Swift toolchain, so every rendering claim is from reading code, not from seeing the app. Nothing in the repo was changed.

Survey caveat: web fetch was blocked for every site except GitHub. Only MarkText issue #2189 was opened directly; the other survey claims rest on search-result summaries of the cited pages.

## 1. Current state

### What each mode does

| Mode | Implementation | Evidence |
|---|---|---|
| Source | The same `MarkdownEditor` text view and the same highlighter as Live, with `reveal: nil`. It is not plain text: it is Live with markers visible and three things switched off (bullet/checkbox glyph swap, table grid, frontmatter card). | `MarkdownEditor.swift:409`, `:1070`, `:1100`, `:1116`; `MarkdownHighlighter.swift:292` |
| Live | Markers collapse to a 0.01 pt clear font off the caret. Block markers reveal for the caret's line, inline markers only for the touched span. Tables and frontmatter render the same in both caret states. | `MarkdownTheme.swift:158-160`; `MarkdownHighlighter.swift:18-57`, `:301-323` |
| Reading | A separate SwiftUI renderer (`Packages/ReadingKit`) over the swift-markdown AST, read-only except checkbox taps. | `NotesView.swift:1658-1666` |

Other facts:

- **Mode memory** is one global `@AppStorage("editorMode")`, default Live (`NotesView.swift:38`). Per-note memory is a recorded non-goal (`specs/rendering/00-overview.md`).
- **Fonts** are per mode; Source is seeded to monospaced (`EditorFontPreferences.swift:45-51`, `:183-184`).
- **iPhone** has a nav-bar button: tap flips Reading and the last editing mode, hold picks any of three (`NotesView.swift:1759-1784`).
- **Byte fidelity is already sound.** Styling is attribute-only (`MarkdownHighlighter.swift:68-70`) and glyph swaps are display-only and equal-length (`ListGlyphSubstitution.swift:4-8`). Two paths write text, both after a user action: checkbox click (`MarkdownEditor.swift:1204-1221`) and table auto-align on leaving an edited table (`:862-879`).

### Likely meanings of "rendering is off" in Source

Everything outside `if let reveal` in the highlighter (`MarkdownHighlighter.swift:258-290`) and every ungated layout fragment (`MarkdownEditor.swift:1132-1200`) also runs in Source. Ranked by how visible I expect each to be:

1. **Frontmatter probably renders as a bold heading.** `MarkdownStyler.styleRanges` parses the whole file, frontmatter included (`StyleRanges.swift:60-66`; called with the full source at `MarkdownEditor.swift:410`). Under CommonMark, `title: x` followed by `---` is a setext H2. Live overwrites that with the card fonts (`MarkdownHighlighter.swift:318-323`); Source does not. The Source test only asserts "not the card font" (`StableBlockTests.swift:215-219`). Inferred, not observed.
2. **The monospace grid is broken by mixed sizes.** With the mono design, headings are still enlarged and bold (`MarkdownTheme.swift:143-146`), tags/mentions/kinds are 0.88× (`:277-294`), inline code is 0.93× (`:152-154`), and the `[ ]` token is 1.25× semibold in accent colour (`:238-245`). Characters stop lining up and task lines are taller than their neighbours.
3. **Tables are neither aligned nor gridded.** The mono table font and the rules are Live-only (`MarkdownHighlighter.swift:314`; `MarkdownEditor.swift:1116`). With any non-mono Source font the pipes cannot line up; with mono, item 2 knocks cells out.
4. **Decorations are drawn over raw syntax.**
   - A hairline runs through the visible `---` dashes (`QuoteLayoutFragment.swift:38-53`; `MarkdownEditor.swift:1183-1189`).
   - Standalone image lines reserve 280 pt and draw a thumbnail under the raw `![…](…)` (`MarkdownHighlighter.swift:267-274`; `MarkdownTheme.swift:371-374`; `MarkdownEditor.swift:1191-1198`).
   - Tag pills, code cards, quote bars and fold chevrons also draw (`MarkdownEditor.swift:1132-1182`).
5. **Nested lists are double-indented.** A 22 pt-per-level paragraph indent is added on top of the literal leading spaces (`MarkdownHighlighter.swift:264`, `:337-349`).

So Source is a half-rendered hybrid: too decorated to be honest source, too raw to be a preview.

### Where Live and Reading disagree

| Element | Live | Reading |
|---|---|---|
| Task tokens `>date`, `!p1` | Raw text; only `#tag`, `@person`, `?kind` are chips (`StyleRanges.swift:30-35`) | Chips from `TaskTokenParser` (`ReadingBlock.swift:57-64`) |
| Tables | Monospaced source lines with dimmed pipes and drawn rules | Real `Grid`, proportional font, column alignment (`ReadingBlockViews.swift:297-324`) |
| Frontmatter | File order | Sorted by key (`ReadingDocument.swift:31-34`) |
| Images | Standalone lines only, 280 pt thumbnail | Inline images too, different max height (`ReadingBlockViews.swift:446`) |
| Line breaks | Kept as typed | Soft breaks become spaces (`ReadingInlineText.swift:175`) |
| Checkbox glyph | Only `- [ ]`; `* [ ]` and `1. [ ]` stay raw (`ListGlyphSubstitution.swift:40-48`) | All task items |

### Other defects found in review

- **iPhone: switching to Reading jumps to the top.** `editorCaretLine()` returns nil on iOS (`NotesView.swift:~1931-1941`, used at `:1911`).
- **iPhone: returning from Reading can pick the wrong mode.** `lastEditingMode` starts at `.live` rather than from the stored mode (`NotesView.swift:42`), so a launch in Reading returns to Live even for a Source user.
- **Live reveal still reflows.** A 0.01 pt run snapping to full size changes line width. The rendering overview lists unobserved shakedown items (`specs/rendering/00-overview.md`, follow-up 8).
- **Table auto-align also runs in Source** (`MarkdownEditor.swift:685` precedes the mode guard at `:688`). It re-pads a table you typed by hand; one undo reverts it.

### Defects reported by the owner (independent of the options)

All three are bugs to fix now whichever mode option is chosen: they sit in code that Source and Live share and that every option keeps. None was reproduced (no toolchain here); causes are ranked by how well the code explains the symptom.

**D1. "On a long page the screen starts flashing."**

- **Most likely cause: every keystroke resets the attributes of the whole document.**
  - `textDidChange` calls `scheduleRestyle` (`MarkdownEditor.swift:610-613`), which calls `restyle` (`:448-463`, `:403-424`).
  - `restyle` re-parses the note and calls `MarkdownHighlighter.highlight`, which runs `storage.setAttributes(theme.baseAttributes, range: clip)` over the full range and re-adds everything (`MarkdownHighlighter.swift:96-108`, `:258`).
  - A full-range attribute edit makes TextKit 2 discard and rebuild every layout fragment, including the custom drawn ones (code cards, tag pills, quote bars, image thumbnails, fold chevrons: `MarkdownEditor.swift:1081-1202`), and re-estimate off-screen heights. The cost and the visible repaint grow with note length.
  - Above 20,000 UTF-16 units the restyle is debounced 150 ms (`:364`, `:456-462`), so new text sits in stale attributes and then the whole note repaints at each typing pause. That matches "starts flashing" on long pages specifically.
  - Spec 02 made caret moves incremental but left text edits as a full pass, calling paragraph-scoped re-application an "optional stretch" (`specs/rendering/02-live-preview-core.md`, section A). It was not built.
  - iOS has the same path (`MarkdownEditor.swift:1555-1560`, `:1620-1623`, `:1444`).
- **Contributing per-keystroke work in SwiftUI.** Writing the binding re-evaluates `NotesView.body`, which:
  - re-splits the whole note for the word count (`NotesView.swift:2896-2898`) and re-renders the glass stats chip that overlays the text (`:1698-1706`);
  - rebuilds the tag, link and mention candidate arrays (`:1680-1682`);
  - compares the full string in `updateNSView` (`MarkdownEditor.swift:271`).
- **Checked and ruled out:**
  - Image thumbnails are cached (`ImageLayoutFragment.swift:82`, `:105-111`).
  - The column-inset recompute is guarded against loops (`MarkdownRichTextView.swift:46-61`).
  - Hover tracking invalidates one heading paragraph only (`MarkdownEditor.swift:586-608`).
  - External reloads are blocked while the note is dirty (`NotesModel.swift:490-493`).
  - Focus mode does a full restyle on each paragraph change (`MarkdownEditor.swift:692-699`); that is a cause only if Focus is on.
- **Fix:**
  1. On a text edit, restyle only the edited paragraphs, widened to the enclosing block when the parse's block structure changed. `applyAttributes` already takes a `window` (`MarkdownHighlighter.swift:233-247`) and `updateReveal` already uses it. Keep the equivalence test pattern from spec 02: incremental result equals full result.
  2. Move the word count off the body path (debounce it, or compute it in the model).
  3. Stop rebuilding candidate arrays per keystroke.

**D2. "The indentation seems off."**

- **Wrapped list lines do not hang under their text.**
  - Top-level items get no paragraph style at all: `applyListIndents` skips level 0 (`MarkdownHighlighter.swift:345-346`), so a wrapped bullet returns to the left margin under the marker.
  - Nested items get a fixed `headIndent = level × 22 + 22` (`MarkdownTheme.swift:~382-388`) whatever the marker is. `- `, `10. ` and `- [ ] ` have very different widths, and the checkbox token is 1.25× (`:238-245`), so wrapped task lines land under the checkbox, not the text. The fixed 22 pt also ignores the font and size.
- **Nesting is drawn twice.** The 22 pt per level is added on top of the literal leading spaces, so depth grows faster than typed and differs between a mono and a proportional font.
- **The level rule is textual, not parsed.** `^( *)` with `level = spaces / 2` (`MarkdownHighlighter.swift:332-346`) means:
  - a list nested with 4 spaces (common, and required under `1. `) draws two levels deep;
  - tab-indented items get no indent at all, since the regex matches spaces only;
  - lines starting `- ` inside a fenced code block are indented as list items.
- **Live versus Source.** The glyph swap replaces `- ` with `•` plus a figure space, and `- [ ]` with two figure spaces, a circle and two hair spaces (`ListGlyphSubstitution.swift:39-56`). It is equal-length in characters but not in width, so text starts at a different x in each mode; ordered lists are not swapped.
- **Fix:** derive level and marker width from the parsed list structure (the `listItem` styled ranges), and set `headIndent` to the measured width of indent plus marker in the current font, for level 0 too. Skip code blocks and accept tabs. Add wrap-alignment tests per marker type.

**D3. "I can't double indent."**

- **What the code does on the Mac:** Tab on a list line always prepends two spaces, with no refusal and no depth cap (`MarkdownEditor.swift:1035-1046`; `MarkdownEditing.swift:312-333`). Return keeps the indent (`MarkdownEditing.swift:303`). So the key handler is not the blocker; the likely causes are below.
- **Cause 1: the second indent is not a second level in markdown.** Under CommonMark, an item indented further than its parent's content column plus 3 is no longer a list item.
  - With no list item directly above (first item, or after a heading or paragraph), 4 spaces turns the line into an indented code block: monospaced, no checkbox.
  - Under a top-level item, 2 and 4 spaces are the same nesting level; 6 spaces becomes continuation text of the parent, and the checkbox stops being a task.
  - The editor still draws deeper indents from its regex, so the picture and the parse disagree, and Reading and the To-Do index follow the parse.
- **Cause 2: on iPhone and iPad there is no way to do it.**
  - Tab is handled only as a typed `"\t"` (`MarkdownEditor.swift:1632-1633`), which the software keyboard cannot produce.
  - The accessory bar has no indent or outdent item (`EditorAccessoryItems.swift` contains none).
  - There is no Shift-Tab handling on iOS at all.
- **Cause 3: plain paragraphs.** Tab outside a list inserts a literal tab; a tab-indented paragraph after a blank line is an indented code block, so paragraph indentation cannot work in markdown.
- **Also:** Return on an empty nested item strips the marker but leaves the indent (`MarkdownEditing.swift:290-300`) instead of stepping out one level.
- **Fix:**
  1. Make Tab structure-aware: indent to the previous sibling's content column (2 spaces under `- `, 3 under `1. `), and refuse with a beep when there is no item above to nest under, rather than producing a code block.
  2. Add indent and outdent commands to `MarkdownEditing`, put them on the iPhone accessory bar, and handle Shift-Tab on iOS hardware keyboards.
  3. Make Return on an empty nested item outdent one level.
- **Question for the owner:** which platform, and is the line a list item or plain text? The answer picks between causes 1, 2 and 3.

## 2. Market survey

| App | Modes (default) | Syntax at caret | Tables / tasks / links | Storage and round-trip | Mode memory, mobile |
|---|---|---|---|---|---|
| Obsidian | 2 views (Editing, Reading) × 2 editing modes (Live Preview default, Source) [1] | Hidden; revealed on the caret's syntax/line | Table editor in Live since 1.5, auto-formats source [2]; click follows links [3] | Plain `.md`, buffer-decorated; one report of line-ending rewrite on open [4] | Global default plus per-tab; per-note via plugin only [5]. Mobile toggle in header, users want it reachable [6] |
| Typora | 1 hybrid surface + Source toggle (⌘/) [7] | Not verified from docs | GUI table editing [8] | Plain `.md` but normalises on save [9][10] | Mobile app: not verified |
| MarkText | WYSIWYG + source | n/a | n/a | Rebuilds the file from a block model; modified on open [11] | n/a |
| Bear 2 | 1 editor, global "Hide Markdown" toggle [12] | Hidden outside caret/selection [13] | In-place tables | SQLite database; markdown is export [14] | Global |
| iA Writer | Styled plain-text editor + separate Preview [15] | Always visible | ⌘-click wikilinks in editor, plain click in Preview [16] | Plain files | Swipe to Preview on iPhone [17] |
| Ulysses | 1 editor; preview at export [18] | Always visible; links/images collapse to "text objects" [19] | n/a | Proprietary library; external folders lose Markdown XL features [20] | n/a |
| Zettlr | 1 editor; per-element render settings and a raw switch [21] | Per-element | Visual table editor [22] | Not verified | n/a |
| Drafts | Highlighted source + separate preview [23] | Always visible | Tappable `[ ]` in the editor [24] | Not verified | n/a |
| Logseq | Outliner; caret block raw (not verified) | Per block | n/a | Writes `collapsed::`/`id::` into the `.md` [25] | n/a |
| Craft, Notion, Apple Notes | Block or rich text only | Never shown | Native blocks | Markdown is import/export and lossy [26][27][28] | n/a |

**What users like:** one obvious editing surface; tappable checkboxes that make a tiny source edit (Drafts); always-visible but dimmed markers that never move text (iA Writer, Ulysses); a thumb-reachable preview on phones.

**What users dislike:**

- Text shifting and the caret landing inside markers when syntax reveals (Obsidian [29][30], Bear [13]).
- Three named modes (Obsidian "just 2 view modes" [31]).
- Live and Reading rendering differently [32].
- Accidental link-follow on touch [33].
- Editors that rewrite files (MarkText [11], Typora [10]).

The dividing line for fidelity is architectural. Apps that decorate the text buffer keep files intact; apps that hold a block model and re-serialise do not. Notetaker is already on the safe side.

## 3. Options

### A. Keep three modes, fix the rendering (conservative)

- **Sees (Mac and iPhone):** the same picker. Source becomes honest: one font, one size, colour-only highlighting, no drawn decorations, no thumbnails, frontmatter plain. Live and Reading agree on tokens, frontmatter order and checkbox glyphs. iPhone keeps its place when entering Reading.
- **Code:**
  - A `sourceStyle` branch in `MarkdownHighlighter.applyAttributes` and `MarkdownTheme` (colour and weight only; keep the checkbox link).
  - Gate the image, rule, chip and indent passes on Live.
  - Strip frontmatter before styling.
  - Publish the caret line on iOS; seed `lastEditingMode`.
  - Add due/priority styled kinds via `TaskTokenParser`.
  - Keep frontmatter file order.
- **Fidelity:** unchanged, attribute-only. Decide whether table auto-align stays in Source.
- **Risk S, effort S–M, 3 specs** (Source purity; Live/Reading parity; iPhone position). D1–D3 above are separate fix-now work, about 3 more specs.
- **Lost:** nothing, but the three-way choice and the Live reflow remain.

### B. Merge into one hybrid editor (the owner's idea)

- **Sees:** one editing screen. Type markdown or use the format bar / accessory bar / shortcuts; markers hide off the caret as Live does now. A "Show Markdown" toggle (⌘/) flips the same text view to pure source. Reading becomes a Preview toggle (⌘E, the iPhone button) rather than a third peer. The picker goes: Mac header gets one toggle plus a Preview button; iPhone keeps tap = Preview and gains a ⋯ item for Show Markdown.
- **Code:**
  - `EditorMode` becomes two axes (`showMarkup: Bool`, `previewing: Bool`), migrated from the stored raw value.
  - `NotesView` picker, menus and `ShellCommands` change.
  - Two font rows replace three, or Source keeps its own.
  - EditorKit needs Option A's Source fixes, plus reflow work for the hybrid to earn default status: reveal by colour instead of the 0.01 pt collapse where width allows, and click-at-span-edge handling.
- **Fidelity:** still a decorated buffer; no block model, no serialiser. Rule to write down: the file changes only from a user edit or an explicit command.
- **Risk M, effort M, 4–5 specs.**
- **Lost:** the at-a-glance three-segment picker; possibly per-mode font independence.

### C. Styled source as the only editor, plus Preview (iA Writer / Drafts model)

- **Sees:** markers always visible but dimmed; headings bold; text never moves under the caret. Tappable checkboxes stay. Preview is the rendered view. Live Preview is retired.
- **Code:** Option A's Source work becomes the main path; delete `RevealScope`, `updateReveal`, hidden-marker attributes and their tests; keep the table grid as an optional decoration. `NotesView` drops to two modes.
- **Fidelity:** the strongest. What you see is the file.
- **Risk S, effort M (mostly deletion), 3 specs.**
- **Lost:** inline hiding of markers, and the FEATURES.md decision #4 that Live hybrid is the default (`FEATURES.md:43`) would be reversed.

### D. True WYSIWYG blocks inside the hybrid (Typora-grade)

- **Sees:** as B, plus real table cells with proportional fonts, inline images at size, chips for all task tokens; raw text appears only inside the block being edited.
- **Code:** TextKit 2 attachment or overlay views per block in EditorKit, cell-to-source edit mapping in `TableEditing`, and ReadingKit's block views reused inside the editor so there is one renderer.
- **Fidelity:** at risk. Every widget edit must be a minimal source splice with table tests, or it drifts toward Typora/MarkText-style normalisation.
- **Risk L, effort L, 7–9 specs.**
- **Lost:** predictability; months of shakedown. `specs/rendering/00-overview.md` already rejected WYSIWYG-over-HTML.

## 4. Recommendation

Do **A now, then B's restructure**, and keep D off the table.

- A is needed under every option, because a raw-source view survives in all of them and is what the owner uses daily. Its defects are concrete and cheap to fix.
- B answers the owner's actual question. The market's steady state is one editing surface with a source toggle and a preview. Notetaker's Source and Live are already one text view, so the merge is mostly a UI and settings change once Source is clean.
- C is the fallback if, after A, the owner still prefers Source. That would be evidence that hide/reveal is not worth its reflow, and C is then cheaper than polishing Live.

Open questions for the owner:

1. What exactly looks wrong in Source? A screenshot of a note with frontmatter, a table and a task list would confirm or reorder the list in section 1.
2. Should Source be pure (monospace, colour only), or keep some decoration (bold headings, tag colours, clickable checkboxes)?
3. Keep Reading as a separate renderer, or accept Live as "good enough to read" and drop ReadingKit later?
4. Per-note mode memory? It cannot live in the file without frontmatter noise; a local, rebuildable preference would be the only compliant form.
5. Should table auto-align run in Source, or only in the hybrid?
6. Mac: a visible formatting toolbar in the hybrid, or shortcuts and menus only?
7. Link click: follow on click (Obsidian) or ⌘-click in the editor and plain click in Preview (iA Writer)?
8. One font setting for editing, or keep separate Source and Live fonts?

## Sources

1. https://help.obsidian.md/edit-and-read
2. https://obsidian.md/changelog/2023-11-20-desktop-v1.5.0/ and https://obsidian.md/changelog/2024-02-06-desktop-v1.5.4
3. https://forum.obsidian.md/t/add-setting-to-enable-simple-left-click-link-editing-in-live-preview-mode/33687
4. https://forum.obsidian.md/t/viewing-a-file-with-different-line-endings-causes-file-to-save-with-new-line-endings/37955
5. https://community.obsidian.md/plugins/obsidian-view-mode-by-frontmatter
6. https://forum.obsidian.md/t/mobile-make-the-reading-mode-toggle-button-more-reachable-overrides-the-ribbon-menu-button/101421
7. https://support.typora.io/Shortcut-Keys
8. https://support.typora.io/Table-Editing
9. https://support.typora.io/Strict-Mode
10. https://markdownguide.org/tools/typora/ and https://github.com/typora/typora-issues/issues/6052
11. https://github.com/marktext/marktext/issues/2189 (opened directly)
12. https://bear.app/faq/how-to-use-markdown-in-bear/
13. https://community.bear.app/t/markdown-hiding-syntax-highlighting-vs-rich-text/9919
14. https://bear.app/faq/where-are-bears-notes-located/
15. https://ia.net/writer/support/basics/markdown-guide
16. https://ia.net/writer/support/library/wikilinks
17. https://apps.apple.com/app/id775737172
18. https://help.ulysses.app/introduction/markdown-xl
19. https://blog.ulysses.app/yummy-text-objects/
20. https://help.ulysses.app/external-folders
21. https://docs.zettlr.com/en/core/editor
22. https://zettlr.com/post/zettlr-400-released
23. https://docs.getdrafts.com/docs/editor/previews
24. https://docs.getdrafts.com/docs/editor/tasks
25. https://discuss.logseq.com/t/please-add-possibility-to-avoid-having-collapsed-true-inside-the-page/6662
26. https://support.craft.do/en/import-and-export
27. https://www.notion.com/help/export-your-content
28. https://support.apple.com/en-au/102223
29. https://forum.obsidian.md/t/fully-visual-editor-mode-wysiwyg/41517
30. https://forum.obsidian.md/t/clicking-at-the-end-of-a-line-of-bolded-text-puts-cursor-inside-the-asterisks/117370
31. https://forum.obsidian.md/t/just-2-view-modes/51502
32. https://forum.obsidian.md/t/live-preview-and-reading-mode-are-very-different/87552
33. https://forum.obsidian.md/t/bug-too-easy-to-accidentally-follow-a-link-in-live-preview-mode/33972
