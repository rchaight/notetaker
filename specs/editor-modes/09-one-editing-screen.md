# 09 — One editing screen: Show Markdown toggle, Preview button, menus, Settings

> **Base: `ui/program`** (file:line read at `c3e948d`; re-read after specs 02, 06, 07 arrive via `main` and spec 08 is merged). Branch `ui/e09-one-screen`, PR into `ui/program`, commit prefix `UI E09:`, PROGRESS row **273**.
> Phase 2 (owner decision 1, 2026-12-15). Wave U3: after spec 08. Do not start before the Source cleanup (06, 07) is in `ui/program`: "Show Markdown" must show the cleaned-up Source.

## Scope

The three-segment Source / Live / Reading picker goes away on both platforms. There is one editing screen:

- by default markers hide off the caret (today's Live);
- **Show Markdown** (⌘/) flips the same text view to raw source (today's Source, after specs 06 and 07);
- **Preview** (⌘E on the Mac; the existing nav-bar button on the iPhone) swaps in the rendered read-only view (today's Reading, still ReadingKit).

The stored mode is migrated. Two cheap defects are fixed on the way: the phone keeps its place when Preview opens, and leaving Preview always returns to the editing state you were in.

## Verified findings (`ui/program` @ `c3e948d`)

- State: `@AppStorage("editorMode") private var editorMode = EditorMode.live` (`NotesView.swift:38`); iOS-only `@State lastEditingMode = .live` (`:42`), updated in `.onChange(of: editorMode)` (`:198-205`). A launch in Reading therefore returns to Live even for a Source user.
- Mount: `if editorMode == .reading { ReadingView(…) } else { MarkdownEditor(…, livePreview: editorMode == .live, …) }` (`:1658-1696`).
- Controls: `modePicker`, a segmented `Picker` over `EditorMode.allCases` (`:1266-1289`; Mac 220 pt with text, iOS 108 pt with icons); on a compact iPhone the nav-bar `modeMenuButton` (`:1763-1775`, placed at `:1717-1720`): tap = `toggleReading()` (`:1777-1784`), hold = pick one of three.
- Switching: `setMode` (`:1908-1923`) carries the position: editor → Reading uses `editorCaretLine()` (`:1932-1942`, nil on iOS, so the phone jumps to the top); Reading → editor uses `readingPosition.topLine` and `scrollTarget`.
- Other readers of the mode: `formatBar` (`:1304`), compact ⋯ items (`:1794`), `publishCommandState` (`:1815-1816`), `performMenuCommand` (`:1828-1832`), `editorTheme` (`:1970`), zoom (`:2009`, `:2017`), and `:2089`.
- Commands: `ShellCommand` cases `nextMode, toggleSourceLive, modeSource, modeLive, modeReading` (`ShellCommands.swift:19`; titles `:60-64`, symbols `:118-122`, shortcuts ⌘E `:171` and ⌘/ `:172`, availability `:237`, bus field `editorMode` `:302`, menu `:394-398`).
- Settings › Editor: font rows "Source", "Live Preview", "Reading" (`SettingsView.swift` Fonts section, about `:371-383`) and "View mode" with a three-way "Default mode for notes" picker and a caption naming ⌘E / ⌘/ (`:405-416`).
- Launch migration hook: `NotetakerApp.swift:32`.
- From spec 08: `EditorViewState`, its keys and `migrateIfNeeded`, `EditorCaretBox`, `MarkdownEditor(caret:)`.

## Design

### State (`NotesView.swift`)

```swift
@AppStorage(EditorViewState.showMarkupKey) private var showMarkup = false
@AppStorage(EditorViewState.previewingKey) private var previewing = false
@State private var caretBox = EditorCaretBox()
private var viewState: EditorViewState { .init(showMarkup: showMarkup, previewing: previewing) }
```

Delete `editorMode`, `lastEditingMode` and its `.onChange` block, `modeBinding`, `modePicker`, `modeMenuButton`'s picker, `toggleReading`.

- Mount: `if previewing { ReadingView(…) } else { MarkdownEditor(…, livePreview: !showMarkup, …, caret: caretBox) }`.
- `setPreviewing(_ on: Bool)` replaces `setMode`, with the same two position hand-offs. Entering Preview: `readingScrollLine = ReadingSourceLines(model.noteText).line(forUTF16Offset: caretBox.utf16Offset ?? 0)` on **both** platforms (the macOS window walk `editorCaretLine()` / `editorTextView(in:text:)` is deleted), and `editorCommand = nil` as today. Leaving: `scrollTarget` from `readingPosition.topLine`, as today.
- `toggleMarkup()` flips `showMarkup`; it needs no position work (same text view). It does nothing while `previewing`.
- `editorTheme` picks Source fonts when `showMarkup`, else the Live row; zoom reads and writes `viewState.fontMode`'s row; `formatBar` and the compact items use `viewState.isEditing`.

### Controls

Both are toggle-style buttons with a selected look, a title for VoiceOver and a `.help` tooltip naming the shortcut.

| where | Show Markdown | Preview |
|---|---|---|
| Mac header row (where `modePicker` was) | button, symbol `chevron.left.forwardslash.chevron.right`, selected when on, disabled while Preview is on | button, symbol `book`, selected when on |
| iPad header row | same two buttons, 44 pt targets | same |
| iPhone nav bar | — | the existing button: a plain `Button` now (no menu), symbol `book`, filled/selected when on, label "Preview" |
| iPhone ⋯ menu (`compactItems`) | `Toggle("Show Markdown", …)`, hidden while Preview is on | — |

Use `IconButton` / titled buttons as Track A3 requires; no `onTapGesture`, no icon-only button without a title.

### Commands (`ShellCommands.swift`)

- Remove `nextMode`, `toggleSourceLive`, `modeSource`, `modeLive`, `modeReading`.
- Add `toggleMarkup` (title "Show Markdown", ⌘/, symbol as above; available when a note is open and not previewing; checked when on) and `togglePreview` (title "Preview", ⌘E, symbol `book`; available when a note is open; checked when on).
- The bus publishes `editorViewState: EditorViewState` in place of `editorMode`; the View menu shows the two checkable items where the five were. The command palette picks the new cases up from the same list.
- `NotesView.performMenuCommand` handles the two new cases; `publishCommandState` publishes the state and `isEditing`.

### Settings (`SettingsView.swift`)

- "View mode" section: two toggles bound to the same keys, "Show Markdown" and "Open notes in Preview", and the caption "⌘/ shows the raw Markdown. ⌘E switches to Preview. Both are remembered."
- Font rows stay three, relabelled "Editing", "Markdown source", "Preview" (keys unchanged).

### Launch (`NotetakerApp.swift`)

`EditorViewState.migrateIfNeeded(store: UserDefaults.standard)` next to the font migration (`:32`).

## Acceptance criteria

1. `grep -rn 'EditorMode.allCases\|modePicker\|lastEditingMode\|nextMode\|toggleSourceLive\|modeSource\|modeLive\|modeReading\|AppStorage("editorMode")' App/` returns nothing.
2. `grep -n 'editorCaretLine\|editorTextView(in:' App/Notes/NotesView.swift` returns nothing; `caretBox` is passed to `MarkdownEditor` and read in `setPreviewing`.
3. `ShellCommand.toggleMarkup` has ⌘/ and `togglePreview` has ⌘E; no other command uses either shortcut (`grep -n 'key("e")\|key("/")' App/Shell/ShellCommands.swift` shows exactly those two).
4. Accessibility greps on the changed code: no `onTapGesture`; every new `Button` / `Toggle` has a title.
5. `git diff origin/ui/program --stat` lists only `App/Notes/NotesView.swift`, `App/Shell/ShellCommands.swift`, `App/Shell/SettingsView.swift`, `App/NotetakerApp.swift`, `PROGRESS.md`. No package changes.
6. CI green: macOS build, iOS Simulator build, format. Package tests untouched.
7. Device (Robert): the checklist below.

## Files expected to change

`App/Notes/NotesView.swift`, `App/Shell/ShellCommands.swift`, `App/Shell/SettingsView.swift`, `App/NotetakerApp.swift`, `PROGRESS.md` (row 273). If another file switches on the removed `ShellCommand` cases (check `grep -rn 'toggleSourceLive\|nextMode' App/`), update that switch and list the file in PROGRESS.

**Must NOT touch:** any package; `ReadingView`'s parameters; the format bar's contents; the accessory bar; `AppShell.swift` lock code; the iPhone header layout B02 built beyond the one button and one ⋯ item.

## Non-goals

- Retiring ReadingKit (spec 12, deferred). Any Live/Reading rendering parity work beyond spec 10.
- A formatting toolbar redesign; a link-click policy change (review questions 6 and 7).
- Per-note view state. Merging the Source and Live font rows.
- Reflow or caret behaviour of the hybrid (spec 11).
- Updating FEATURES.md: decision #4 (Live hybrid default, `FEATURES.md:43`) still holds; "optional Source … modes" now reads as the Show Markdown toggle. Reword it when Phase 2 ships, in the commit that merges `ui/program` to `main`.

## Tests

No package logic here (spec 08 carries the model tests). CI builds plus the greps in acceptance 1–5.

## DEVICE-ONLY checks (Robert)

1. **Migration.** Before installing, note your current mode on each device. After the update: Source users open with Show Markdown on; Live users with both off; Reading users in Preview.
2. Mac: the header has two buttons where the three-segment picker was. ⌘/ flips markers on and off in place: the scroll position and the caret do not move. ⌘E opens Preview at the place you were editing, and ⌘E again returns to the same place in the same state (Show Markdown still on if it was).
3. Mac: View menu shows "Show Markdown ⌘/" and "Preview ⌘E" with checkmarks; ⌘/ is greyed while Preview is on. The command palette lists both.
4. iPhone: the nav-bar button opens Preview **at the place you were**, not at the top, and returns you to where you were reading. ⋯ › Show Markdown flips the editor; the keyboard and accessory bar behave as before; no accessory bar in Preview.
5. iPhone: quit in Preview with Show Markdown on, relaunch, leave Preview: Show Markdown is still on.
6. iPad: the two buttons in the header row; ⌘/ and ⌘E from a hardware keyboard.
7. Fonts: Settings › Editor shows "Editing", "Markdown source", "Preview"; each still changes only its own view. ⌘= / ⌘− zoom the view that is showing.
8. Checkbox tap in Preview still toggles the task; Focus mode still works in both editing states.
9. VoiceOver reads "Show Markdown" and "Preview" with their on/off state.

## Builder model

sonnet. Read the whole of `NotesView.swift`'s mode code first; the compile errors after removing `editorMode` are the to-do list.
