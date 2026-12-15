# A4 — Task delete: batch confirmation and Undo that restores the source lines

Branch `ui/a4-task-delete-undo` · commit prefix `UI A4:` · wave 2 (parallel with A2, A5) · depends on A1 · model: sonnet.

## Scope

1. Deleting a task shows an Undo toast (DesignKit `UndoToast`); Undo writes the removed lines back into the note file at their original position.
2. Deleting more than one task asks first.
3. Delete removes the task's nested block (indented subtasks and bullets under it), and Undo restores the whole block.
4. The pure line arithmetic lives in MarkdownKit with tests (Linux CI); the file writes stay in `VaultIndexService`.

## Verified findings (`main` @ `990f0f0`)

- **No confirm, no undo.** `VaultIndexService.deleteTask` (`App/Services/VaultIndexService.swift:657-678`) removes the line and returns nothing. Its only callers are in `TodoView.swift` (`:496` batch, `:767` menu, `:780` swipe); after A1 they all go through `TodoView.deleteTasks(_:)`.
- **How a delete finds its line.** `TaskLineToggler.locate(contents:anchorLine:expectedRawLine:)` (`Packages/MarkdownKit/Sources/MarkdownKit/TaskLineToggler.swift:13-19`, `:37-42`) returns the anchor line if it still equals the indexed `rawLine`, else the **first** line equal to it, else nil. On nil, `deleteTask` reindexes the note and writes nothing (`:665-671`). This drift protection stays.
- **Line model.** `splitLines` (`Packages/MarkdownKit/Sources/MarkdownKit/LineSplitting.swift:7-21`) splits on `\n` only and keeps a trailing `\r` on each line, so `lines.joined(separator: "\n")` is byte-exact; a file ending in a newline has a last element `""`. `TaskLineToggler.removingLine` (`TaskLineToggler.swift:22-27`) removes one element.
- **Delete orphans nested lines today.** Only the task's own line goes; an indented `  - [ ] subtask` or `  - note` under it stays behind with nothing above it. The To-Do list shows subtasks under their parent (`TodoView.swift:416-418`), so after a delete they vanish from the list but remain in the file.
- **What "nested block" already means in this code.** `addSubtask` (`VaultIndexService.swift:859-890`) walks down from the task line while lines are non-blank and more indented than the parent (`:871-881`), counting leading spaces and tabs (`:869`, `:877`). The same definition is used here.
- **Write discipline** every mutation follows (`reschedule` `:597-627`, `rewriteTaskLine` `:630-647`): `await beforeNoteMutation?(noteId)` (the open editor flushes its pending keystrokes — wired in `AppShell.swift:154-157`), read through `store.readString`, coordinated `store.writeString`, `indexer.index(noteId:contents:modifiedAt: nil)`, `knownMTimes[noteId] = nil`, `tasksVersion += 1`, `onNoteMutated?(noteId)` (the open editor reloads — `AppShell.swift:151-153`).
- **Locked notes.** `ExportPolicy.looksLocked(contents)` is how this file refuses to write into ciphertext (`VaultIndexService.swift:1429`).
- **A batch deletes top-down with stale anchors.** `batch` (`TodoView.swift:509-517`) loops in list order. After the first delete in a note, later tasks' `line` values are stale and `locate` falls back to the first identical line — with two identical task lines the wrong one can go.
- **The Notes toasts** are per-view and 6 s (`NotesView.swift:814-841`, `:908-941`); they are not touched here.
- **`ShellCommandBus` is owned by `NotetakerApp`** and passed down because the shell is rebuilt on a vault switch (`NotetakerApp.swift:11-13`, `:54-60`). `UndoCenter` follows the same pattern.

## Design

### Pure half — `Packages/MarkdownKit/Sources/MarkdownKit/TaskLineRemoval.swift`

`import Foundation` only; uses `splitLines` / `strippingCarriageReturn` from `LineSplitting.swift`.

