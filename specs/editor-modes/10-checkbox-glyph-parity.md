# 10 — Checkbox bubble for every task marker (the one cheap parity fix)

> **Base: `ui/program`** (file:line read at `c3e948d`; `ListGlyphSubstitution.swift` is identical on `main`). Branch `ui/e10-checkbox-glyph`, PR into `ui/program`, commit prefix `UI E10:`, PROGRESS row **274**.
> Phase 2. Owner decision 4 (2026-12-15): Reading is going away, so Live/Reading parity work is limited to what is cheap. This is the cheap one; it also improves the hybrid, which stays. Wave U1: any time after spec 05 is in `ui/program`; touches no file another spec touches.

## Scope

The hybrid (Live) shows the round checkbox bubble only for `- [ ]`. Tasks written `* [ ]`, `+ [ ]` or `1. [ ]` show raw brackets, while Preview shows a checkbox for all of them. Make the hybrid swap the glyph for every task marker. Display-only and equal-length, as now.

## Verified findings (`ui/program` @ `c3e948d`)

- `ListGlyphSubstitution.substituted(paragraph:)` (`ListGlyphSubstitution.swift:15-60`) tries `- [ ]`, `- [x]`, `- [X]` (`:40-48`), then the bare bullets `- `, `* `, `+ ` (`:49-57`). So `* [ ] task` becomes `•` + figure space + raw `[ ] task`, and ordered lines are never touched.
- Every swap asserts equal UTF-16 length (`:23`). The glyph replaces `[`, the first character of the clickable token range, so the toggle link and its styling land on the glyph (`:34-38`).
- Checkbox tokens come from the parse, not from this file (`MarkdownKit/TaskCheckboxes.swift`), so `* [ ]` and `1. [ ]` are already clickable and already styled; only the glyph is missing.
- It runs only in Live and never inside code regions (`MarkdownEditor.swift:1070-1077`, iOS `:1648-1655`).
- Spec 05 measures the displayed prefix through this function, so the hanging indent follows automatically.

## Design

In `substituted(paragraph:)`:

- `* [ ]`, `* [x]`, `* [X]`, `+ [ ]`, `+ [x]`, `+ [X]`: the same replacement strings as the `-` forms (two figure spaces, `○` or `●`, two hair spaces).
- Ordered tasks, `N. [ ]` / `N) [ ]` with 1–9 digits and `x` / `X` variants: the number, its delimiter and the space stay as typed; only the three token characters are swapped, for `○` or `●` followed by two hair spaces (3 → 3).
- Order: all task forms before the bare-bullet forms, as now. Keep the equal-length assertion on every swap.

## Acceptance criteria

1. `ListGlyphSubstitutionTests` (extend the existing glyph tests, or a new file): for each of `* [ ] t`, `+ [x] t`, `1. [ ] t`, `12) [X] t`, and each with two and four leading spaces: the result is non-nil, has the same UTF-16 length as the input, contains `○` (or `●` when checked) at the offset of `[`, and no `[` or `]` before the task text.
2. Attributes survive: with a `.link` attribute on the token range of the input, the output has the same link on the glyph's offset.
3. Unchanged: `- [ ] t` and the three bare bullets produce exactly the strings they did before (pin them as literals); `1. item` (ordered, not a task) returns nil; a line with `[ ]` not at a list marker returns nil.
4. `RevealEquivalenceTests` and spec 05's `ListIndentLayoutTests` still pass (add `* [ ]` and `1. [ ]` to spec 05's marker table).
5. `git diff origin/ui/program --stat`: `ListGlyphSubstitution.swift`, tests, `PROGRESS.md`. CI green.

## Files expected to change

`Packages/EditorKit/Sources/EditorKit/ListGlyphSubstitution.swift`, EditorKit tests (glyph tests; one table row in `ListIndentLayoutTests.swift`), `PROGRESS.md` (row 274).

**Must NOT touch:** `MarkdownEditor.swift`, `MarkdownHighlighter.swift`, `MarkdownTheme.swift`, MarkdownKit, ReadingKit, `App/`.

## Non-goals

Every other Live/Reading difference in `00-review.md` §1 (task-token chips for `>date` / `!p1`, real table cells, frontmatter order, inline images, soft-break joining): they are the coverage list in spec 12 and are not worth doing twice. A bullet glyph for ordered lists.

## Tests

Acceptance 1–4 in the macOS CI job.

## DEVICE-ONLY checks (Robert)

1. In the editor with markers hidden: `* [ ] one`, `+ [ ] two` and `1. [ ] three` each show the round bubble; clicking (tapping) it checks the task and the file line becomes `[x]` with its completed date, as for `- [ ]`.
2. Put the caret into the marker and delete a character: the raw syntax reappears, as it does for `- [ ]`.
3. A long `1. [ ]` task wraps under its text.

## Builder model

sonnet.
