# 12 — DEFERRED: retire ReadingKit; Preview becomes the hybrid, read-only

> **Status: DEFERRED. Do not build.** Owner decision 4 (2026-12-15): "Drop it later." **Gate: Robert says the hybrid is good enough to read in, after using Phase 2 (specs 08–11) day to day.** When the gate opens, re-baseline this file against `ui/program` (or `main`, if Phase 2 has shipped) and split it into buildable specs; the breakdown at the end is a starting point, not a commitment.
> Base when built: `ui/program`. PROGRESS row 276 is reserved for the first of its specs. Model: opus.

## Goal

One renderer. Today Preview is a second, separate renderer (`Packages/ReadingKit`, a SwiftUI view over the swift-markdown AST), and every difference between it and the editor is a place where the note looks different depending on a button. Phase 3 removes ReadingKit: Preview becomes the same text view with markers hidden everywhere, not editable, checkboxes still tappable.

## What Preview does today that the hybrid must cover first

Each row is a precondition. Evidence is `ui/program` @ `c3e948d`; ReadingKit is identical on `main`.

| # | Preview (ReadingKit) | Hybrid today | Needed |
|---|---|---|---|
| 1 | **Inline images**, wherever they appear in a paragraph, capped at `ReadingStyle.imageMaxHeight` (`ReadingBlockViews.swift:440-447`) | Standalone image lines only, a 280 pt thumbnail drawn below the raw line (`MarkdownHighlighter.swift:267-274`, `MarkdownTheme.swift:371-376`) | Images inside a paragraph; the raw `![…](…)` hidden off the caret |
| 2 | **Real tables**: a `Grid`, proportional font, column alignment from the separator row, horizontal scroll for wide tables (`ReadingBlockViews.swift:295-324`) | Monospaced source lines with dimmed pipes and drawn rules; aligned only when the source is padded | A table that reads as a table without padded source: cell layout independent of the characters, alignment honoured, wide tables usable. This is the largest item and the one closest to the review's option D |
| 3 | **Task token chips**: `>date`, `!p1`, `&every …`, `^id` and the rest rendered as chips from `TaskTokenParser` (`ReadingBlock.swift:57-64`) | Only `#tag`, `@person`, `?kind` are styled (`MarkdownKit/StyleRanges.swift:30-35`); due dates and priorities are raw text | Styled kinds for every task token, through `TaskTokenParser` (the one parser; never a local regex), with the chip palette Track A's DesignKit defines |
| 4 | **Tappable checkboxes** on every task item (`onToggleTask`, `NotesView.swift:1664`) | Clickable for all parsed tasks; bubble glyph for all markers after spec 10 | Taps must work while the view is not editable (macOS link clicks and the iOS tap recogniser both assume an editable view today) |
| 5 | **Soft-break joining**: a single newline inside a paragraph renders as a space (`ReadingInlineText.swift:175`) | Line breaks kept as typed | Decide: keep typed breaks in read-only too (simplest, and what the file says) or join them. Needs Robert's call when the gate opens |
| 6 | **Frontmatter as a properties block**, keys sorted (`ReadingDocument.swift:28-34`) | A card in file order | Nothing; file order is the better behaviour. Confirm with Robert |
| 7 | **Wikilinks open on a plain click** (`ReadingView.swift:127`, `onOpenNote`) | ⌘-click only (`MarkdownEditor.swift:57-59`) | Plain click or tap follows links when read-only |
| 8 | **External links open on click** | Styled, not followed on click | Same rule as 7 |
| 9 | **Markers never visible**; nothing reflows because there is no caret | Markers reveal at the caret | A read-only state with `RevealScope` that reveals nothing, and no caret |
| 10 | **Text selection and copy** of rendered text (`.textSelection(.enabled)`, `ReadingView.swift:119`) | Selection copies the markdown source | Decide whether copy from read-only yields source or plain text |
| 11 | **Locked note placeholder** (`ReadingBlock.Kind.locked`, `ReadingBlock.swift:107`) | The editor has its own locked placeholder path | Confirm the read-only state shows the same placeholder and never the ciphertext |
| 12 | **Raw HTML blocks shown as text** (`ReadingBlock.Kind.html`) | Shown as typed | Nothing |
| 13 | **Position hand-off** by file line (`ReadingSourceLines`, `readingScrollLine`, `readingPosition`) | Not needed: the same text view keeps its scroll position | Delete the hand-off |
| 14 | **Its own font row** ("Preview") and heading ladder (`ReadingStyle.headingScales`, kept in step with `MarkdownTheme.headingScales`, `MarkdownTheme.swift:127-141`) | Editing font row | Decide: keep a separate Preview font, or one font for both |
| 15 | **Heading folds, code cards with a language badge, quote bars, rules, highlight marks, strikethrough** | Already drawn in the hybrid | Nothing |

Rows 1–3 are real work in EditorKit; rows 4, 7, 8, 9 are the read-only state itself; the rest are decisions or deletions.

## Constraints when it is built

- The `.md` file stays the truth; styling stays attribute-only; glyph swaps stay equal-length. Rows 1 and 2 must not introduce a block model or a serialiser: anything drawn in place of text is a display substitution or a layout fragment over unchanged characters, and any edit made through a widget is a minimal source splice with table tests (the risk named under option D in `00-review.md` §3).
- No file write in read-only except the checkbox toggle, which is the same `RecurrenceEngine.completeTask` splice the editor uses.
- Spec 01's incremental == full equivalence tests cover every new attribute or substitution.
- ReadingKit is removed only after one release in which Preview already uses the hybrid, so there is a way back.

## Starting breakdown (re-plan at the gate)

1. Read-only state for `MarkdownEditor` (rows 4, 7, 8, 9, 10, 11): `isEditable` false, a reveal scope that reveals nothing, click and tap routing for checkboxes and links.
2. Task token styling through `TaskTokenParser` (row 3). Touches parser consumers, style ranges, chips and tests together (CLAUDE.md, "Task syntax").
3. Inline images (row 1).
4. Tables that read as tables (row 2). Needs its own design review first.
5. Switch Preview to the read-only hybrid; keep ReadingKit behind a debug setting for one release (rows 5, 6, 13, 14 decided here).
6. Delete `Packages/ReadingKit`, its `project.yml` entry, `ReadingStyle` wiring in `NotesView`, the Reading font row, and `EditorMode.reading`'s remaining uses; update CLAUDE.md's package list and FEATURES.md.

## Non-goals (now)

Everything. Until the gate opens, the only parity work in Track E is spec 10. In particular, do not add due-date or priority styling, inline images or table cells to the hybrid "on the way" in Phase 1 or 2.

## DEVICE-ONLY gate check (Robert)

After Phase 2 has been in daily use: read three real notes (one with a wide table, one with images, one task-heavy meeting note) in the editor with markers hidden instead of in Preview. Say which of rows 1–3 you actually missed. That answer sets the order of the breakdown, or closes the phase by keeping ReadingKit.
