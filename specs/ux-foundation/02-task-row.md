# A2 — `DueDateText` and the one `TaskRow`

Branch `ui/a2-task-row` · commit prefix `UI A2:` · wave 2 (parallel with A4, A5) · depends on A1 · model: sonnet.

## Scope

1. `TaskEngine.DueDateText`: pure, Foundation-only human labels for ISO day strings, with table tests that also run on Linux.
2. `App/Todo/Components/TaskRow.swift` (+ `DueDateLabel.swift`): one task row with five styles, one context menu, one accessibility element.
3. Migrate all 11 task-row sites to it and delete `TaskCard` and `AgendaRow`. Raw ISO dates disappear from every task surface.

## Verified findings (`main` @ `990f0f0`)

Eleven places build a task row by hand (the roadmap says "~9"; the audit missed the project board card and the detail window's subtasks):

| # | site | what it has today | what it lacks |
|---|---|---|---|
| 1 | `TodoView.row` `TodoView.swift:690-791` | complete button with fade (`:705-715`), selection mode (`:694-704`), text opens details by `.onTapGesture` (`:725`), meta line (`:810-830`), context menu (`:743-769`), swipes (`:770-790`) | button semantics on the text; task name in the a11y label (`:713` is just "Complete task") |
| 2 | `TodoView.subtaskRow` `:663-684` | bare `circle` button, `.onTapGesture` text (`:679`) | label, menu |
| 3 | `TodoView.logbook` rows `:530-548` | reopen button, struck text, note name in `.tertiary` | label, open-in-note |
| 4 | `MeetingsView.taskRow` `MeetingsView.swift:330-385` | accent circle, `.onTapGesture` text (`:342`), raw `Text(due)` (`:351`), open-in-note icon, "Mark as…" menu | labels, chips, reschedule |
| 5 | Meetings "Discussed" rows `:275-296` | reopen, struck text, open-in-note icon | labels |
| 6 | `ProjectsView.taskList` rows `ProjectsView.swift:315-353` | accent circle, `.onTapGesture` text (`:328`), link icon, raw `Text(due)` (`:338`), "Blocked By" menu | labels, reschedule |
| 7 | `TagsView` To-Dos `TagsView.swift:457-476` | accent circle, `.onTapGesture` text (`:471`), raw `Text(due)` (`:474`) | labels, menu |
| 8 | `TaskCard` `TaskAlternateViews.swift:181-214` (Board `:50`, Matrix `:168`) | unlabelled circle, raw `Text(due)` (`:198`), chips | **cannot open details**, no menu; Board reschedules by drag only |
| 9 | `AgendaRow` `TaskAlternateViews.swift:216-233` (Agenda `:102`) | unlabelled circle, text, priority chip | cannot open details, no menu, no date |
| 10 | `ProjectBoardView.card` `ProjectBoardView.swift:71-110` | tinted circle, "P n" text red when ≤ 2 (`:88-92`), raw `Label(due)` (`:94`) | cannot open details, no menu |
| 11 | `TaskDetailView` subtasks `TaskDetailView.swift:229-247` | accent circle, text | label |

Not task rows, left alone: `MeetingRunView`'s rows (`MeetingsView.swift:407-426`) toggle a local "covered" set, not the task (A3 labels the button); the widget's rows (`Widgets/TodayTasksWidget.swift:75-82`) are in another target that cannot see `TaskRow` or IndexKit.

Other findings:

- Raw ISO is also shown in section headers: Logbook `Section(day)` (`TodoView.swift:527`), Agenda `Section(date)` (`TaskAlternateViews.swift:100`), Meetings history `Text(group.day)` (`MeetingsView.swift:271`), project Start/Due (`ProjectsView.swift:266-267`), milestones (`ProjectsView.swift:282-284`), and the start date as `"from \(start)"` (`TodoView.swift:815-816`).
- `TaskRecord` (`Packages/IndexKit/Sources/IndexKit/Records.swift:52-105`) carries everything a row needs: `text`, `checked`, `dueDate`, `startDate` (both ISO `yyyy-MM-dd`), `priority`, `assignee`, `kind`, `dependsOn`, `completedDay`, `noteId`, `line`.
- `SmartBuckets.isoDay(offsetFromToday:today:calendar:)` exists (`Packages/TaskEngine/Sources/TaskEngine/SmartBuckets.swift:43-50`) — use it for "Today"/"Tomorrow" in the row menu; do not add another ISO formatter.
- Detail opening is the same three lines in four views (`TodoView.swift:610-616`, `ProjectsView.swift:245-251`, `TagsView.swift:541-547`, inline at `MeetingsView.swift:343-347`): a window on the Mac (`openWindow(id: "task-detail", value: task.id)`), a sheet on iOS. It stays with each view (the sheet state is theirs); `TaskRow` only calls an `open` closure.
- TaskEngine tests use Swift Testing with an injected UTC Gregorian calendar and a fixed `now` (`SmartBucketTests.swift:5-17`). `linux-packages` runs them on `swift:6.4-noble`.
- After A1, `TodoView.deleteTasks(_:)` is the only delete path; A4 changes its body in parallel. This spec must keep calling it and must not touch its body or `batchBar`.

## Design

### `TaskEngine.DueDateText` (`Packages/TaskEngine/Sources/TaskEngine/DueDateText.swift`)

`import Foundation` only. No statics that hold formatters (nothing to make `Sendable`); create a `DateFormatter` only on the branches that need one.

```swift
/// Human labels for the ISO `yyyy-MM-dd` days the index stores. Pure and deterministic:
/// `now`, `calendar` and `locale` are injected. Relative words are English (the app is not
/// localised); weekday and month names follow `locale`.
public enum DueDateText {
    public enum Role: Sendable { case due, start }
    public enum Tone: Sendable, Equatable { case overdue, today, neutral }

    public struct Label: Equatable, Sendable {
        public let text: String
        public let tone: Tone
        /// Whole days from today's start to the date's start (negative = past).
        public let dayOffset: Int
    }

    /// nil when `iso` is not a real `yyyy-MM-dd` day (the caller shows the raw string).
    public static func label(
        iso: String, role: Role = .due,
        now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current
    ) -> Label?

    /// A full sentence for VoiceOver: "Due Wednesday, December 16", "3 days overdue".
    public static func spoken(
        iso: String, role: Role = .due,
        now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current
    ) -> String?

    /// A section heading for a day: "Today", "Yesterday", "Tomorrow", "Wed, Dec 16", "Nov 30, 2025".
    public static func dayHeading(
        iso: String, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current
    ) -> String?

    public static func dayOffset(iso: String, now: Date = Date(), calendar: Calendar = .current) -> Int?
}
```

**Parsing** (private): split on `-`; require exactly three parts of lengths 4-2-2, all ASCII digits; build the date with a Gregorian calendar in `calendar.timeZone` from `DateComponents(year:month:day:)`; reject it unless the components read back equal (so `2026-02-31` is nil). No `DateFormatter` for parsing.

**Offset**: `calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day`.

**Formatting** (private): one helper `formatted(_ date: Date, template: String, calendar:, locale:) -> String` that builds a `DateFormatter`, sets `calendar`, `timeZone = calendar.timeZone`, `locale`, then `setLocalizedDateFormatFromTemplate(template)`. "Same year" means `calendar.component(.year, …)` of the date equals that of `now`.

`label` — role `.due`:

| day offset | text | tone |
|---|---|---|
| ≤ −2 | "N days overdue" (N = −offset) | overdue |
| −1 | "Yesterday" | overdue |
| 0 | "Today" | today |
| 1 | "Tomorrow" | neutral |
| 2 … 6 | weekday, template `EEE` → "Wed" | neutral |
| ≥ 7, same year | template `MMMd` → "Dec 21" | neutral |
| ≥ 7, other year | template `yMMMd` → "Jan 5, 2027" | neutral |

`label` — role `.start` (the `~date` token; a start date is never "overdue", tone is always `.neutral` except today):

| day offset | text | tone |
|---|---|---|
| ≤ −2, same year | "Started " + `MMMd` → "Started Dec 11" | neutral |
| ≤ −2, other year | "Started " + `yMMMd` → "Started Nov 30, 2025" | neutral |
| −1 | "Started yesterday" | neutral |
| 0 | "Starts today" | today |
| 1 | "Starts tomorrow" | neutral |
| 2 … 6 | "Starts " + `EEE` → "Starts Wed" | neutral |
| ≥ 7 | "Starts " + `MMMd` / `yMMMd` | neutral |

`spoken`: due — "N days overdue" (N ≥ 2), "1 day overdue", "Due today", "Due tomorrow", otherwise "Due " + template `EEEEMMMMd` (same year, "Due Wednesday, December 16") or `yMMMMd` ("Due January 5, 2027"). Start — the `.start` table's wording with the same long templates ("Starts Wednesday, December 16", "Started December 11").

`dayHeading`: −1 "Yesterday", 0 "Today", 1 "Tomorrow"; otherwise `EEEMMMd` in the same year ("Wed, Dec 16"), `yMMMd` in another ("Nov 30, 2025").

A due value that is not a plain day (Track C1 will add a time of day) returns nil and is shown raw; C1 extends this type then.

### `DueDateLabel` (`App/Todo/Components/DueDateLabel.swift`)

```swift
struct DueDateLabel: View {
    let iso: String
    var role: DueDateText.Role = .due
    var showsIcon = true

    var body: some View {
        let label = DueDateText.label(iso: iso, role: role)
        let text = label?.text ?? iso
        Group {
            if showsIcon {
                Label(text, systemImage: role == .due ? "calendar" : "hourglass")
            } else {
                Text(text)
            }
        }
        .foregroundStyle(label?.tone == .overdue ? DS.Colors.dangerText : Color.secondary)
        .help(iso)
    }
}
```

Overdue is carried by the words, not only the colour.

### `TaskRow` (`App/Todo/Components/TaskRow.swift`)

Imports: `DesignKit`, `IndexKit`, `SwiftUI`, `TaskEngine`. Not generic (nested types of a generic view are awkward to name at call sites); the per-view menu items come in as `AnyView`.

```swift
struct TaskRow: View {
    enum Style {
        case list       // To-Do master list: large circle, title + meta line, swipes
        case compact    // one line: circle, title, trailing chips/date (Meetings, Projects, Tags, Agenda)
        case subtask    // one line, callout, secondary
        case card       // Board / Matrix / project board: title + meta in a rounded card
        case completed  // Logbook / Discussed: struck title, trailing note name
    }

    /// What the row can do. A nil action hides its control, menu item and VoiceOver action.
    struct Actions {
        var toggle: (TaskRecord) -> Void                  // complete or reopen
        var open: ((TaskRecord) -> Void)?                 // task details
        var openInNote: ((TaskRecord) -> Void)?
        var reschedule: ((TaskRecord, String?) -> Void)?  // ISO day, nil clears the due date
        var delete: ((TaskRecord) -> Void)?
        var select: ((TaskRecord) -> Void)?               // selection mode only
    }

    let task: TaskRecord
    var style: Style = .compact
    var labels: [String] = []
    var progress: (done: Int, total: Int)?
    var noteName: String?
    /// Circle tint; nil = the priority's colour.
    var tint: Color?
    var isCompleting = false
    /// non-nil = selection mode; the circle becomes a selection mark.
    var isSelected: Bool?
    var usesCompactFont = false
    var showsMeta = true
    var verticalPadding: CGFloat = 0
    var showsOpenInNoteButton = false
    var menuExtras: AnyView?
    let actions: Actions

    var body: some View
}
```

Callers use the memberwise initialiser with labelled arguments **in this declaration order** (`task`, then any of the optional ones, then `actions` last). Do not write `= nil` on the optionals (SwiftFormat).

**Anatomy** (one `HStack(alignment: .firstTextBaseline, spacing: 8)`; 10 for `.list`):

1. **Leading control** — an `IconButton` from DesignKit:
   - selection mode (`isSelected != nil`): title "Select" / "Deselect", symbol `isSelected == true ? "checkmark.circle.fill" : "circle"`, tint `isSelected == true ? Color.accentColor : Color.secondary`, action `actions.select?(task)`.
   - otherwise: title `task.checked ? "Reopen" : "Complete"`, symbol `task.checked || isCompleting ? "checkmark.circle.fill" : "circle"`, tint: `.completed` → `DS.Hue.green.fill`; checked or completing → `Color.secondary`; else `tint ?? DS.Palette.priority(task.priority).fill`. Action `actions.toggle(task)`. `.disabled(isCompleting)`.
   - size `.large` for `.list`, `.regular` otherwise.
2. **Main area** — the title (and, for `.list` and `.card`, the meta line under it in a `VStack(alignment: .leading, spacing: 3)`). When there is a primary action: for `.subtask` and `.completed` it is wrapped in DesignKit's `RowButton(action: primary) { … }`; for `.list`, `.card` and `.compact` only the title is a plain `Button(action: primary)` and the meta line and blank area are not, so Mac `List` click-select / ⌘-click and Board/Agenda drags keep working (amended after critic rounds 1–2; a whole-width button took them over). When there is none (`open == nil` and not selecting) it is the plain content. `primary` = selection mode ? `actions.select?(task)` : `actions.open?(task)`.
   - title: `Text(task.text.isEmpty ? "(untitled task)" : task.text)`; `.italic(task.text.isEmpty)`; `.strikethrough(task.checked || isCompleting)`; colour `.tertiary` when empty, `.secondary` when checked or `.subtask`/`.completed`, else `.primary`; font: `.list` → `usesCompactFont ? DS.Typography.rowTitleCompact : DS.Typography.rowTitle`; `.compact`, `.completed` → `DS.Typography.rowTitle`; `.subtask`, `.card` → `DS.Typography.rowTitleCompact`; `.lineLimit(3)` for `.card`.
   - meta line (`.list` when `showsMeta`; `.card` always), `HStack(spacing: 8)`, `.font(DS.Typography.rowMeta)`, `.foregroundStyle(.secondary)`: `DueDateLabel(iso:)` when `dueDate != nil` (and the task is not checked); `DueDateLabel(iso:, role: .start)` when `startDate != nil`; `PriorityChip(priority:)`; `LabelChips(labels:)`; `MeetingChip(assignee:, kind:)`; progress `Label("\(done)/\(total)", systemImage: "checklist")` (green via `DS.Colors.successText` when complete); a `link` symbol (`.accessibilityHidden(true)`) when `dependsOn != nil`; `Text(noteName).lineLimit(1)`.
3. **Trailing** (`.compact` and `.completed` only, after a `Spacer(minLength: 0)`):
   - `.compact`: the `link` symbol when `dependsOn != nil`; `PriorityChip`; `DueDateLabel(iso:, showsIcon: false)` in `DS.Typography.rowMeta` when due and not checked.
   - `.completed`: `Text(noteName)` in `DS.Typography.rowMeta`, `.secondary` (was `.tertiary`).
   - both: when `showsOpenInNoteButton` and `actions.openInNote != nil`, `IconButton("Open in Note", systemImage: "arrow.up.right.square") { … }`.

**Container modifiers**, in this order:

- `.padding(.vertical, verticalPadding)`; `.card` adds `.padding(8)`, `.frame(maxWidth: .infinity, alignment: .leading)`, `.background(.background, in: RoundedRectangle(cornerRadius: DS.Radius.card))`, `.overlay(RoundedRectangle(cornerRadius: DS.Radius.card).strokeBorder(.quaternary))`.
- `.opacity(isCompleting ? 0.45 : 1)`.
- `.contextMenu { menu }` — shared by every style:
  1. "Open Details" (`rectangle.expand.vertical`) if `open`
  2. "Open in Note" (`arrow.up.right.square`) if `openInNote`
  3. `menuExtras` if any
  4. `Menu("Reschedule")` with "Today", "Tomorrow", "No Date" if `reschedule` and the task is not checked — ISO days from `SmartBuckets.isoDay(offsetFromToday: 0 | 1)`. This is the non-drag way to move a Board or Agenda card.
  5. "Reopen" if checked (calls `toggle`)
  6. "Delete Task" (`trash`, `role: .destructive`) if `delete`
- Swipes, `.list` only (put the `if style == .list` **inside** each builder so the modifiers are unconditional): leading, full swipe — "Complete" (`checkmark.circle.fill`, tint `DS.Hue.green.fill`) → `toggle`; trailing — "Delete" (destructive) if `delete`, then "Tomorrow" (`moon.zzz`, tint `DS.Hue.orange.fill`) if `reschedule`.
- Accessibility — one element per row:

  ```swift
  .accessibilityElement(children: .ignore)
  .accessibilityLabel(spokenLabel)
  .accessibilityAddTraits(accessibilityTraits)
  .accessibilityAction { defaultAction() }
  .accessibilityActions { namedActions }
  ```

  `spokenLabel`: the title, then (each only when present) "completed", `DueDateText.spoken(iso: due)`, `DueDateText.spoken(iso: start, role: .start)`, "priority N", "for @assignee", the `?kind` word, "D of T subtasks done", "in <noteName>", joined with ", ". `accessibilityTraits`: `.isButton`, plus `.isSelected` when `isSelected == true`. `defaultAction`: selection mode → `select`; else `open` if present, else `toggle`. `namedActions` (plain `Button`s, each only when its action exists): "Complete" / "Reopen", "Due Tomorrow", "Open in Note", "Delete".

`.tag`, `.listRowBackground`, `.draggable`, `.selectionDisabled` and indentation stay at the call sites.

### Site mapping

| # | site | style | options | actions |
|---|---|---|---|---|
| 1 | To-Do list | `.list` | `labels`, `progress`, `noteName`, `isCompleting`, `isSelected: selectionMode ? selected : nil`, `usesCompactFont: density == .compact`, `showsMeta: density.showsMetaLine`, `verticalPadding: density.rowPadding`, `menuExtras:` Move to Project | toggle = `completeWithFade`, open, openInNote, reschedule, delete = `deleteTasks([$0])`, select = `toggleSelection($0.id)` |
| 2 | To-Do subtask | `.subtask` | — | toggle, open |
| 3 | Logbook | `.completed` | `noteName` | toggle (reopen), openInNote |
| 4 | Meetings | `.compact` | `tint: DS.Palette.kind(task.kind).fill`, `showsOpenInNoteButton: true`, `menuExtras:` Mark as Task / Waiting / to Discuss | toggle, open, openInNote, reschedule |
| 5 | Meetings Discussed | `.completed` | `showsOpenInNoteButton: true` | toggle, openInNote |
| 6 | Project tasks | `.compact` | `menuExtras:` Blocked By | toggle, open, reschedule |
| 7 | Tag To-Dos | `.compact` | — | toggle, open |
| 8 | Board, Matrix | `.card` | `progress` (Board) | the shared `alternateViewActions` (below) |
| 9 | Agenda | `.compact` | — | the shared `alternateViewActions` |
| 10 | Project board | `.card` | — | toggle, open |
| 11 | Detail subtasks | `.subtask` | — | toggle |

Visible changes that follow from one rule set (intended): the circle is priority-coloured everywhere (Projects, Tags and detail subtasks used the accent colour; the project board used the column tint); Meetings rows are tinted by the `?kind` hue (discuss teal, delegated indigo, waiting orange, follow-up blue, later gray/green) instead of accent/blue/orange/blue/secondary, which now matches the chips; "Snooze to Tomorrow" becomes Reschedule ▸ Tomorrow; compact rows gain a priority chip.

## Step-by-step changes

1. **TaskEngine**: add `DueDateText.swift` and `Tests/TaskEngineTests/DueDateTextTests.swift`.
2. **`App/Todo/Components/`**: add `TaskRow.swift` and `DueDateLabel.swift` (directory sources: no `project.yml` edit).
3. **`TodoView.swift`**:
   - `row(_:)` (`:690-791`): replace the body with a `TaskRow(…)` per the table, followed by `.listRowBackground(selectionMode && selected ? DS.Colors.selectedFill : Color.clear)`. Extract the existing "Move to Project" `Menu` (`:753-766`) unchanged into `@ViewBuilder private func moveToProjectMenu(_ task: TaskRecord) -> some View` and pass `menuExtras: AnyView(moveToProjectMenu(task))`.
   - `subtaskRow(_:)` (`:663-684`): `TaskRow(task: subtask, style: .subtask, actions: …).padding(.leading, 34).selectionDisabled(true)`.
   - `logbook` (`:521-559`): the inner `HStack` (`:531-548`) becomes a `.completed` `TaskRow`; `Section(day)` (`:527`) becomes `Section(DueDateText.dayHeading(iso: day) ?? day)`.
   - delete `metaLine(_:)` (`:810-830`), `displayText(_:)` (`:686-688`) and `Density.textFont` (`:52-54`) once nothing uses them. Keep `noteName(_:)`, `todayISO`, `tomorrowISO` (`ProjectsView.swift:207` uses `todayISO`).
   - `currentView` (`:370-394`): add

     ```swift
     private var alternateViewActions: TaskRow.Actions {
         TaskRow.Actions(
             toggle: { task in Task { await service.toggle(task) } },
             open: { openDetail($0) },
             openInNote: { openNote($0.noteId, $0.line) },
             reschedule: { task, due in Task { await service.reschedule(task, due: due) } },
             delete: { deleteTasks([$0]) }
         )
     }
     ```

     and pass it: `TaskBoardView(grouped: grouped, subtaskProgress: subtaskProgress, actions: alternateViewActions)`, `TaskAgendaView(tasks: allFilteredTasks, actions: alternateViewActions)`, `TaskMatrixView(tasks: allFilteredTasks, actions: alternateViewActions)`.
   - Do **not** edit `deleteTasks`, `batchBar`, `batch`, `quickAddSheet`, the stored-property block or `taskList`'s modifiers (A4/A5 own them in this wave).
4. **`TaskAlternateViews.swift`**: `TaskBoardView`, `TaskAgendaView`, `TaskMatrixView` each replace `onComplete` / `onReschedule` with `let actions: TaskRow.Actions`; the drop handlers call `actions.reschedule?(task, due)`. Rows become `TaskRow(task: task, style: .card, progress: subtaskProgress[task.id], actions: actions)` (Board), `.card` without progress (Matrix), `.compact` (Agenda); keep `.draggable(task.id)`. Agenda `Section(date)` (`:100`) → `Section(DueDateText.dayHeading(iso: date) ?? date)` — the `"No date"` key and the drop logic at `:108` stay as they are. Delete `TaskCard` and `AgendaRow`. Corner radii `10` → `DS.Radius.panel`.
5. **`MeetingsView.swift`**: `taskRow(_:accent:)` (`:330-385`) becomes `taskRow(_ task: TaskRecord)` returning the `.compact` row; move its three "Mark as…" buttons unchanged into `@ViewBuilder private func kindMenu(_ task: TaskRecord) -> some View`. The five call sites (`:221`, `:230`, `:239`, `:248`, `:258`) drop `accent:`. Add `private func openDetail(_ task: TaskRecord)` (copy `ProjectsView.swift:245-251`). The Discussed rows (`:275-296`) become `.completed` rows and `Text(group.day)` (`:271`) shows `DueDateText.dayHeading(iso: group.day) ?? group.day`.
6. **`ProjectsView.swift`**: rows (`:315-353`) → `.compact` `TaskRow`; the "Blocked By" `Menu` (`:344-352`) moves unchanged into `menuExtras`. `:266-267` show `DueDateText.dayHeading(iso:) ?? raw` (keep "—" for nil). Milestone due (`:282-284`) → `DueDateLabel(iso: due, showsIcon: false)`. Pass `onOpen: { openDetail($0) }` to `ProjectBoardView` (`:157`).
7. **`ProjectBoardView.swift`**: add `var onOpen: (TaskRecord) -> Void = { _ in }` after `tasks`; `card(_:tint:)` (`:71-110`) is replaced by a `.card` `TaskRow` (toggle through `service.toggle`, open through `onOpen`); drop the `tint` argument at `:52`.
8. **`TagsView.swift`** (`:457-476`): `.compact` `TaskRow` with toggle and `open: { openTaskDetail($0) }`.
9. **`TaskDetailView.swift`** (`:229-247`): `.subtask` `TaskRow` with toggle only, keeping `.padding(.leading, 4)`.
10. **PROGRESS.md**: one row.

## Tests

`Packages/TaskEngine/Tests/TaskEngineTests/DueDateTextTests.swift` (Swift Testing; `import Foundation`, `@testable import TaskEngine`, `import Testing`). Fixtures: a Gregorian calendar in UTC; `now` = 2026-12-14 12:00 UTC (a Monday); `Locale(identifier: "en_US")` unless stated.

| test | input → expected |
|---|---|
| `dueOverdue` | `2026-12-11` → text "3 days overdue", tone `.overdue`, offset −3; `2025-11-30` → "379 days overdue" |
| `dueYesterday` | `2026-12-13` → "Yesterday", `.overdue`, −1 |
| `dueToday` | `2026-12-14` → "Today", `.today`, 0 |
| `dueTomorrow` | `2026-12-15` → "Tomorrow", `.neutral`, 1 |
| `dueWeekdayWithinSixDays` | `2026-12-16` → "Wed"; `2026-12-20` → "Sun" |
| `dueSameYear` | `2026-12-21` → "Dec 21"; `2026-12-31` → "Dec 31" |
| `dueOtherYear` | `2027-01-05` → "Jan 5, 2027" |
| `startFuture` | role `.start`: `2026-12-16` → "Starts Wed"; `2026-12-21` → "Starts Dec 21"; `2027-01-05` → "Starts Jan 5, 2027"; all `.neutral` |
| `startTodayTomorrow` | `2026-12-14` → "Starts today", `.today`; `2026-12-15` → "Starts tomorrow" |
| `startPastIsNeverOverdue` | `2026-12-13` → "Started yesterday"; `2026-12-11` → "Started Dec 11"; `2025-11-30` → "Started Nov 30, 2025"; tone `.neutral` in all three |
| `localeOrdersTheDate` | `Locale(identifier: "en_GB")`: `2026-12-21` → "21 Dec"; `2027-01-05` → "5 Jan 2027" |
| `invalidInputIsNil` | `""`, `"tomorrow"`, `"2026-13-01"`, `"2026-02-31"`, `"2026-12-14T09:30"`, `"26-12-14"` → `label` is nil |
| `timeZoneDecidesToday` | calendar in `America/Chicago`, `now` = 2026-12-15T05:30:00Z (23:30 on the 14th there): `2026-12-14` → "Today"; the UTC calendar with the same `now` → "Yesterday" |
| `daylightSavingDoesNotShiftDays` | calendar in `America/Chicago`, `now` = 2026-03-07T18:00:00Z: `2026-03-09` → offset 2, text "Mon" |
| `spokenForms` | `2026-12-11` → "3 days overdue"; `2026-12-13` → "1 day overdue"; `2026-12-14` → "Due today"; `2026-12-16` → "Due Wednesday, December 16"; `2027-01-05` → "Due January 5, 2027"; role `.start`, `2026-12-16` → "Starts Wednesday, December 16" |
| `dayHeadings` | `2026-12-13` → "Yesterday"; `2026-12-14` → "Today"; `2026-12-15` → "Tomorrow"; `2026-12-16` → "Wed, Dec 16"; `2025-11-30` → "Nov 30, 2025"; `"Unknown"` → nil |

Do not assert `en_GB` output for the `EEEMMMd` template (its punctuation differs between ICU versions on macOS and Linux). `TaskRow` has no package test (it is in the app target); its checks are the greps and the device list.

## Acceptance criteria

```
gh pr checks                                                    # all three jobs pass (linux-packages runs DueDateTextTests)
grep -rn "struct TaskCard\|struct AgendaRow" App                # no output
grep -rn "TaskRow(" App --include=*.swift | grep -v Components | wc -l    # >= 11
grep -rn "Text(due)\|Label(due,\|Text(group.day)\|\"from \\\\(start)\"" App   # no output
grep -rn "onTapGesture" App/Todo/MeetingsView.swift App/Projects App/Todo/TaskAlternateViews.swift App/Todo/TaskDetailView.swift   # no output
grep -n  "onTapGesture" App/Todo/TodoView.swift | wc -l         # 3 at A2 (the two macOS sidebar rows and a doc comment near the top); 1 after A3 converts the rows
grep -n  "onTapGesture" App/Notes/TagsView.swift | wc -l        # 2 (project and note rows; A3)
grep -rn "func metaLine\|func displayText" App/Todo/TodoView.swift       # no output
grep -n  "^import" Packages/TaskEngine/Sources/TaskEngine/DueDateText.swift    # only: import Foundation
grep -c  "@Test" Packages/TaskEngine/Tests/TaskEngineTests/DueDateTextTests.swift   # 16
grep -n  "service.deleteTask" App/Todo/TodoView.swift           # still only inside deleteTasks
```

Device checklist for Robert (Mac, then iPhone):

- [ ] To-Do list: rows look as before apart from dates ("Today", "Tomorrow", "Fri", "Dec 22", red "3 days overdue", "Starts Fri"); density Compact / Comfortable / Relaxed still change padding, font and the meta line.
- [ ] Click a task's text → details (Mac window, iPhone sheet). Click the circle → strike, fade, gone. Select mode: circles become selection marks, clicking text toggles selection, the batch bar still works.
- [ ] Mac: clicking the empty part of a row still selects it; ⌘-click multi-selects.
- [ ] iPhone: swipe right completes; swipe left shows Tomorrow and Delete.
- [ ] Context menu on a list row: Open Details, Open in Note, Move to Project, Reschedule ▸ Today / Tomorrow / No Date, Delete Task.
- [ ] Board, Matrix, Agenda: tapping a card's title opens details (the rest of the card starts drags); a drag that starts on the title text also works on the Mac; long titles in Meetings, Projects, Tags and Agenda use the full width before the trailing chips; the iPhone title target is comfortable; the context menu reschedules without dragging; dragging a Board card still works; Agenda headings read "Today", "Tomorrow", "Wed, Dec 16", "No date".
- [ ] Logbook headings read "Today", "Yesterday", "Fri, Dec 11"; reopening works.
- [ ] Meetings: rows open details, show a friendly date, keep the Mark as… menu; Discussed rows reopen and open the note.
- [ ] Projects: task rows, Blocked By menu, project board cards open details; Start/Due and milestone dates are friendly.
- [ ] Tags detail and the task detail's subtasks: complete and reopen work.
- [ ] VoiceOver: a row is one element ("Email dean, due tomorrow, priority 1, in Inbox"); the actions rotor offers Complete, Due Tomorrow, Open in Note, Delete; double-tap opens details.

## Non-goals

Widget rows (Track B/C); swipe actions outside the To-Do list; resolving `^id` dependencies to task names (audit D4); the Gantt (audit P1); Matrix renaming/stacking (T13); `MeetingRunView`; localising the relative words; time-of-day in dates (C1); changing which tasks each list shows.

## Model

sonnet. The riskiest part is site 1: the To-Do row mixes selection mode, the completing fade, density and `List(selection:)`, and its text tap changes from a gesture to a `Button` inside a selectable Mac list. Keep `.tag(task.id)` and `.listRowBackground` at the call site exactly as today, and leave everything A4 and A5 own in `TodoView.swift` untouched.