```swift
/// What a removal took out of a note, enough to put it back. Value type, memory only.
public struct RemovedLines: Equatable, Sendable {
    /// The removed lines exactly as they were (a trailing "\r" is kept). First = the task line.
    public let lines: [String]
    /// Index of the first removed line before the removal.
    public let index: Int
    /// The line just above the block; nil when the block started the file.
    public let before: String?
    /// The line just below the block; nil when the block ended the file.
    public let after: String?

    public init(lines: [String], index: Int, before: String?, after: String?)
}

/// Remove a task's lines and put them back. Addresses lines only, like `TaskLineToggler`.
public enum TaskLineRemoval {
    public enum Placement: Equatable, Sendable {
        case original    // same index, both neighbours as they were
        case relocated   // the note changed; placed by its neighbours
        case appended    // neighbours gone; added at the end of the note
    }

    /// The line at `index` plus the lines nested under it: following lines that are not blank
    /// and are indented deeper than it (leading spaces and tabs counted, "\r" ignored).
    public static func blockRange(in lines: [String], at index: Int) -> Range<Int>

    /// nil when `line` is out of range.
    public static func removing(
        _ contents: String, at line: Int, includingNestedBlock: Bool = true
    ) -> (contents: String, removed: RemovedLines)?

    /// Never fails: worst case the lines are appended.
    public static func restoring(
        _ contents: String, removed: RemovedLines
    ) -> (contents: String, placement: Placement)
}
```

`removing`: `var lines = splitLines(contents)`; range = `includingNestedBlock ? blockRange(in: lines, at: line) : line ..< line + 1`; record `before = range.lowerBound > 0 ? lines[range.lowerBound - 1] : nil`, `after = range.upperBound < lines.count ? lines[range.upperBound] : nil`; `lines.removeSubrange(range)`; return `lines.joined(separator: "\n")`.

`restoring` — the drift rules, in order (`lines = splitLines(contents)`, except that an empty `contents` is `[""]` when `before == ""` or `after == ""` and `[]` otherwise — amended after the A4 review, whose fuzz showed `[]` dropped a trailing newline or leading blank line when the delete emptied the note; a position `p` **fits** when `0 <= p <= lines.count`, and (`before == nil` ? `p == 0` : `p > 0 && lines[p - 1] == before`), and (`after == nil` ? `p == lines.count` : `p < lines.count && lines[p] == after`)):

1. `removed.index` fits → insert there → `.original`. (The note is as the delete left it, or changed elsewhere.)
2. Otherwise collect every `p` that fits. If there is at least one, take the one nearest to `removed.index` (ties → the lower) → `.relocated`. (Lines were added or removed above; the neighbours are still adjacent.)
3. Otherwise, if `before` is non-nil, not blank, and occurs exactly once in `lines` → insert right after it → `.relocated`.
4. Otherwise, if `after` is non-nil, not blank, and occurs exactly once → insert right before it → `.relocated`.
5. Otherwise append: if the last element is `""` (the file ends with a newline) insert before that element, else append after the last line → `.appended`.

"Blank" = empty after `strippingCarriageReturn` and trimming whitespace. Blank neighbours are never trusted on their own (rules 3–4), because blank lines repeat. Insert with `lines.insert(contentsOf: removed.lines, at: p)`; return `lines.joined(separator: "\n")`.

Why append rather than fail in rule 5: the receipt is the only copy of the user's line. Losing position is recoverable; losing the line is not.

### File half — `App/Services/VaultIndexService.swift`

Two top-level types at the end of the file (next to `LinkRewriteRow`):

```swift
/// What `deleteTask` removed; hand it to `restoreDeletedTask` to undo. In memory only —
/// the note file is the truth before and after.
struct DeletedTask: Equatable, Sendable {
    let noteId: String
    let title: String
    let removed: RemovedLines
}

enum TaskRestoreResult: Equatable, Sendable {
    case restored(TaskLineRemoval.Placement)
    /// The note is gone, locked, or could not be written. Nothing was changed.
    case failed
}
```

`deleteTask` (`:657-678`) becomes:

```swift
@discardableResult
func deleteTask(_ task: TaskRecord) async -> DeletedTask? {
    guard let root, let indexer else { return nil }
    await beforeNoteMutation?(task.noteId)
    let url = root.appendingPathComponent(task.noteId)
    guard let contents = try? await store.readString(at: url) else { return nil }
    guard let line = TaskLineToggler.locate(
        contents: contents, anchorLine: task.line, expectedRawLine: task.rawLine
    ), let result = TaskLineRemoval.removing(contents, at: line) else {
        try? indexer.index(noteId: task.noteId, contents: contents, modifiedAt: nil)
        tasksVersion += 1
        return nil
    }
    do {
        try await store.writeString(result.contents, to: url)
    } catch {
        return nil
    }
    try? indexer.index(noteId: task.noteId, contents: result.contents, modifiedAt: nil)
    knownMTimes[task.noteId] = nil
    tasksVersion += 1
    onNoteMutated?(task.noteId)
    return DeletedTask(noteId: task.noteId, title: task.text, removed: result.removed)
}
```

(One behaviour fix rides along: a failed write no longer indexes text that is not on disk.)

New, directly below it:

```swift
/// Undo for `deleteTask`: writes the removed lines back into the note (same discipline as
/// every outbound write). The file is read fresh, so edits made since the delete are kept.
func restoreDeletedTask(_ deleted: DeletedTask) async -> TaskRestoreResult {
    guard let root, let indexer else { return .failed }
    await beforeNoteMutation?(deleted.noteId)
    let url = root.appendingPathComponent(deleted.noteId)
    guard let contents = try? await store.readString(at: url),
          !ExportPolicy.looksLocked(contents) else { return .failed }
    let result = TaskLineRemoval.restoring(contents, removed: deleted.removed)
    do {
        try await store.writeString(result.contents, to: url)
    } catch {
        return .failed
    }
    try? indexer.index(noteId: deleted.noteId, contents: result.contents, modifiedAt: nil)
    knownMTimes[deleted.noteId] = nil
    tasksVersion += 1
    onNoteMutated?(deleted.noteId)
    return .restored(result.placement)
}
```

A missing note is `.failed` on purpose: Undo never recreates a file the user trashed in the meantime.

### `UndoCenter` ownership

- `App/NotetakerApp.swift`: `@State private var undoCenter = UndoCenter()` beside `commands` (`:13`); pass `undoCenter: undoCenter` to `AppShell` (`:54-59`). `import DesignKit`.
- `App/Shell/AppShell.swift`: `let undoCenter: UndoCenter` after `commands` (`:19`); `todoTab` (`:363-372`) passes `undoCenter: undoCenter` after `quickAddSignal:`; the `#Preview` (`:518-525`) passes `undoCenter: UndoCenter()`. `import DesignKit`. No other edit in this file.
- `App/Todo/TodoView.swift`: `var undoCenter = UndoCenter()` directly under `quickAddSignal` (`:12`), i.e. before `openNote`, so the trailing-closure call in `AppShell` keeps compiling.

