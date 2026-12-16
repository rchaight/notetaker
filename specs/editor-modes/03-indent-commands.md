# 03 — D3a: structure-aware Tab / Shift-Tab, Return-outdent, hardware keyboard, plain-paragraph Tab

> **Base: `main`** (`origin/main` @ `4e19355`; every file:line below was read there). Branch `fix/editor-indent-commands`, PR into `main`, commit prefix `Editor:`, PROGRESS row **267**.
> Owner defect D3: "I can't double indent." Wave M1. The accessory-bar buttons are spec 04 (`ui/program`; `main` has no accessory bar).

## OPEN QUESTION for Robert — what should Tab do on a plain paragraph line?

Markdown has no paragraph indent. A 4-space or tab indent after a blank line **is** a code block, which is what Tab produces today on a plain line. Whatever is picked must never create a code block silently.

| option | what Tab does on a plain line | in the file | for | against |
|---|---|---|---|---|
| **A. List item (recommended, built by default)** | Turns the line into `- line`. A second Tab nests it under the item above, when there is one. | `- line`, `  - line` | The only option that gives real levels: "double indent" becomes depth 2, and it looks the same in Obsidian, GitHub and Preview. One ⌘Z or the Bullet button undoes it. | A bullet appears on a line you may have wanted as prose. |
| B. Blockquote | Prefixes `> `; again for `> > `. | `> line` | Indents visibly in every renderer. | Means "quotation"; Live draws a quote bar and secondary colour. |
| C. Em spaces | Inserts U+2003 at the line start, one per press. | `␣␣line` (invisible characters) | The only true paragraph indent; never a code block (U+2003 is not indentation to CommonMark). | Invisible characters in the file: other apps show a gap they cannot explain, search and trimming do not expect them, and they are easy to leave behind. |
| D. Refuse | Beep, no change. | nothing | Nothing surprising ever happens. | The key does nothing on prose. |

**Default applied unless you answer: A.** It is one constant (`ListIndentation.plainLinePolicy`); switching to D is a one-line change. B or C would be a small follow-up.

## Scope

- Tab and Shift-Tab on list items nest and un-nest by the list's real structure, on the Mac and on an iPhone/iPad hardware keyboard, and refuse instead of producing a code block.
- Return on an empty nested item steps out one level.
- Tab on a plain line follows the policy above.
- `EditorCommand.indent` / `.outdent` exist so spec 04 can put them on the accessory bar.

## Verified findings (`origin/main` @ `4e19355`)

- Mac: `doCommandBy` (`MarkdownEditor.swift:994`) handles `insertTab` (`:1031-1043`) and `insertBacktab` (`:1044-1056`): table cell navigation first, then `MarkdownEditing.indentListItems(in:selection:outdent:)`; when that returns nil the method returns false (`:1060`) and AppKit inserts a literal tab.
- `indentListItems` (`MarkdownEditing.swift:293-324`) prepends two spaces to every list line in the selection, with no check that there is an item to nest under and no depth limit (`:313`); outdent removes two spaces or one tab (`:304-311`).
- Under CommonMark the result is often not a nested item: four spaces with no item above is an indented code block; under a top-level `- ` item, 2 and 4 spaces are the same level and 6 spaces is continuation text of the parent (the `[ ]` stops being a task); under `1. ` a child needs 3 spaces. (From the CommonMark rules; not run here. Acceptance 1 uses the real parser as the oracle.)
- Return: `newlineContinuation` (`:260-289`) strips the marker of an empty item but leaves its indentation (`:271-282`).
- iOS: Tab is handled only as a typed `"\t"` in `textView(_:shouldChangeTextIn:replacementText:)` (`MarkdownEditor.swift:1537-1555`, case `:1544`). There is no Shift-Tab handling. `MarkdownUITextView` (`MarkdownRichTextView.swift:263`) overrides `paste` only. The iOS edit path writes with `textStorage.replaceCharacters` (`:1550`), which bypasses the undo manager; that is existing behaviour for Return and stays as it is here (see Non-goals).
- `parseListPrefix` (`MarkdownEditing.swift:333-352`) recognises `- [ ] `, `- [x] `, `- `, `* `, `+ ` and `N. ` / `N) `.
- A parsed `.listItem` range covers the whole item including its children (`StyleRanges.swift:253-259`), so an item's depth is the number of `.listItem` ranges containing its marker, minus one.

