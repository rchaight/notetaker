# 04 — D3b: Indent and Outdent on the iPhone and iPad accessory bar

> **Base: `ui/program`**, after spec 03 has merged to `main` and `main` has been merged into `ui/program`. Branch `ui/e04-accessory-indent`, PR into `ui/program`, commit prefix `UI E04:`, PROGRESS row **268**. File:line below is `ui/program` @ `c3e948d`; re-read after the merge.
> Owner defect D3, cause 2: on the phone there is no way to indent. Wave U1.

## Scope

Two buttons on the keyboard accessory bar B02 built: Outdent and Indent. They run spec 03's commands. The keyboard path from spec 03 is moved onto B02's `perform` so every indent edit on iOS resets undo the same way.

## Verified findings (`ui/program` @ `c3e948d`)

- `EditorAccessoryItems.full` (`EditorAccessoryItems.swift:78-144`) has no indent or outdent item. `.tokens` (iPad) is the six ids in `tokenIDs` (`:62`).
- The bar turns each item into a button and sends `item.command` to `performFromBar` (`MarkdownEditor.swift:1472-1476`), which calls `perform(_:on:)` (`:1456-1467`): `MarkdownEditing.apply`, `replaceCharacters`, `selectedRange`, `undoManager?.removeAllActions()`, `restyle`. A command that applies nothing returns false and changes nothing.
- Tests pin the order: `fullOrderStartsWithMostUsed` expects the first five ids `todo, due, priority, bold, italic`; `tokensContentIsTheSixTokenButtons` expects exactly the six token ids (`EditorAccessoryItemsTests.swift`).
- After the merge, spec 03 has added `EditorCommand.indent` / `.outdent` (handled by `MarkdownEditing.apply`) and an iOS `performIndent(outdent:on:)` that edits with `replaceCharacters` without touching undo.

## Design

### `EditorAccessoryItems.swift`

Insert after `italic`, in this order:

```swift
.init(id: "outdent", symbol: "decrease.indent", label: "Outdent", command: .outdent),
.init(id: "indent", symbol: "increase.indent", label: "Indent", command: .indent),
```

`tokenIDs` becomes `["due", "priority", "tag", "mention", "kind", "repeat", "outdent", "indent"]`, so the iPad bar gets both (its header row has no indent control).

### `MarkdownEditor.swift`, iOS coordinator only

`performIndent(outdent:on:)` keeps returning spec 03's `IndentOutcome` (the `"\t"` case needs `.notApplicable`), but its `.edit` branch calls `perform(outdent ? .outdent : .indent, on: textView)` and then publishes the text synchronously, as `performFromBar` does. No second copy of the `replaceCharacters` sequence remains in it.

## Acceptance criteria

1. `EditorAccessoryItems.items(for: .full).map(\.id)` has `outdent` then `indent` directly after `italic`; the first five ids are unchanged. `items(for: .tokens).map(\.id)` is the six token ids followed by `outdent`, `indent`. Their commands are `.outdent` and `.indent`; neither has a menu (`menuIsPrimary` false, `alternatives` empty).
2. `tokensContentIsTheSixTokenButtons` is renamed and updated to the eight ids; `everyItemHasALabelAndUniqueId` and `onlyHeadingAndInsertOpenTheirMenuOnTap` pass unchanged.
3. `grep -n 'replaceCharacters' Packages/EditorKit/Sources/EditorKit/MarkdownEditor.swift` shows no occurrence inside `performIndent`.
4. `git diff origin/ui/program --stat` lists only `EditorAccessoryItems.swift`, `MarkdownEditor.swift`, `EditorAccessoryItemsTests.swift` and `PROGRESS.md`; the macOS half of `MarkdownEditor.swift` is unchanged. CI green.

## Files expected to change

`Packages/EditorKit/Sources/EditorKit/EditorAccessoryItems.swift`, `Packages/EditorKit/Sources/EditorKit/MarkdownEditor.swift` (iOS `performIndent` only), `Packages/EditorKit/Tests/EditorKitTests/EditorAccessoryItemsTests.swift`, `PROGRESS.md` (row 268).

**Must NOT touch:** `EditorAccessoryBar.swift` (it renders whatever the list holds), `ListIndentation.swift`, `MarkdownEditing.swift`, `NotesView.swift`, the macOS coordinator.

## Non-goals

Disabling the buttons when the command would be refused; haptics on refusal; reordering the existing buttons; a real undo for bar edits (B02 decided to clear the stack).

## Tests

`EditorAccessoryItemsTests` (acceptance 1–2) in CI.

## DEVICE-ONLY checks (Robert)

1. iPhone: with the caret on the second item of a list, Indent nests it and Outdent brings it back; the keyboard stays up and the caret stays on the line.
2. iPhone: Indent on the first item of a list does nothing. Indent on a plain line makes it a bullet (spec 03, option A).
3. iPad on-screen keyboard: both buttons are on the bar after the six token buttons.
4. VoiceOver reads "Outdent" and "Indent"; touch-and-hold shows the large-content title.
5. iPad hardware keyboard: Tab and Shift-Tab still work after this change.

## Builder model

sonnet.
