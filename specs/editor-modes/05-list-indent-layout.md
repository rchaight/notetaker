# 05 — D2: list indentation from the parse; wrapped lines hang under their text

> **Base: `main`** (`origin/main` @ `4e19355`; every file:line below was read there, and these files are identical on `ui/program`). Branch `fix/editor-list-indent`, PR into `main`, commit prefix `Editor:`, PROGRESS row **269**.
> Owner defect D2: "The indentation seems off." Wave M1; disjoint from specs 02 and 03. Spec 01 follows it.

## Scope

Replace the regex-based list indent pass with one driven by the parsed list structure and by measured text widths:

- a wrapped list line continues under the item's text, for every marker (`- `, `10. `, `- [ ] `), at every level including the top one;
- nesting depth is drawn once, from the parse, so 2-space, 4-space and tab-indented lists of the same structure look the same in Live;
- Source adds no indent beyond the literal characters (owner decision 2);
- lines inside code blocks are never treated as list items.

Attribute-only: the pass writes `.paragraphStyle` and nothing else.

## Verified findings (`origin/main` @ `4e19355`)

- `applyListIndents` (`MarkdownHighlighter.swift:337-349`) matches `^( *)(?:[-*+]|[0-9]+[.)]) ` on the raw text (`:332-335`), takes `level = spaces / 2` (`:345`), skips level 0 (`:346`), and writes `theme.listIndentStyle(level:)`. It runs in Source and Live alike (`:264`, outside `if let reveal`).
- `listIndentStyle` (`MarkdownTheme.swift:382-388`): `firstLineHeadIndent = level × 22`, `headIndent = level × 22 + 22`, fixed points whatever the font, size or marker.
- Consequences, read from the code: a top-level item has no paragraph style, so its wrapped lines return to the left margin; nested wraps land 22 pt past the marker whatever its width; the 22 pt per level is added on top of the literal leading spaces; a 4-space-nested item draws two levels deep; tab-indented items get nothing (the regex matches spaces only); an indented `- ` line inside a fenced code block gets a list indent.
- Live swaps markers for glyphs of the same UTF-16 length but a different width (`ListGlyphSubstitution.swift:39-57`): `- ` → `•` + figure space; `- [ ]` → two figure spaces, `○`, two hair spaces. The checkbox token is styled 1.25× semibold monospaced (`MarkdownTheme.swift:238-245`). Ordered markers are not swapped.
- A `.listItem` styled range covers the item and its children (`MarkdownKit/StyleRanges.swift:253-259`); `.codeBlock` and `.table` ranges exist for the exclusions.
- Not seen on a device: wrapped-line positions are inferred.

## Design

### New file `Packages/EditorKit/Sources/EditorKit/ListIndentLayout.swift`

```swift
/// One list line's place in the parsed structure. Platform-neutral.
struct ListLine: Equatable {
    let paragraph: NSRange        // the line, including its newline
    let depth: Int                // 0 = top level (enclosing .listItem ranges - 1)
    let leading: NSRange          // the literal leading whitespace
    let prefix: NSRange           // marker through the space before the content;
                                  // for a task: through the space after "[ ]"
    let isMarkerLine: Bool        // false = a continuation line inside an item
}

enum ListIndentLayout {
    /// Every list line of `text`, from the parse. Skips lines inside `.codeBlock` and `.table`
    /// ranges and inside the frontmatter block.
    static func lines(in text: String, styled: [StyledRange]) -> [ListLine]

    /// The paragraph style for one line. `live` = glyph substitution and amplified nesting.
    static func paragraphStyle(for line: ListLine, in text: String, theme: MarkdownTheme, live: Bool) -> NSParagraphStyle
}
```

**Widths are measured**, with `NSAttributedString.size()`, using the fonts the attribute pass assigns: `theme.baseFont` for whitespace and the marker, and `theme.checkboxTokenAttributes(checked:)`'s font for the three token characters. In Live the prefix is measured in its displayed form: build the attributed prefix and pass it through `ListGlyphSubstitution.substituted(paragraph:)`, so a later change to the glyphs (spec 10) is picked up without touching this file. Cache nothing across calls except per-theme constants.

**Live** (`live == true`), with `step = theme.listLevelIndent`:

- marker line: `firstLineHeadIndent = max(0, depth × step − width(leading))`, so the marker sits at `depth × step` however the file is indented; `headIndent = max(depth × step, width(leading)) + width(displayed prefix)`.
- continuation line of an item at depth `d` (a hard-wrapped line of the item's paragraph): text starts at the item's content x: `firstLineHeadIndent = max(0, contentX − width(leading))`, `headIndent = max(contentX, width(leading))`, where `contentX` is the `headIndent` of the item's marker line.
- leading whitespace made only of tabs: set `tabStops = []` and `defaultTabInterval = step` on the style and `firstLineHeadIndent = 0`; `width(leading)` is `tabCount × step`.

**Source** (`live == false`): `firstLineHeadIndent = 0` always. `headIndent = width(leading) + width(literal prefix)`, so only wrapped lines move (they hang under the item's text). No amplification, no tab-stop change.

### `MarkdownTheme.swift`

- `public var listLevelIndent: CGFloat { (22 * baseFontSize / EditorFontPreferences.defaultSize).rounded() }`: 22 pt at the default size (today's look), scaling with zoom and Dynamic Type.
- Remove `listIndentStyle(level:)`.

### `MarkdownHighlighter.swift`

`applyListIndents` becomes: for each `ListLine` from `ListIndentLayout.lines(in: text, styled: styled)`, `write([.paragraphStyle: …paragraphStyle(for:in:theme:live:)], line.paragraph)`, with `live = reveal != nil`. It gains `styled` and `live` parameters; its one call site (`:264`) passes them. Delete `listLineRegex`. The call stays at the same position in `applyAttributes`, so later writes (image rows, blockquote styles are earlier; frontmatter and table styling are later) keep their precedence.

A blockquote inside a list, or a list inside a blockquote, keeps whichever paragraph style is written last today; do not merge styles in this spec.

## Acceptance criteria

1. **Structure, not spaces** (`ListIndentLayoutTests.swift`). `lines(in:styled:)` gives the same depths for `- a\n  - b\n    - c`, for the same list nested with 4 spaces per level, and for the same list nested with tabs: 0, 1, 2. Under `1. a`, a child at 3 spaces has depth 1.
2. **Code blocks and tables are skipped.** A fenced block containing `  - not a list` yields no `ListLine` and its paragraph has no list paragraph style after `highlight`. Same for a table row beginning `| - `.
3. **Hanging indent equals the measured prefix.** For each of `- item`, `* item`, `10. item`, `- [ ] task`, `- [x] task`, at depth 0 and depth 1, in Live and in Source: the line's `headIndent` equals the x at which its first content character starts. The test computes that x independently, as `firstLineHeadIndent` plus the measured width of the displayed leading whitespace and prefix (tolerance 0.5 pt).
4. **Top level hangs.** A depth-0 item has `headIndent > 0` in both modes.
5. **Live nesting is drawn once.** In Live the marker x (`firstLineHeadIndent + width(leading)`) is `depth × theme.listLevelIndent` (tolerance 0.5 pt) for the 2-space, 4-space and tab variants of acceptance 1.
6. **Source adds no first-line indent.** In Source (`reveal: nil`) every list paragraph has `firstLineHeadIndent == 0`, and no paragraph has `defaultTabInterval` changed.
7. **Continuation lines.** In `- item text\n  continued here` the second line's content starts at the same x as `item text` (Live and Source).
8. **Layout check** with a live TextKit 2 `NSTextView` 240 pt wide (pattern: the layout tests in `StableBlockTests.swift`): for a long `- [ ] ` task and a long `10. ` item, the second line fragment's origin x equals the x of the first content character on the first line (tolerance 1 pt). If offscreen TextKit 2 layout cannot be measured in CI, say so in PROGRESS and rely on acceptance 3 plus the device check; do not delete the attribute-level tests.
9. **Equivalence still holds.** `RevealEquivalenceTests` (both tests) pass with a nested-list fixture added that mixes all three marker types and a 4-space level.
10. `grep -rn 'listIndentStyle\|listLineRegex' Packages` returns nothing. Existing EditorKit tests green (update any that asserted the old 22-pt numbers). CI green.

## Files expected to change

- `Packages/EditorKit/Sources/EditorKit/ListIndentLayout.swift` (new)
- `Packages/EditorKit/Sources/EditorKit/MarkdownHighlighter.swift`: `applyListIndents`, `listLineRegex`, and the one call at `:264`. Nothing else in the file.
- `Packages/EditorKit/Sources/EditorKit/MarkdownTheme.swift`: `listIndentStyle` → `listLevelIndent`
- `Packages/EditorKit/Tests/EditorKitTests/ListIndentLayoutTests.swift` (new); one fixture added in `RevealScopeTests.swift`
- `PROGRESS.md` (row 269)

**Must NOT touch:** `MarkdownEditor.swift` (specs 01, 03, 07), `MarkdownEditing.swift` (spec 03), `ListGlyphSubstitution.swift` (spec 10), the rest of `applyAttributes`, `quoteParagraphStyle`, `imageParagraphStyle`, MarkdownKit, `App/`.

## Non-goals

- The checkbox token's 1.25× size in Live (it stays; Source loses it in spec 06, and this pass then measures the smaller token automatically because it reads the theme's attributes — spec 06 passes the Source attributes).
- Making Live and Source put text at the same x: Live amplifies nesting on purpose (PLAN M6.5, user request).
- Indent guides, a wider gap after the marker, bullets by depth.
- The key handling (spec 03).

## Tests

`ListIndentLayoutTests` (acceptance 1–8) and the extended equivalence fixtures (9), in the macOS CI job.

## DEVICE-ONLY checks (Robert)

1. Live, Mac and iPhone: a long bullet, a long `10.` item and a long task each wrap under their own text, at top level and nested two deep.
2. Live: the same outline typed with 2-space and with 4-space nesting looks the same.
3. Source (monospaced): nested items sit exactly where their spaces put them; wrapped lines hang under the text. Say so if you would rather they wrap to the left margin.
4. A list item with a second, hand-wrapped line: both lines start at the same x.
5. A code block containing lines that start with `  - `: drawn as code, no extra indent.
6. Text size up and down (⌘= / ⌘−, Dynamic Type on the phone): the indents scale with the text.

## Builder model

opus (paragraph styles feed TextKit 2 layout, and the pass sits inside the pipeline the equivalence tests guard).