## Design

### New file `Packages/EditorKit/Sources/EditorKit/ListIndentation.swift`

```swift
public enum IndentOutcome: Equatable, Sendable {
    case edit(EditResult)   // apply it
    case refused            // consume the key, change nothing (Mac: beep)
    case notApplicable      // let the text view do its default (code blocks)
}

public enum PlainLineTabPolicy: Sendable { case listItem, refuse }

public enum ListIndentation {
    /// The owner's answer to the open question at the top of spec 03.
    public static let plainLinePolicy: PlainLineTabPolicy = .listItem

    public static func indent(
        in text: String, selection: NSRange, policy: PlainLineTabPolicy = plainLinePolicy
    ) -> IndentOutcome
    public static func outdent(in text: String, selection: NSRange) -> IndentOutcome
}
```

Pure; Foundation + MarkdownKit. How it finds structure (a parse via `MarkdownStyler`, or a line scan) is the builder's choice: the oracle tests decide. Columns count a tab as advancing to the next multiple of 4; only an item's own marker line is normalised to spaces. Every other subtree line keeps its content byte for byte (a tab inside a fenced or indented code block is content) and only gains or loses the level's columns at the front; refuse when that cannot be done exactly. A line of a parsed table is never bulleted or re-indented by the plain-line policy. *(Amended 2026-12-15 after the E03 review.)*

**Line classes**, decided for the line(s) the selection touches (the table check in the callers stays first and is unchanged):

| the line is | Tab | Shift-Tab |
|---|---|---|
| a list item | L1 | L2 |
| inside a fenced or indented code block | `.notApplicable` (a literal tab is content there) | remove one leading tab or up to 4 leading spaces; none → `.refused` |
| inside the frontmatter block | insert two spaces at the caret | `.refused` |
| a heading, blockquote line or thematic break | `.refused` | `.refused` |
| a plain paragraph line, or blank | P1 | P2 |