The toast is hosted inside `TodoView` (inside the tab's safe area, so on iPhone it sits above the tab bar). The centre itself is shell-owned so Track B's Today view can host the same one.

### `TodoView` flow

New state under `undoCenter`: `@State private var pendingBatchDelete: [TaskRecord] = []`.

`deleteTasks(_:)` (the A1 seam) and two new private functions right after it:

```swift
/// The one way tasks are deleted from this view (row menu, swipe, batch bar, keyboard).
/// More than one asks first; every delete offers Undo.
private func deleteTasks(_ tasks: [TaskRecord]) {
    guard !tasks.isEmpty else { return }
    if tasks.count > 1 {
        pendingBatchDelete = tasks
    } else {
        performDelete(tasks)
    }
}

private func performDelete(_ tasks: [TaskRecord]) {
    // Bottom-up inside each note, so an earlier delete never shifts a later task's line.
    let ordered = tasks.sorted { ($0.noteId, $0.line) > ($1.noteId, $1.line) }
    selectedTaskIds.subtract(tasks.map(\.id))
    Task {
        var deleted: [DeletedTask] = []
        for task in ordered {
            if let receipt = await service.deleteTask(task) {
                deleted.append(receipt)
            }
        }
        guard !deleted.isEmpty else {
            undoCenter.show(
                "Couldn't delete: the note changed. Try again.",
                systemImage: "exclamationmark.triangle", isError: true
            )
            return
        }
        undoCenter.show(
            Self.deletedMessage(deleted, requested: tasks.count),
            systemImage: "trash", actionTitle: "Undo"
        ) {
            await restoreDeleted(deleted)
        }
    }
}

/// Last deleted, first restored: each receipt's index is valid again once the ones
/// deleted after it are back.
private func restoreDeleted(_ deleted: [DeletedTask]) async {
    var failed: [DeletedTask] = []
    var appended = 0
    for item in deleted.reversed() {
        switch await service.restoreDeletedTask(item) {
        case .restored(.appended): appended += 1
        case .restored: break
        case .failed: failed.append(item)
        }
    }
    if !failed.isEmpty {
        let retry = Array(failed.reversed())
        undoCenter.show(
            Self.restoreFailedMessage(failed.count),
            systemImage: "exclamationmark.triangle", actionTitle: "Try Again", isError: true
        ) {
            await restoreDeleted(retry)
        }
    } else {
        undoCenter.show(
            Self.restoredMessage(deleted, appended: appended), systemImage: "arrow.uturn.backward"
        )
    }
}
```

Copy (three `private static func`s returning `String`):

| situation | text |
|---|---|
| one task deleted | Deleted “<title>” |
| one task with a nested block | Deleted “<title>” and N nested line(s) (N = `removed.lines.count - 1`; "1 nested line") |
| several, all deleted | Deleted N tasks |
| several, some had drifted | Deleted D of N tasks |
| restored, all in place | Restored “<title>” / Restored N tasks |
| restored, some appended | Restored. The note had changed, so the task is at the end of it. / Restored N tasks. K went to the end of their notes because the notes had changed. |
| restore failed | Couldn't restore N task(s): the note is missing or locked. |

An empty title shows as “untitled task”.

Batch bar Delete (`batchBar`, the hunk A1 left): the selection is no longer cleared before the question is answered —

```swift
Button("Delete", systemImage: "trash", role: .destructive) {
    deleteTasks(batchableTasks.filter { selectedTaskIds.contains($0.id) })
}
```

On the detail column in `body`, after the `.toolbar { … }` block that follows `currentView.navigationTitle("To-Do")` (`:114-139`), add:

```swift
.undoToast(undoCenter)
.confirmationDialog(
    "Delete \(pendingBatchDelete.count) tasks?",
    isPresented: Binding(
        get: { !pendingBatchDelete.isEmpty },
        set: {
            if !$0 {
                pendingBatchDelete = []
            }
        }
    ),
    titleVisibility: .visible
) {
    Button("Delete \(pendingBatchDelete.count) Tasks", role: .destructive) {
        let tasks = pendingBatchDelete
        pendingBatchDelete = []
        performDelete(tasks)
    }
    Button("Cancel", role: .cancel) {
        pendingBatchDelete = []
    }
} message: {
    Text("Their lines, and anything nested under them, are removed from your notes. You can undo for a few seconds afterwards.")
}
```

Both are plain SwiftUI presentation modifiers (an overlay and a dialog); neither is toolbar chrome, so the Mac trap does not apply. They sit on the detail column, so they work in List, Board, Agenda and Matrix modes alike.

## Step-by-step changes

1. MarkdownKit: add `TaskLineRemoval.swift` and `Tests/MarkdownKitTests/TaskLineRemovalTests.swift`.
2. `VaultIndexService.swift`: replace `deleteTask` (`:657-678`), add `restoreDeletedTask` below it, add the two types at the end of the file.
3. `NotetakerApp.swift`, `AppShell.swift`: own and pass `UndoCenter` as above.
4. `TodoView.swift`: the property, the state, the three functions, the batch-bar button, the two modifiers. Touch nothing else in this file (A2 and A5 are editing it in parallel): not `row`, `subtaskRow`, `logbook`, `metaLine`, `currentView`, `quickAddSheet`.
5. PROGRESS.md: one row.

## Tests

`Packages/MarkdownKit/Tests/MarkdownKitTests/TaskLineRemovalTests.swift` (Swift Testing). `plan` = `"# Plan\n\n- [ ] a\n- [ ] b\n- [ ] c\n"`; `nested` = `"- [ ] parent\n  - [ ] child\n  - note\n- [ ] next\n"`.

| test | case → expected |
|---|---|
| `removesOneLineAndRecordsNeighbours` | `removing(plan, at: 3)` → contents `"# Plan\n\n- [ ] a\n- [ ] c\n"`; `removed == RemovedLines(lines: ["- [ ] b"], index: 3, before: "- [ ] a", after: "- [ ] c")` |
| `restoresAtOriginalPosition` | restoring that result → `plan`, `.original` |
| `removesNestedBlock` | `removing(nested, at: 0)` → `"- [ ] next\n"`; `removed.lines.count == 3`, `before == nil`, `after == "- [ ] next"`; restoring → `nested`, `.original` |
| `childWithoutDeeperLinesIsOneLine` | `removing(nested, at: 1)` → `"- [ ] parent\n  - note\n- [ ] next\n"` |
| `nestedBlockStopsAtBlankLine` | `"- [ ] parent\n  - [ ] child\n\n  stray\n"`, at 0 → `"\n  stray\n"` |
| `lineOnlyWhenAsked` | `removing(nested, at: 0, includingNestedBlock: false)` → `"  - [ ] child\n  - note\n- [ ] next\n"` |
| `lastLineWithoutTrailingNewline` | `"a\n- [ ] t"`, at 1 → `"a"`, `after == nil`; restoring → `"a\n- [ ] t"`, `.original` |
| `onlyLineInFile` | `"- [ ] t"`, at 0 → `""`; restoring `""` → `"- [ ] t"`, `.original` |
| `carriageReturnsSurvive` | `"a\r\n- [ ] t\r\nb\r\n"`, at 1 → `"a\r\nb\r\n"`, `removed.lines == ["- [ ] t\r"]`; restoring → the original bytes |
| `relocatesWhenLinesWereAddedAbove` | remove `b` from `plan`, prepend `"new\nmore\n"`, restore → `"new\nmore\n# Plan\n\n- [ ] a\n- [ ] b\n- [ ] c\n"`, `.relocated` |
| `relocatesAfterUniqueLineAbove` | remove `b`; note becomes `"intro\n# Plan\n\n- [ ] a\n- [ ] c edited\n"` → `b` lands right after `- [ ] a`, `.relocated` |
| `relocatesBeforeUniqueLineBelow` | remove `b`; note becomes `"# Plan\n\n- [ ] a edited\n- [ ] c\n"` → `b` lands right before `- [ ] c`, `.relocated` |
| `appendsWhenNeighboursAreGone` | remove `b`; note becomes `"totally different\n"` → `"totally different\n- [ ] b\n"`, `.appended`; and `"x"` (no newline) → `"x\n- [ ] b"` |
| `blankNeighboursAreNotTrusted` | `"- [ ] a\n\n- [ ] b\n\n- [ ] c\n"`, remove at 2 (`before == ""`, `after == ""`); note becomes `"x\n\ny\n\nz\n"` → `"x\n\ny\n\nz\n- [ ] b\n"`, `.appended` |
| `batchRoundTrip` | from `plan`: remove at 4 (`c`), then at 2 (`a`) of the result; restore the second receipt, then the first → `plan`, both `.original` |
| `outOfRangeIsNil` | `removing(plan, at: 99)` and `at: -1` → nil |

No app-level test exists for `VaultIndexService`; its two functions are the write discipline copied from `rewriteTaskLine` around these pure calls.

## Acceptance criteria

```
gh pr checks                                                     # all three jobs pass (linux-packages runs TaskLineRemovalTests)
grep -c "@Test" Packages/MarkdownKit/Tests/MarkdownKitTests/TaskLineRemovalTests.swift   # 18 (16 + the two empty-note round trips)
grep -n "^import" Packages/MarkdownKit/Sources/MarkdownKit/TaskLineRemoval.swift         # only: import Foundation
grep -n "func deleteTask\|func restoreDeletedTask" App/Services/VaultIndexService.swift   # one line each
grep -n "service.deleteTask" App/Todo/TodoView.swift             # exactly one hit, inside performDelete
grep -n "confirmationDialog\|undoToast" App/Todo/TodoView.swift  # one hit each
grep -rn "removingLine" App                                      # only moveTask (VaultIndexService) still uses it
grep -rn "rescan()\|reindexFromDisk()" App/Todo                  # no output
```

Device checklist for Robert (use a scratch note `_a4-scratch.md` at the vault root; trash it afterwards):

- [ ] Put five tasks in the scratch note, one with two indented subtasks. Delete a middle one from the To-Do list (swipe on iPhone, context menu on the Mac): toast "Deleted “…”" with Undo. Open the note: the line is gone. Undo: the line is back in the same place, byte for byte (`git diff`-style check: compare with a copy made before).
- [ ] Delete the task with subtasks: toast says "and 2 nested lines"; the note lost all three lines; Undo restores all three in place.
- [ ] Delete, then add a line at the top of the note in the editor within 6 s, then Undo: the task returns between its old neighbours.
- [ ] Delete, then replace the note's whole text, then Undo: the task is appended at the end and the toast says so.
- [ ] Delete, trash the note, Undo: "Couldn't restore…"; nothing is recreated.
- [ ] Select three tasks (two in the same note) › Delete: the dialog asks "Delete 3 tasks?"; Cancel keeps the selection and deletes nothing; Delete removes them and one Undo restores all three in place.
- [ ] Delete while the note is open in the editor on the Mac: the editor shows the line vanish and, on Undo, return; typing done just before the delete is not lost.
- [ ] Delete from Board and Matrix (context menu): same toast, same Undo.
- [ ] The toast leaves after about 6 s; with VoiceOver on it is announced and stays about 20 s.
- [ ] Mac: no black or translucent strip appears over the To-Do list while the toast is up.

## Non-goals

Edit ▸ Undo (⌘Z) for task deletes (the toast is the undo; the editor's own undo history is separate, PROGRESS row 245); undo for complete / reschedule / move; moving the Notes trash and rename toasts onto `UndoCenter` (follow-up); deleting from the widget or from Meetings/Projects rows (they have no delete action today); a persistent "recently deleted tasks" store (would be state outside the files).

## Model

sonnet. The riskiest part is `restoring`'s rule order and the trailing-`""` handling: an off-by-one there writes a user's task to the wrong line of a note. Implement the rules exactly as numbered and make every row of the test table pass on `linux-packages` before touching the app half.
