# 06 — Source look: one font, one size, colour and weight only; frontmatter plain

> **Base: `main`** (`origin/main` @ `4e19355`; every file:line below was read there; `MarkdownHighlighter.swift` and `MarkdownTheme.swift` are identical on `ui/program`). Branch `fix/editor-source-attributes`, PR into `main`, commit prefix `Editor:`, PROGRESS row **270**.
> Owner complaint: "rendering is off" in Source. Owner decision 2 (2026-12-15). Wave M3: after specs 05 and 01 are merged to `main`. Runs beside spec 07 (disjoint files: this spec does not touch `MarkdownEditor.swift`).

## Scope

The attribute half of the Source cleanup. In Source every character is in the Source font at the Source size, so a monospaced font lines up. Structure shows through weight, slant and foreground colour only. Frontmatter is plain dimmed text in both senses: no card styling, and its lines are never styled as a heading. Live is unchanged except that parse ranges inside frontmatter no longer leak into it.

What is **drawn** over the text (cards, pills, bars, thumbnails, hairlines) is spec 07.

## Verified findings (`origin/main` @ `4e19355`)

- Source is the Live pipeline with `reveal: nil` (`MarkdownEditor.swift:405`; doc comment `MarkdownHighlighter.swift:75-77`). Everything in `applyAttributes` before `if let reveal` (`:258-290`) runs in Source.
- Mixed sizes in Source, from `MarkdownTheme.attributes(for:)` (`:247-298`): headings enlarged (`headingFont`, `:143-146`); tags, mentions and kinds at 0.88× bold (`:277-294`); inline code and code blocks at 0.93× monospaced (`monoFont`, `:152-154`, `:258-263`). The checkbox token is 1.25× semibold monospaced (`checkboxTokenAttributes`, `:238-245`, written at `MarkdownHighlighter.swift:275-279`).
- Non-colour decoration in Source: inline-code and highlight backgrounds (`:259`, `:276`), link and wikilink underlines (`:264-266`, `:272-274`), strikethrough lines (`:255-257`, `:269-271`), the blockquote paragraph indent (`:268`, `quoteParagraphStyle` `:391-396`), and 290 pt of paragraph spacing under a standalone image line (`MarkdownHighlighter.swift:267-274`; `imageParagraphStyle`, `MarkdownTheme.swift:371-376`).
- **Frontmatter as a heading.** `MarkdownStyler.styleRanges` parses whatever string it is given (`MarkdownKit/StyleRanges.swift:60-72`) and the coordinators pass the whole file (`MarkdownEditor.swift:406`, iOS `restyle` `:1467`). Under CommonMark, `key: value` lines followed by `---` are a setext H2. Live overwrites the block with the card fonts (`FrontmatterStyling.apply`, called at `MarkdownHighlighter.swift:318-323`); Source does not, so the frontmatter text takes the heading font. Inferred from the grammar, not observed; acceptance 4 tests it with the real parser. The existing Source test asserts only "not the card font" (`StableBlockTests.swift:215-219`).
- **An empty bullet turns the line above into a heading (added 2026-12-15, from the E03 review).** `- a` then Return, Tab gives `- a\n  - `. Until a character is typed, CommonMark reads `  - ` as a setext underline, so `a` is an H2 and takes the heading font for a moment. The same happens for `- ` on the line directly under a paragraph. This is the commonest way to nest an item, so it may be part of the owner's "flashing". From the grammar, not observed. **In scope here, both modes:** a setext heading whose underline is a single `-` (with optional spaces around it) gets no heading attributes. Styling only: the parse and the text do not change. Acceptance: a test with the real parser for both texts, in Live and Source, where the line above keeps its body font; `Title\n---` still styles as a heading.
- Tables in Source get no table font and no pipe dimming (`TableStyling.apply` is inside `if let reveal`, `:314`). That stays.

## Design

### One parse entry point that leaves frontmatter out — `MarkdownHighlighter.swift`

Spec 01 added `MarkdownHighlighter.parse(_:)` as the editor's one parse entry point (a pass-through) and pointed `highlight` and both coordinators at it. This spec changes its body only:

```swift
/// The styled ranges the editor works from: `MarkdownStyler.styleRanges` minus every range
/// that starts inside the frontmatter block. Frontmatter is metadata, not markdown.
public static func parse(_ text: String) -> [StyledRange]
```

