# A6 — Mac keyboard: To-Do commands on the command bus, ⌘I for italic

Branch `ui/a6-mac-keyboard` · commit prefix `UI A6:` · wave 3 (after A1, A2, A4, A5 have merged) · runs beside A3.

## Scope

1. Five To-Do commands in the `ShellCommand` table, so they appear in a new **Task** menu and in the command palette, and act on the To-Do list's selection: Complete, Open Details, Due Today, Due Tomorrow, Delete.
2. While the To-Do list has keyboard focus on the Mac: Space completes, Return opens details, ⌫ deletes.
3. Italic moves from ⇧⌘I to ⌘I. ⇧⌘I keeps working through an invisible button in the Mac editor's tool row.
4. Settings › General › Shortcuts lists the new keys.

Delete goes through A4's `deleteTasks(_:)`, so one task deletes with an Undo toast and several ask first. This spec adds no write path of its own.

All line numbers are `main` @ `990f0f0`. Four specs have edited `TodoView.swift` before this one starts, so **find each site by symbol name.**

## Verified findings

- `App/Shell/ShellCommands.swift`: cases `:12-24`; `title` `:31-80` (exhaustive `switch`); `shortcut` `:141-181` (ends in `default: return nil`); `Scope` `:203-212`; `scope` `:214-228` (exhaustive); `isAvailable` `:254-263`; `ShellCommandBus` `:271-304`; `NotetakerCommands` `:309-419` (macOS only), menus in order Format, View additions, Note, Go.
- Key equivalents taken today: ⌘N, ⇧⌘N, ⇧⌘D, ⌥⌘R, ⌘W, ⇧⌘W, ⌘R, ⌘F, ⌘B, ⇧⌘I, ⌥⌘C, ⇧⌘T, ⇧⌘K, ⌘E, ⌘/, ⌘=, ⌘−, ⌘0, ⌥⌘0, ⇧⌘P, ⌘1–⌘7, ⌘K. System-owned and left alone: ⌘Q, ⌘H, ⌘M, ⌘,, ⌘Z, ⇧⌘Z, ⌘X, ⌘C, ⌘V, ⌘A. **Free and used here: ⌘↩, ⌘O, ⌘T, ⌥⌘T, ⌘I.**
- `.italic` is `key("i", [.command, .shift])` at `:155`. Nothing else uses ⌘I. The only place the old key is written out is the tooltip `"Italic (⌘⇧I)"` at `App/Notes/NotesView.swift:1307`.
- The bus has two consumers. `AppShell.swift:104-107` takes `scope == .shell`. `NotesView.swift:196-199` takes everything else and ends in `default: sendEditorCommand(command)` (`:1681-1710`), which returns at once for a command with no `editorCommand` (`:1713-1716`). So a new scope needs **no change in `NotesView`'s handler**: To-Do commands fall through it harmlessly.
- The palette lists `ShellCommand.allCases.filter { $0.isAvailable(commands) }` (`AppShell.swift:131-133`) and runs a pick with `commands.perform` (`:139`) after setting `isPresented = false` (`CommandPalette.swift:238-248`), i.e. while the palette sheet is still the key window.
- The menu bar is global: a key equivalent fires whichever window is key (vault window, Task window `NotetakerApp.swift:68`, Settings `:83`). `AppShell.closeNote` (`:265-273`) tells the vault window apart by `titleVisibility == .hidden`.
- `TodoView` (`App/Todo/TodoView.swift`): `List(selection: $selectedTaskIds)` in `taskList` (`:396-454`), rows tagged with `task.id`, subtask rows `selectionDisabled`; `batchableTasks` (`:216-218`) is every task the list can show; `completeWithFade` (`:618-630`); `openDetail` (`:610-616`); `Self.todayISO()` / `tomorrowISO()` (`:793`, `:801`); `batch` (`:509-…`) runs writes **one after another** in a single `Task`. `currentView` (`:370-394`) shows `taskList` only for `ViewMode.list`. The view has no key handling today (`grep -n "onKeyPress\|onDeleteCommand\|keyboardShortcut" App/Todo/TodoView.swift` is empty).
- `AppShell.todoTab` (`:363-372`) builds `TodoView(service:extrasStore:quickAddSignal:)` with a trailing `openNote` closure; A4 adds `undoCenter:` after `quickAddSignal:`.
- Mac `toolRow` (`NotesView.swift:1042-1052`) is inside `#if os(macOS)` and is on screen whenever a note is open. The comment at `:1062-1063` ("No `.keyboardShortcut` here: … a second owner would double-fire") is about giving a button the **same** key as its menu item; the alias uses a different key from the menu's.
- `SettingsView.swift:323-331`: the Shortcuts section, rows via `shortcutRow(_ keys:_ what:)` (`:338`).