- **L1 Indent a list item.** Find the previous sibling S: the item before this one in the same list. None (first item of its list) → `.refused`. Otherwise the item's leading whitespace becomes `contentColumn(S)` spaces, where `contentColumn(S)` = S's indent columns + the width of S's marker with its following space (`- ` → 2, `1. ` → 3, `10) ` → 4; a task's `[ ] ` is content, not marker). Every line of the item's subtree shifts by the same number of columns.
- **L2 Outdent a list item.** Depth ≥ 1: the leading whitespace becomes the parent item's indent columns; the subtree shifts by the same amount. Depth 0 with leading whitespace: strip it. Depth 0 at column 0 → `.refused`. (Following siblings become children of the outdented item, as in every outliner.)
- **Multi-line selections.** Act on each top-most selected item (a selected item whose parent line is not selected). In a run of selected siblings, all take the shift computed for the first; if the first is refused, nothing changes and the outcome is `.refused`. Non-list lines inside the selection are left alone.
- **P1 Tab on a plain or blank line**, policy `.listItem`: strip the line's leading whitespace and prefix `- `. Each selected plain line becomes its own item. Policy `.refuse`: `.refused`.
- **P2 Shift-Tab on a plain line.** Leading whitespace present: remove it (all of it up to 4 columns, else 4 columns). None → `.refused`.
- **Selection after the edit.** A caret stays on the same character (moved by its line's shift; a caret inside the leading whitespace lands at the content start). A range keeps covering the same lines.

### `MarkdownEditing.swift`

- `EditorCommand` gains `case indent` and `case outdent`. `apply` maps them to `ListIndentation.indent` / `.outdent` and returns the edit for `.edit`, nil otherwise.
- `newlineContinuation`, empty-item branch (`:271-282`): when the empty item's depth is ≥ 1 (or it has leading whitespace), return the L2 edit instead, keeping the marker (`- `, `- [ ] `, `1. `). At column 0 the existing behaviour stays: strip the marker.
- Delete `indentListItems`; its two callers and its tests move to `ListIndentation`.

### macOS — `MarkdownEditor.swift`, `doCommandBy` (`:1031-1056`) only

After the table check in each case:

```swift
switch ListIndentation.indent(in: textView.string, selection: selection) {   // .outdent for Backtab
case let .edit(edit): return apply(edit)
case .refused: NSSound.beep(); return true
case .notApplicable: break
}
```

The `insertNewline` case is unchanged (it already calls `newlineContinuation`).

### iOS — `MarkdownEditor.swift` and `MarkdownRichTextView.swift`

- Coordinator: `func performIndent(outdent: Bool, on textView: UITextView) -> IndentOutcome`. For `.edit` it applies the edit exactly as `shouldChangeTextIn` does today (`:1550-1553`: `replaceCharacters`, `selectedRange`, `restyle`, publish the text).
- `shouldChangeTextIn` (`:1541-1554`): the `"\t"` case calls `performIndent(outdent: false, …)`; `.edit` and `.refused` return false, `.notApplicable` returns true. The `"\n"` case is unchanged.
- `MarkdownUITextView`: `public var onOutdent: (() -> Void)?` and an override of `keyCommands` that appends `UIKeyCommand(input: "\t", modifierFlags: .shift, action: #selector(outdentFromKeyboard))` with `wantsPriorityOverSystemBehavior = true`; the action calls `onOutdent`. `makeUIView` sets `textView.onOutdent` to call `performIndent(outdent: true, …)` (one added statement).
- Hardware Tab is expected to arrive through `shouldChangeTextIn` as `"\t"`. If the device check shows it does not (the focus system takes it), add the unshifted Tab key command the same way; record which in PROGRESS.
- A refusal on iOS is silent.

## Acceptance criteria

1. **Parser oracle** (`ListIndentationTests.swift`). For every list line of every fixture (flat bullets; `1.` / `10.` ordered; tasks; three levels; a 4-space-nested list; a tab-indented list; a loose list with blank lines between items; a list after a heading; a list after a paragraph; an item containing a fenced code block): `indent` either returns `.refused` or an edit after which `MarkdownStyler.styleRanges` shows (a) the item's depth is exactly one more, (b) the same number of `.listItem` and `.taskCheckbox` ranges as before, (c) no `.codeBlock` range that was not there before, (d) the item's subtree lines each one level deeper. `outdent` likewise with depth one less.
2. **Refusal.** `indent` on the first item of a list, on a list's only item, and on a first child returns `.refused`; `outdent` on a depth-0 item at column 0 returns `.refused`. In each case the text is unchanged.
3. **Content column.** `- a\n- b` + Tab on `b` → `- a\n  - b`. `1. a\n2. b` + Tab on `2.` → `1. a\n   1. b`. `10. a\n11. b` → four spaces and `1. b`. (Amended 2026-12-15: an ordered item that becomes a first child restarts at 1, because CommonMark lets an ordered list interrupt a paragraph only when it starts at 1. The same applies on outdent to whichever sibling becomes a first child. Round trips are compared ignoring ordered digits.) A second Tab on the now-nested only child → `.refused`.
4. **Subtree and round trip.** Indenting an item with two children moves all three lines; `outdent` after `indent` restores the original text byte for byte, for every non-refused case in acceptance 1 whose original used space indentation.
5. **Return.** `- a\n  - ` with the caret on the empty nested item → `- a\n- `; again at column 0 → the marker is removed (today's behaviour); `- [ ] a\n  - [ ] ` → `- [ ] a\n- [ ] `.
6. **Plain lines.** With `.listItem`: `text` → `- text`; a blank line → `- `; `   text` (3 spaces) → `- text`; the parse shows a list item and no code block in every case. With `.refuse`: `.refused`. A heading or quote line → `.refused`. A line inside a fenced block → `.notApplicable` for Tab.
7. **No code block, ever.** A test sweeps every line of every fixture (list and non-list) with `indent` and with `outdent` and asserts the count of `.codeBlock` ranges never increases.
8. **Selection.** Caret positions and range selections after indent and outdent as specified; a multi-line selection across two siblings moves both under the previous sibling.
9. `grep -rn 'indentListItems' Packages App` returns nothing. `MarkdownEditing.apply(.indent, …)` and `.outdent` return the same edits as `ListIndentation`.
10. Coordinator test (macOS, pattern `RevealScopeTests.swift:379`): `doCommandBy(#selector(NSResponder.insertTab(_:)))` on a first list item returns true and leaves `textView.string` unchanged (no tab character inserted); on a second item it nests it.
11. Existing EditorKit tests green except the three `indentListItems` cases in `MarkdownEditingTests.swift` (`:207-225` on `main`), which are rewritten against `ListIndentation` with the new expectations. CI green on the draft PR.

## Files expected to change

- `Packages/EditorKit/Sources/EditorKit/ListIndentation.swift` (new)
- `Packages/EditorKit/Sources/EditorKit/MarkdownEditing.swift` (`EditorCommand`, `apply`, `newlineContinuation`; remove `indentListItems`)
- `Packages/EditorKit/Sources/EditorKit/MarkdownEditor.swift`: macOS `doCommandBy` Tab and Backtab cases; iOS `shouldChangeTextIn`, new `performIndent`, one statement in `makeUIView`
- `Packages/EditorKit/Sources/EditorKit/MarkdownRichTextView.swift` (`MarkdownUITextView` only)
- `Packages/EditorKit/Tests/EditorKitTests/ListIndentationTests.swift` (new), `MarkdownEditingTests.swift`
- `PROGRESS.md` (row 267)

**Must NOT touch:** `restyle`, `scheduleRestyle`, `textDidChange`, the reveal path (spec 01); `MarkdownHighlighter.swift`, `MarkdownTheme.swift` (specs 05, 06); the fragment delegate (spec 07); the table branches of `doCommandBy`; `TableEditing.swift`; `App/`; `ShellCommands.swift` (no menu items in this spec).

## Non-goals

- Accessory-bar buttons (spec 04). Menu items or ⌘] / ⌘[ shortcuts.
- How indentation is drawn (spec 05). After this spec a 4-space-nested item may still draw two levels deep until 05 lands.
- Routing the iOS edit through the undo manager. On `main` the iOS Return and Tab edits bypass undo; `ui/program` (B02) clears the undo stack after such edits, and spec 04 extends that to these commands.
- Renumbering ordered lists after a move. Converting tabs to spaces on lines the edit does not touch.
- Options B and C of the open question.

## Tests

`cd Packages/EditorKit && swift test` in CI: `ListIndentationTests` (acceptance 1–8), the coordinator test (10), the updated `MarkdownEditingTests`.

## DEVICE-ONLY checks (Robert)

1. Mac: in a list, Tab on the second item nests it; Tab again beeps; Shift-Tab brings it back. Tab on the first item of a list beeps and nothing changes. Under a numbered item the child lines up under the parent's text.
2. Mac: Tab on an item that has children moves the children with it.
3. Mac: Return on an empty nested bullet steps out one level; Return again at the left margin ends the list.
4. Mac: Tab on a plain line makes it a bullet (option A); ⌘Z restores it. No line ever turns into a grey code block from Tab.
5. iPad or iPhone with a hardware keyboard: Tab and Shift-Tab do the same as on the Mac (without the beep). If Tab inserts a tab character or moves focus instead, report it.
6. In Preview/Reading and in the To-Do tab, a task you nested with Tab is still a task.

## Builder model

sonnet. Acceptance 1 and 7 are the judges; do not special-case fixtures to pass them.

## Review follow-ups (2026-12-16, after the round-3 pass; none blocking)

PR #26 passed at `c0fd750`. Take these with spec 04, which adds the iPhone buttons on the same code.

1. **Blank lines inside indented code end the subtree early** (`subtreeEnd`). Usually the parser check then refuses (a needless beep). With two blank lines after the code, a following paragraph can stay behind and move to the item above; no text is lost. Fix: skip blank lines before the kind switch.
2. **A fence the scan sees but the parser rejects** (for example `` ```a``` note ``) makes later list items scan as plain text, so Tab gives `- - b`. Visible, but iOS has no undo for it. Fix: refuse, or rescan with that opener as plain.
3. **Tests with an exact outcome** are missing for: a task with text, an item with a continuation line, un-nesting a numbered child, and a list in a note that has a table and a fence elsewhere.
4. **Owner decision:** Tab on an empty line directly under a paragraph beeps, because `- ` there reads as a heading underline until something is typed. Allow it instead once spec 06's single-dash rule has removed the heading flash?
5. The header comment in `ListIndentation.swift` and PROGRESS row 267 still describe the older check.