- One `MarkdownStyler.styleRanges` call (the DEBUG parse counter must still move by exactly one), then a filter on `MarkdownDocument(source: text).bodyUTF16Offset`.
- Because every caller already goes through it, headings, fold chevrons, code regions, chip ranges and `SelectionContext` never see frontmatter in either mode, with no change to `MarkdownEditor.swift`. First check `grep -rn 'MarkdownStyler.styleRanges' Packages/EditorKit/Sources` shows only `parse` itself (plus any caller that is not styling the open note); if a coordinator still calls it directly, stop and report rather than editing `MarkdownEditor.swift` in this wave.

### Source attributes — `MarkdownTheme.swift`

```swift
/// Source: weight, slant and foreground colour only, always at `baseFontSize` in the theme's design.
public func sourceAttributes(for kind: MarkdownElementKind) -> [NSAttributedString.Key: Any]
public func sourceCheckboxTokenAttributes(checked: Bool) -> [NSAttributedString.Key: Any]
public var sourceFrontmatterAttributes: [NSAttributedString.Key: Any]
```

| kind | Source attributes |
|---|---|
| `.heading` | `designedFont(size: baseFontSize, bold: true)` |
| `.strong` | same bold font |
| `.emphasis` | `italicFont` |
| `.strikethrough`, `.taskCheckbox(checked: true)` | `.foregroundColor: secondaryColor` (no strike line) |
| `.link`, `.wikilink` | `.foregroundColor: accentColor` (no underline) |
| `.blockQuote` | `.foregroundColor: secondaryColor` (no paragraph style) |
| `.tag`, `.mention`, `.kindToken` | `.foregroundColor:` the same `tagColor` / `mentionColor` / `kindColor` as Live (no font) |
| `.inlineCode`, `.codeBlock`, `.highlightMark`, `.listItem`, `.taskCheckbox(checked: false)`, `.thematicBreak`, `.table`, `.image` | `[:]` |

- `sourceCheckboxTokenAttributes`: `.foregroundColor` only (`accentColor`, or `secondaryColor` when checked). The caller still adds the `.link` toggle URL, so the checkbox stays clickable.
- `sourceFrontmatterAttributes`: `[.font: baseFont, .foregroundColor: focusDimColor]`.

### `applyAttributes` — `MarkdownHighlighter.swift`

With `let source = reveal == nil`:

- the styled loop (`:259-261`) writes `theme.sourceAttributes(for:)` when `source`, else `theme.attributes(for:)`;
- the standalone-image paragraph spacing (`:267-274`) is skipped when `source`;
- checkbox tokens (`:275-279`) use `sourceCheckboxTokenAttributes` when `source`; the `.link` line is unchanged;
- after the Focus dim and before the fold pass, when `source`: write `theme.sourceFrontmatterAttributes` over `FrontmatterStyling.blockRange(in: text)`, clipped by `write`. (Folds stay last.)
- `applyListIndents` (spec 05) already gives Source no first-line indent. Its Source measurement of a task prefix must use `sourceCheckboxTokenAttributes`' font (the base font): pass the Source flag through to `ListIndentLayout` so the hanging indent matches the smaller token. This is the one line this spec changes in `ListIndentLayout.swift`.

The order of writes for Live is untouched. Spec 01's dirty rules need no change: Source and Live snapshots already force a full pass when the mode flips (R5), and every Source write here is a function of the same inputs.

## Acceptance criteria

1. **One size** (`SourceLookTests.swift`). For every fixture (the equivalence fixture set plus a note with frontmatter, headings H1–H3, bold, italic, inline code, a fenced block, a table, a task list with `#tag @person ?waiting`, a link, a wikilink, `==mark==`, `~~strike~~`, a quote, a rule and an image line), after `highlight(reveal: nil)` with a `mono` theme and with a `system` theme: every character's font has `pointSize == theme.baseFontSize`, and its family is the base font's family.
2. **Mono lines up.** With the `mono` design, the advance width of every character's font is the same (compare `"0"` measured in each distinct font in the storage).
3. **No drawn-style attributes.** In Source no character has `.backgroundColor`, `.underlineStyle` or `.strikethroughStyle`, and no paragraph style has non-zero `paragraphSpacing`, `paragraphSpacingBefore` or `firstLineHeadIndent`.
4. **Frontmatter is never a heading.** For `---\ntitle: Example\nstatus: draft\n---\n# Body\n`: `MarkdownHighlighter.parse` returns no range that starts inside the frontmatter block, while `MarkdownStyler.styleRanges` on the same text does (this pins the cause; if the parser returns none, record that in PROGRESS and keep the rest). In Source every frontmatter character has `baseFont` and `focusDimColor`. In Live the frontmatter attributes are the same as before this change.
5. **What stays.** In Source: a heading and `**strong**` are bold; `*emphasis*` is italic; a tag, a mention and a kind token carry their Live colours; an unchecked `[ ]` token is `accentColor` and carries the `notetaker-task://toggle/<offset>` link; a checked one is `secondaryColor` with the link.
6. **Focus mode in Source** still dims paragraphs away from the caret, including the frontmatter block.
7. **Live unchanged.** For every fixture without frontmatter, the Live `attributeDump` (any caret) is identical before and after this change (the existing equivalence and stable-block tests cover it; add one direct before/after test on two fixtures using a recorded expectation only if cheap). `sourceModeLeavesFrontmatterPlain` (`StableBlockTests.swift:215`) is tightened to assert the base font.
8. Spec 01's `EditRestyleTests` pass in Source and Live with the new fixtures. Parse-count tests still see exactly one parse per edit. CI green.