## Design

### Commands

| case | title | key | available when |
|---|---|---|---|
| `taskComplete` | Complete Task | ⌘↩ | To-Do list showing, ≥ 1 task selected |
| `taskOpen` | Open Task Details | ⌘O | exactly 1 selected |
| `taskDueToday` | Due Today | ⌘T | ≥ 1 selected |
| `taskDueTomorrow` | Due Tomorrow | ⌥⌘T | ≥ 1 selected |
| `taskDelete` | Delete Task | none | ≥ 1 selected |

Why Delete has no menu key: the natural one is ⌘⌫, and in a text field ⌘⌫ is "delete to the start of the line". A menu key equivalent wins over the text field in every window, so with a task selected in the vault window ⌘⌫ would stop working in the Task window's and Settings' fields. ⌫ on the focused list (below) is the delete key; the menu item is there for discovery and for the palette. The four keys that are bound do nothing in a text field, so being taken globally costs nothing.

New scope `todoSelection` ("needs the To-Do list on screen with a selection; `TodoView` performs it").

Bus additions (published by `TodoView`):

```swift
/// Published by `TodoView`: true while the To-Do tab is on screen.
var todoTabVisible = false
/// Tasks selected in the To-Do list that a Task-menu command would act on.
/// 0 in Board / Agenda / Matrix / Logbook and while Quick Add is open.
var todoSelectionCount = 0
```

`isAvailable` gains:

```swift
case .todoSelection:
    guard bus.todoTabVisible else { return false }
    return self == .taskOpen ? bus.todoSelectionCount == 1 : bus.todoSelectionCount > 0
```

Menu: `CommandMenu("Task")` between Note and Go:

```swift
CommandMenu("Task") {
    item(.taskComplete)
    item(.taskOpen)
    Divider()
    item(.taskDueToday)
    item(.taskDueTomorrow)
    Divider()
    item(.taskDelete)
}
```

The titles name the task because the palette shows them without the menu's name. `AppShell.paletteTitle` is not edited.

### `TodoView` as the performer

- New stored property `var commands = ShellCommandBus()` directly under `undoCenter` (so before `openNote`; the default keeps previews and any other caller compiling).
- One computed property is the single definition of "what a command acts on":

```swift
/// The selected tasks a Task-menu command acts on. Empty outside the list
/// view and while Quick Add is up, so the menu disables itself.
private var commandTargets: [TaskRecord] {
    guard viewMode == .list, !showingQuickAdd else { return [] }
    return batchableTasks.filter { selectedTaskIds.contains($0.id) }
}
```

- Publishing, at the end of `body`'s modifier chain:

```swift
.onAppear { publishTaskCommandState() }
.onDisappear {
    commands.publish(\.todoTabVisible, false)
    commands.publish(\.todoSelectionCount, 0)
}
.onChange(of: commandTargets.count) { publishTaskCommandState() }
.onChange(of: commands.requestID) {
    guard commands.todoTabVisible,
          let command = commands.pending, command.scope == .todoSelection else { return }
    performTaskCommand(command)
}
```

  The `todoTabVisible` guard matters on iOS, where `TabView` keeps every tab mounted and the palette can send these commands.

- New private functions at the end of the type:

```swift
private func publishTaskCommandState() {
    commands.publish(\.todoTabVisible, true)
    commands.publish(\.todoSelectionCount, commandTargets.count)
}

private func performTaskCommand(_ command: ShellCommand) {
    #if os(macOS)
        // The menu bar is global. Skip when the Task window or Settings is key;
        // a sheet (the command palette) or the vault window may send.
        if let key = NSApp.keyWindow, !key.isSheet, key.titleVisibility != .hidden {
            return
        }
    #endif
    let targets = commandTargets
    guard !targets.isEmpty else { return }
    switch command {
    case .taskComplete: completeTasks(targets)
    case .taskOpen:
        if targets.count == 1 {
            openDetail(targets[0])
        }
    case .taskDueToday: rescheduleTasks(targets, due: Self.todayISO())
    case .taskDueTomorrow: rescheduleTasks(targets, due: Self.tomorrowISO())
    case .taskDelete: deleteTasks(targets)
    default: break
    }
}

/// Fade all, then write one at a time: two toggles in the same note must
/// not overlap (same rule as `batch`).
private func completeTasks(_ tasks: [TaskRecord]) {
    let pending = tasks.filter { !completingIds.contains($0.id) }
    guard !pending.isEmpty else { return }
    withAnimation(.easeOut(duration: 0.15)) {
        completingIds.formUnion(pending.map(\.id))
    }
    selectedTaskIds.subtract(pending.map(\.id))
    Task {
        try? await Task.sleep(for: .milliseconds(400))
        for task in pending {
            await service.toggle(task)
            completingIds.remove(task.id)
        }
    }
}

private func rescheduleTasks(_ tasks: [TaskRecord], due: String) {
    Task {
        for task in tasks {
            await service.reschedule(task, due: due)
        }
    }
}
```

  `completingIds`, `completeWithFade`, `openDetail`, `todayISO`, `tomorrowISO` and `service.reschedule(_:due:)` are today's names. A2 rewrites the rows but keeps this state; if a name changed on `main`, use the name `main` has and do not reintroduce the old one. Reschedule keeps the selection (the task stays in the list, possibly in another section); complete and delete remove their tasks from it (`deleteTasks` already does, per 04).