## Files expected to change

- `Packages/EditorKit/Sources/EditorKit/MarkdownHighlighter.swift`: the body of `parse`; the four Source branches in `applyAttributes`
- `Packages/EditorKit/Sources/EditorKit/MarkdownTheme.swift`: the three `source…` members
- `Packages/EditorKit/Sources/EditorKit/ListIndentLayout.swift`: the Source measurement flag (one line)
- `Packages/EditorKit/Tests/EditorKitTests/SourceLookTests.swift` (new), `StableBlockTests.swift`
- `PROGRESS.md` (row 270)

**Must NOT touch:** `MarkdownEditor.swift` (spec 07 owns it in this wave), `TableRendering.swift`, `FrontmatterLayoutFragment.swift`, `ListGlyphSubstitution.swift`, MarkdownKit, `App/`, the Live branches of `applyAttributes`.

## Non-goals

- Dimming syntax markers in Source (`#`, `**`, `-`). Not asked for; a candidate follow-up.
- Syntax colouring inside code blocks. A table font or aligned pipes in Source: with a monospaced Source font an aligned table already lines up once sizes are uniform; with a proportional font it cannot.
- Changing the Source font default (it is seeded to `mono`, `EditorFontPreferences.swift:57-59`).
- Parsing frontmatter keys for colour.

## Tests

`SourceLookTests` (acceptance 1–6), tightened `StableBlockTests`, the existing equivalence suites.

## DEVICE-ONLY checks (Robert), together with spec 07

1. Source, monospaced font, a note with frontmatter, a table, a task list, a code block and headings: every line is the same height and characters line up in columns; an aligned table's pipes line up.
2. Frontmatter is grey plain text with its `---` fences, not bold and not a card.
3. Headings are bold at body size; tags, @people and ?kind are coloured; checkboxes are `[ ]` in the accent colour and still toggle on click (tap on the phone).
4. Switch to Live and back (⌘/): Live looks exactly as before.

## Builder model

opus (edits the attribute pipeline that the equivalence tests guard).

## Review follow-ups (2026-12-16, after the round-1 pass; none blocking)

PR #30 passed at `4de008b`.

1. **Owner decision: a note that opens with a `---` rule.** `Frontmatter.split` takes everything from a first-line `---` to the next `---` line as frontmatter, whatever lies between. Live already draws that region as a card. Source now shows it plain grey, and in both modes it has no heading folds and its checkboxes don't toggle, while the To-Do list still shows its tasks (`NoteIndexer.swift:63` scans the whole file). **Security caution:** the same split decides whether a note is `locked`, and `ExportPolicy` and the MCP redaction rely on locked notes being recognised. Don't tighten it so that a block holding `locked: true` stops counting. A separate, editor-only "looks like frontmatter" test is safer.
2. **Frontmatter contrast in Source** is tertiary grey and doesn't lift when the caret is inside, unlike Live. Check legibility on device in light mode; secondary grey is the one-line alternative.
3. **Typing a closing `---` fence** makes the line above bold (Source) or large (Live) at the `--` step.
4. **`App/Notes/NoteInspector.swift:17`** parses the note itself, so its outline can list frontmatter or the line above an empty bullet as headings. Use `MarkdownHighlighter.parse`.
5. **Test gaps:** nothing pins the Source checkbox token at `ListIndentLayout.swift:303-304`; the `serif` and `rounded` designs are untested in Source.
6. The comment at `ProofingExclusions.swift:25` still names `MarkdownStyler.styleRanges`.