### Focus-scoped keys (macOS)

On the `List` in `taskList`, after its existing modifiers:

```swift
#if os(macOS)
    .onKeyPress(.space) { handleListKey(.taskComplete) }
    .onKeyPress(.return) { handleListKey(.taskOpen) }
    .onDeleteCommand { performTaskCommand(.taskDelete) }
#endif
```

```swift
#if os(macOS)
    private func handleListKey(_ command: ShellCommand) -> KeyPress.Result {
        let count = commandTargets.count
        guard command == .taskOpen ? count == 1 : count > 0 else { return .ignored }
        performTaskCommand(command)
        return .handled
    }
#endif
```

These fire only while the list itself has focus, so they never see a key typed in the filter field or in a sheet. Arrow keys, ⇧-arrows and ⌘A are the `List`'s own and are not touched.

Fallback, stated up front because none of this can be run on the build box: if the device check shows Space or Return not arriving (AppKit's table view consuming them first), delete the two `.onKeyPress` lines and `handleListKey`, keep everything else, and note it in the PR. ⌘↩ and ⌘O then remain the way to complete and open. If ⌫ does not arrive through `.onDeleteCommand`, replace it with `.onKeyPress(.delete) { … }` using the same helper with `.taskDelete`.

### Italic

- `shortcut`: `case .italic: return key("i")`.
- `NotesView.swift:1307`: `"Italic (⌘⇧I)"` → `"Italic (⌘I)"`. Do not touch `formatButton` itself (A3 is rewriting its body in parallel).
- Alias in the Mac `toolRow`: add `.background { italicAlias }` to the `HStack`, and beside `toolRow`, inside the same `#if os(macOS)`:

```swift
/// ⇧⌘I, the pre-A6 key for Italic. A menu item has one key equivalent,
/// so the old one lives on an invisible button with a different key.
private var italicAlias: some View {
    Button("Italic") { sendEditorCommand(.italic) }
        .keyboardShortcut("i", modifiers: [.command, .shift])
        .disabled(!ShellCommand.italic.isAvailable(commands))
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
}
```

  Use `.opacity(0)`, not `.hidden()`: a hidden view's shortcut is not registered. Fallback: if ⇧⌘I does nothing on the device, delete `italicAlias` and its `.background`; ⌘I alone is acceptable (decision 8 in `00-overview.md`).

## Step-by-step changes

### `App/Shell/ShellCommands.swift`

1. Add a case line after the `/// Note` group and before `/// Go`: `/// Task` / `case taskComplete, taskOpen, taskDueToday, taskDueTomorrow, taskDelete`.
2. `title`: the five strings from Design.
3. `shortcut`: `.italic` → `key("i")`; add `case .taskComplete: return key(.return)`, `case .taskOpen: return key("o")`, `case .taskDueToday: return key("t")`, `case .taskDueTomorrow: return key("t", [.command, .option])`. No line for `.taskDelete` (falls to `default`).
4. `Scope`: add `case todoSelection` with the doc comment from Design. `scope`: add `case .taskComplete, .taskOpen, .taskDueToday, .taskDueTomorrow, .taskDelete: .todoSelection`.
5. `isAvailable`: add the `.todoSelection` case.
6. `ShellCommandBus`: add the two properties after `inspectorVisible`.
7. `NotetakerCommands.body`: add the Task menu between `CommandMenu("Note")` and `CommandMenu("Go")`.
8. If the type has an `icon` / `symbol` property with an exhaustive `switch` (check; the overflow menu builds from the table), add: `checkmark.circle`, `rectangle.expand.vertical`, `star`, `sunrise`, `trash`.

### `App/Todo/TodoView.swift`

9. `commands` property, `commandTargets`, the four modifiers at the end of `body`, the key handlers on `taskList`'s `List`, and the functions, all as in Design. Nothing else in this file: A3 is editing `filterBar`, `sidebarActionBar`, `actionIcon` and `sidebarLists` at the same time.

### `App/Shell/AppShell.swift`

10. `todoTab`: pass `commands: commands` after `undoCenter: undoCenter`. One argument; no other edit.

### `App/Notes/NotesView.swift`

11. The string at `:1307` and the alias on `toolRow`, as in Design.

### `App/Shell/SettingsView.swift`

12. Shortcuts section, after the `"⌘/"` row:

```swift
shortcutRow("⌘I", "Italic")
shortcutRow("⌘↩", "Complete selected to-do")
shortcutRow("⌘T  ⌥⌘T", "Due today / tomorrow")
shortcutRow("⌘O", "Open to-do details")
shortcutRow("⌫", "Delete selected to-do")
```

## Tests

`ShellCommand` lives in the app target, which has no test target, and this spec adds no package code. Checks are CI (both app builds, `swiftformat --lint`), the greps and the device list. Before opening the PR, check the key table by hand: every `KeyboardShortcut` in `shortcut` must be unique. This one-liner lists duplicates and must print nothing:

```
sed -n '/var shortcut: KeyboardShortcut/,/^    }/p' App/Shell/ShellCommands.swift | grep -o 'key(.*)' | sort | uniq -d
```

## Acceptance criteria

```
gh pr checks                                                               # all three jobs pass
grep -n 'case .italic: return key("i")$' App/Shell/ShellCommands.swift     # one hit
grep -n "taskComplete, taskOpen, taskDueToday, taskDueTomorrow, taskDelete" App/Shell/ShellCommands.swift   # 1 hit, the case line (the scope switch writes `.taskComplete, .taskOpen, …` with dots, so it does not match)
grep -n 'CommandMenu("Task")' App/Shell/ShellCommands.swift                # one hit
grep -n "todoSelectionCount" App/Shell/ShellCommands.swift App/Todo/TodoView.swift | wc -l   # 4 as A6 merged it (the bus property, the scope check, two TodoView publishes); 5 after A7 (a third publish in the count onChange)
grep -n "commands: commands" App/Shell/AppShell.swift | wc -l              # 2 (Notes and To-Do)
grep -n "performTaskCommand" App/Todo/TodoView.swift | wc -l               # 4 (definition, bus, key helper, delete command)
grep -n "service.deleteTask" App/Todo/TodoView.swift | wc -l               # unchanged from main (A6 adds no delete call)
grep -rn "⌘⇧I" App                                                         # no output
grep -n "italicAlias" App/Notes/NotesView.swift | wc -l                    # 2
grep -n "\.delete\b.*command\|key(.delete" App/Shell/ShellCommands.swift   # no output (no ⌘⌫)
```

Device checklist for Robert (Mac):

- [ ] To-Do, list view: click a task, press Space. It fades and completes. Select three with ⇧-click, press ⌘↩: all three complete.
- [ ] Select one task, press Return (or ⌘O): the Task window opens. With two selected, Task ▸ Open Task Details is greyed out.
- [ ] Select two tasks, ⌘T: both move to Today and stay selected. ⌥⌘T: both move to tomorrow.
- [ ] Select one task, press ⌫: it is deleted and the Undo toast appears; Undo brings it back. Select three, ⌫: the confirmation asks first.
- [ ] Click in the filter field and type, using Space, Return, ⌫ and ⌘⌫: they edit the field only; no task changes.
- [ ] Open a task in the Task window, click in its text field, press ⌘⌫: the text is deleted to the start of the line and nothing happens in the main window. Press ⌘T there: nothing happens anywhere.
- [ ] The Task menu sits between Note and Go; its items are grey on the Notes tab, on the To-Do board view, and with nothing selected.
- [ ] ⌘K on the To-Do tab with a task selected: "Complete Task", "Due Today" and the others are listed and work.
- [ ] In a note: ⌘I italicises the selection and Format ▸ Italic shows ⌘I. ⇧⌘I also italicises. Neither fires twice (one pair of asterisks).
- [ ] ⇧⌘T still makes a to-do line in the editor; ⌘T in the editor does nothing.
- [ ] Settings › General › Shortcuts shows the five new rows.

## Non-goals

Keyboard on iPad (the menu bar is macOS-only; the palette gets the commands for free); priority keys, "No Date", or move-to-project commands; a full keyboard model for Board, Agenda, Matrix or Projects; type-to-filter; rebindable shortcuts; ⌘⌫ as a delete key; changing `NotesView`'s command handler; a shortcuts cheat-sheet window (Settings rows only).

## Model

sonnet. The riskiest part is the three focus-scoped keys: whether a SwiftUI `List` on this macOS beta hands Space, Return and ⌫ to `onKeyPress` / `onDeleteCommand` before AppKit's table view takes them cannot be known without running it. Each has a one-line fallback above, and the menu keys do not depend on it.
