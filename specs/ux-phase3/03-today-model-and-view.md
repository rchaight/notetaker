# 03 — Today: `TodayModel` (CalendarKit) + `TodayView` (iPhone tab)

> **Re-baselined 2026-12-15 on `ui/program` @ `efb9477` (Track A merged).** CalendarKit, `CalendarService.swift` and `NotesModel.swift` were not touched by Track A (their numbers stand). `CalendarView.swift`, `TodoView.swift` and `AppShell.swift` were; `VaultIndexService.swift` is unchanged above `deleteTask` (~`:660`) and about 26 lines longer below it (A4's `restoreDeletedTask`). Every number below was re-read; `~:n` marks the ones A7 (PR #16) or spec 01 can still move, and the symbol is the reference. The `TaskRow` call in §B was checked against the real `App/Todo/Components/TaskRow.swift`. Changes: `06-amendments.md` §15.1.
> Branches from `ui/program`, PRs into `ui/program`: `ui/b03-today-pkg` (PROGRESS row **259**), then `ui/b03-today-app` (row **261**) after spec 01 has merged.
> **Amended 2026-12-14** by `06-amendments.md` §1 (rows are Track A's `TaskRow`; "N days overdue" comes from `DueDateText`, so `TodayModel.daysLate` is gone), §2 (accessibility), §3 (Today is the default launch tab, hence the loading state in §B), §11 (`TodayTask.start`/`end`, day stepping, Tomorrow footer).
> **Corrected while re-baselining:** the original "as `TodoView.priorityColor`" could not compile (it was `private`); since A1/A2 it no longer exists in `TodoView` at all (colours are `DS.Palette.priority(_:)`), and `TaskRow` owns the row's look.

## Goal

One iPhone tab that answers "what is today": the day's events with a now-line, overdue and due-today tasks with the same row and swipe affordances as the Tasks list, the daily note, and a collapsed look at tomorrow. The user can step a day back or forward. Composition is a pure, table-tested `TodayModel` in CalendarKit; the view only reads the index and EventKit and never rescans.

## Verified findings

- CalendarKit is dependency-free and I/O-free (`Packages/CalendarKit/Package.swift`); `CalendarEvent` (`CalendarModel.swift:19-58`), `DayKey` (`:90-108`), `AgendaBuilder` (`Agenda.swift:45-105`): private `effectiveEnd`/`overlaps` take a `calendar:`, `days(events:range:calendar:)` (`:71-97`) sorts all-day first by (title, id) then timed by (start, title, id), and the public `events(_:overlapping:_:)` (`:100-104`) hard-codes `Calendar.current`. Tests use a fixed Chicago calendar and small helpers `cal`, `d(…)`, `ev(…)` (`CalendarKitTests.swift:5-25`); reuse that style.
- The app reads EventKit synchronously: `CalendarService.events(from:to:)` (`App/Services/CalendarService.swift:121-151`), `accessState()` (`:16`, returns `.notRequested/.granted/.denied`), `includedCalendars()` (`:108`), `requestAccess()` (`:25`); `CalendarView.reload()` (`CalendarView.swift` ~`:256-268`) is the pattern, refreshed by `.task(id:)`, `EKEventStoreChanged` and `scenePhase` (~`:50-60`). `Color(hex:)` is still a `private extension` in that file (~`:271-282`). `CalendarView.row` (~`:189-245`, `private`) after Track A: a 3 pt colour bar, the time in a `@ScaledMetric` column (A5: stacked above the title at accessibility sizes, `dynamicTypeSize.isAccessibilitySize`), title/location, semibold when current, `.listRowBackground(DS.Colors.currentFill)` when current, and it **still toggles its detail with `.onTapGesture`** (A3 kept the gesture and added `.accessibilityElement(children: .combine)`, a button trait and an Expanded/Collapsed value). Today's event row copies the look, not the gesture.
- Tasks: `service.openTasks()` (`VaultIndexService.swift` ~`:459`) is a cheap GRDB read that returns `[]` only while the database is not open yet; `SmartBuckets.bucket(dueDate:startDate:today:calendar:)` (`TaskEngine/SmartBuckets.swift:19`) is the one bucketing rule and `SmartBuckets.isoDay(offsetFromToday:today:calendar:)` (`:43`) the one "N days from today" string; `TodoView.refresh()` (`TodoView.swift` ~`:784-803`) shows the filter (`kind != "next"/"someday"`). Mutations: `service.toggle(_:)` (~`:1403`), `service.reschedule(_ task:due:start:)` (~`:597`; `due` is `String?`, nil clears the date), `service.taskLabels()` (~`:464`, `[String: [String]]` keyed by task id). `tasksVersion` (~`:40`) bumps on every index change (~`:232` at the end of each scan).
- Cold start: `start()` opens the database (`:102-104`), then awaits the first full scan, then sets `state = .ready` (`:107-108`). Between those two points `openTasks()` already returns last session's tasks while `state` is still `.starting`. Nothing observable fires when the database opens.
- Daily note: `NotesModel.openDailyNote(for:)` creates the file from the template when missing (`NotesModel.swift:799-842`) — a write, so it is only called on a tap. Existence is `notesModel.notesById["Daily/<yyyy-MM-dd>.md"] != nil` (`:46`, `private(set)`, readable); `lastRefresh` (`:52`) changes when the listing changes.
- Freeze lesson: `rescan()`/`reindexFromDisk()` are main-thread full-vault walks (PROGRESS 242). Nothing in this spec may call them.
- `TaskDetailView` is presented as a sheet on iOS (`TodoView.swift` ~`:178-193`: `.sheet(isPresented: Binding(get: { detailTaskId != nil }, …)) { TaskDetailView(service:extrasStore:taskId:openNote:) }`). `Haptics` and `QuickAddSheet` come from spec 01.
- **Track A's components as built** (read these files; do not edit them):
  - `TaskRow` (`App/Todo/Components/TaskRow.swift`): `TaskRow(task:style:labels:progress:noteName:tint:isCompleting:isSelected:usesCompactFont:showsMeta:verticalPadding:showsOpenInNoteButton:menuExtras:actions:)`; everything but `task` and `actions` has a default and **the default `style` is `.compact`**, so pass `style:` explicitly. `TaskRow.Style`: `.list` (large circle, title + meta line, swipes), `.compact` (one line, trailing priority chip + due label, no swipes), `.subtask`, `.card`, `.completed`. `TaskRow.Actions(toggle: (TaskRecord) -> Void, open: ((TaskRecord) -> Void)?, openInNote: ((TaskRecord) -> Void)?, reschedule: ((TaskRecord, String?) -> Void)?, delete: ((TaskRecord) -> Void)?, select: ((TaskRecord) -> Void)?)` — memberwise, the optionals default to nil, and **a nil action hides its control, menu item and VoiceOver action**. In `.list` and `.compact` only the **title** is the open-details button (the rest of the row stays free for list selection and swipes). The row already is one accessibility element with a spoken label, a default action and named actions (Complete/Reopen, Due Tomorrow, Open in Note, Delete).
  - `DueDateText` (`Packages/TaskEngine/Sources/TaskEngine/DueDateText.swift`): `label(iso:role:now:calendar:locale:) -> Label?`, `spoken(iso:role:now:calendar:locale:) -> String?`, `dayHeading(iso:now:calendar:locale:) -> String?` ("Today", "Yesterday", "Tomorrow", "Wed, Dec 16", "Nov 30, 2025"), `dayOffset(iso:now:calendar:) -> Int?`. `TaskRow` renders dates through it (`DueDateLabel`); `TodayView` calls only `dayHeading`.
  - DesignKit: `IconButton(_:systemImage:help:size:density:tint:action:)`, `RowButton(isSelected:action:label:)`, `DS.Typography.pageTitle`, `DS.Colors.currentFill`, `DS.Spacing.*`.
  - A4's delete (`TodoView.deleteTasks` → `service.deleteTask` → `UndoCenter` toast hosted by `TodoView`'s detail column via `.undoToast(undoCenter)`) is **not** used here: Today passes no `delete` action, so it needs neither `UndoCenter` nor a toast host.

## Design

### A. `TodayModel` (new `Packages/CalendarKit/Sources/CalendarKit/TodayModel.swift`, Foundation only)

```swift
public struct TodayTask: Identifiable, Equatable, Sendable {
    /// Decided by the app (SmartBuckets). `dueToday` means "due on the day being shown".
    public enum Bucket: Sendable, Equatable { case overdue, dueToday, dueTomorrow }
    public let id: String            // TaskRecord.id
    public let noteId: String
    public let line: Int
    public let text: String
    public let priority: Int?        // 1 highest … 4
    public let dueDay: String?       // "yyyy-MM-dd"
    public let bucket: Bucket
    public let kind: String?         // "discuss"/"waiting"/nil — display only
    public let assignee: String?
    public let isRecurring: Bool
    /// A time block for this task on the shown day. Always nil in Phase 3; Track D1 fills it from
    /// the time-of-day token and places the task on the timeline. `build` ignores both today.
    public let start: Date?
    public let end: Date?
    public init(id: String, noteId: String, line: Int, text: String, priority: Int?, dueDay: String?,
                bucket: Bucket, kind: String?, assignee: String?, isRecurring: Bool,
                start: Date? = nil, end: Date? = nil)
}

public enum CalendarAvailability: Sendable, Equatable { case granted, denied, notRequested, noCalendarsIncluded }

public struct TodayInput: Sendable {
    public var date: Date            // the day being shown (any instant in it)
    public var now: Date             // for the now-line and "current" flags
    public var calendar: Calendar
    public var events: [CalendarEvent]        // whatever overlaps the shown day (and the next one, when
                                              // the shown day is today); the model re-filters
    public var availability: CalendarAvailability
    public var tasks: [TodayTask]
    public var dailyNoteExists: Bool
    public init(date: Date, now: Date, calendar: Calendar, events: [CalendarEvent],
                availability: CalendarAvailability, tasks: [TodayTask], dailyNoteExists: Bool)
}

public struct TodayModel: Equatable, Sendable {
    public struct TimelineItem: Identifiable, Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case event(CalendarEvent, isCurrent: Bool, isPast: Bool); case nowMarker }
        public let id: String        // event id, or "now"
        public let kind: Kind
    }
    public struct Summary: Equatable, Sendable { public let eventsRemaining: Int; public let tasksOpen: Int; public let overdueCount: Int }
    public struct TomorrowPreview: Equatable, Sendable {
        public let dayKey: String
        public let events: [CalendarEvent]    // everything overlapping tomorrow, AgendaBuilder order
        public let tasks: [TodayTask]         // bucket .dueTomorrow; priority asc (nil last), noteId, line
    }
    public let dayKey: String                 // DayKey.string(for: date)
    public let dayOffset: Int                 // whole days from now's day to date's day; 0 = today
    public let isToday: Bool                  // dayOffset == 0
    public let availability: CalendarAvailability
    public let allDayEvents: [CalendarEvent]  // sorted title, id
    public let timeline: [TimelineItem]       // timed events by (start, title, id); nowMarker inserted before the first
                                              // event whose start > now, or appended, only when isToday
    public let overdue: [TodayTask]           // priority asc (nil last), dueDay asc, noteId, line
    public let dueToday: [TodayTask]          // priority asc (nil last), noteId, line
    public let tomorrow: TomorrowPreview?     // non-nil only when isToday
    public let dailyNoteId: String            // "Daily/<dayKey>.md"
    public let dailyNoteExists: Bool
    public let summary: Summary               // eventsRemaining = timed events with end > now (all when !isToday);
                                              // tasksOpen = overdue.count + dueToday.count; overdueCount = overdue.count
    public static func build(_ input: TodayInput) -> TodayModel
    /// Start of the day `offset` days from `now`'s day (DST-safe: calendar arithmetic, not 86 400 s).
    public static func day(offset: Int, from now: Date, calendar: Calendar) -> Date
}
```
Rules:
- Events are filtered to the shown day with the same all-day clamp as the Calendar tab. `AgendaBuilder.events(_:overlapping:_:)` gains an overload `events(_:overlapping:_:calendar:)`; the old signature stays and calls it with `.current`. The tomorrow preview uses the same overload for `[dayStart + 1 day, dayStart + 2 days)` and sorts like `AgendaBuilder.days` (all-day first).
- `isCurrent = !allDay && start <= now && now < end`; `isPast = end <= now` (both false when `!isToday`); canceled events are kept (the view strikes them through, as the agenda does).
- Tasks are partitioned by `bucket` only; the model never parses dates to bucket. `.dueTomorrow` tasks and tomorrow's events are dropped when `!isToday`.
- `start`/`end` on a task change nothing in Phase 3 (test below). Track D1 will add a `TimelineItem.Kind` case for a blocked task; the fields are here now so D1 does not change `TodayTask`'s shape or its call sites.
- The model never formats dates for display beyond `dayKey`.

### B. `TodayView` (new `App/Today/TodayView.swift`, whole file `#if os(iOS)`)

```swift
struct TodayView: View {
    let service: VaultIndexService
    let extrasStore: TaskExtrasStore
    let notesModel: NotesModel
    var resetSignal = 0                           // AppShell bumps it when the Today tab is re-tapped
    var openNote: (String, Int?) -> Void          // AppShell: openNote + selectedTab = "notes"
    var openDailyNote: (Date) -> Void             // AppShell: notesModel.openDailyNote(for:) + selectedTab = "notes"
    @State private var dayOffset = 0              // relative, so "today" follows midnight by itself
    @State private var model: TodayModel?
    @State private var recordsById: [String: TaskRecord] = [:]   // the live records behind the model's tasks
    @State private var tomorrowExpanded = false
    @State private var showingQuickAdd = false
    @State private var detailTaskId: String?
    @State private var expandedEventIds: Set<String> = []
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
}
```
- Shell: `NavigationStack { List { … }.listStyle(.insetGrouped).navigationTitle("Today").settingsButton().toolbar { ToolbarItem(placement: .topBarTrailing) { Button("New Task", systemImage: "plus") { showingQuickAdd = true } } } }`, `.sheet(isPresented: $showingQuickAdd) { QuickAddSheet(service: service, isPresented: $showingQuickAdd) }`, task-detail sheet exactly as `TodoView`'s (~`:178-193`). Both sheets hang off `TodayView`, inside the tab, so a lock tears them down with the shell (A3; `00-overview.md`, "Lock screen").
- `reload()` (synchronous, main actor): `now = Date()`, `cal = Calendar.current`, `day = TodayModel.day(offset: dayOffset, from: now, calendar: cal)`, `dayKey = DayKey.string(for: day, calendar: cal)`.
  - `availability` from `CalendarService.accessState()` / `includedCalendars().isEmpty`.
  - `events = CalendarService.events(from: day, to: day + (dayOffset == 0 ? 2 : 1) days)` only when granted: one day, or two when showing today (for the Tomorrow footer). Never a week.
  - `open = service.openTasks().filter { $0.kind != "next" && $0.kind != "someday" }`; `recordsById` from `open`.
  - `dayOffset == 0`: `SmartBuckets.bucket(dueDate:startDate:)` `.overdue` → `.overdue`, `.today` → `.dueToday`; otherwise `dueDate == tomorrowKey` → `.dueTomorrow`; else drop. `dayOffset != 0`: `dueDate == dayKey` → `.dueToday`; else drop (no Overdue section on another day).
  - `dailyNoteExists = notesModel.notesById["Daily/\(dayKey).md"] != nil`; `model = TodayModel.build(…)`.
- Triggers: `.task { reload(); while service.state == .starting { try? await Task.sleep(for: .milliseconds(500)); reload() } }` (no `service.start()` call: `AppShell` starts the service in a `.task` on its outer chain, ~`:170-182`, which runs even while the app is locked; the loop is what shows last session's tasks within half a second of the database opening on a cold start, which matters because Today is the default launch tab), `.onChange(of: service.state)`, `.onChange(of: service.tasksVersion)`, `.onChange(of: notesModel.lastRefresh)`, `.onChange(of: dayOffset)`, `.onChange(of: resetSignal) { dayOffset = 0 }`, `.onChange(of: scenePhase)` when `.active`, `NotificationCenter` `.EKEventStoreChanged` and `.NSCalendarDayChanged` (both via `for await` in `.task`, as `CalendarView.swift` ~`:51-55`). No `.refreshable`. (With App Lock on, a lock removes `TodayView` and an unlock builds a new one: `dayOffset` is 0 again and the `.task` loop reloads; nothing to add for that.)
- Sections, top to bottom:
  1. **Header row** (not a section header): `HStack { IconButton("Previous day", systemImage: "chevron.left") { dayOffset -= 1 }; VStack { title; caption }.frame(maxWidth: .infinity); IconButton("Next day", systemImage: "chevron.right") { dayOffset += 1 } }`. Title = `Text(day, format: .dateTime.weekday(.wide).month(.wide).day())`, `DS.Typography.pageTitle`, `lineLimit(2)`, centered, `.accessibilityAddTraits(.isHeader)`. Caption "N events · N tasks · N overdue" from `summary` (omit "· N overdue" when 0); while `service.state == .starting` the caption is "Updating…". When `dayOffset != 0`, a second row: `Button("Back to Today") { dayOffset = 0 }` (`.bordered`, centered).
  2. **Daily note**: one row, `Label(text, systemImage: "note.text")` → `openDailyNote(day)`. Text: today → "Open today's note" / "Create today's note"; another day → "Open note for \(short)" / "Create note for \(short)" with `short = day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())`.
  3. **Schedule**: `availability` `.notRequested` → row "Connect Calendars…" calling `CalendarService.requestAccess()` then `reload()`; `.denied` → secondary text "Allow Notetaker in Settings › Privacy & Security › Calendars."; `.noCalendarsIncluded` → "No calendars included — pick them in Settings › Calendar."; `.granted` → all-day rows, then `timeline`. Event rows follow the look of the agenda row (`CalendarView.row` as described under Verified findings: colour bar, time, title/location, semibold when current, strikethrough when canceled; past events `.secondary` is Today's own addition) including A5's rule that the time stacks above the title when `dynamicTypeSize.isAccessibilitySize`; the row is a DesignKit `RowButton` that toggles the organizer/attendees detail (`expandedEventIds`), **not** the `.onTapGesture` `CalendarView.row` still has; a current event's row background is `.listRowBackground(DS.Colors.currentFill)`. `CalendarView.row` is `private`, so this is a private event-row view in `TodayView.swift` (allowed: 06 §1 forbids a private *task* row, not an event row). `nowMarker` = a 1 pt accent line with a small "now" caption, `.accessibilityHidden(true)` (the current event's row says "now" instead). Empty → "No events today" / "No events".
  4. **Overdue** (only when non-empty; only today): task rows.
  5. **Due today** (another day: "Due " + `DueDateText.dayHeading(iso: dayKey)`, e.g. "Due Tomorrow", "Due Wed, Dec 16"): task rows; empty → "Nothing due today" / "Nothing due this day" in `.secondary`. While `service.state == .starting` and the list is empty, show a `ProgressView()` row instead of the empty text, so a cold start never claims "Nothing due".
  6. **Tomorrow** (only today, `model.tomorrow`): a `DisclosureGroup(isExpanded: $tomorrowExpanded)` whose label is "Tomorrow" with a `.secondary` caption "N events · N tasks" ("Nothing scheduled" when both are 0). Collapsed on every launch. Expanded content: the first 3 events as compact rows (time + title), "+N more events" when there are more, the tasks due tomorrow as task rows, and a last row `Button("Show Tomorrow") { dayOffset = 1 }`.
- **Task rows are Track A's `TaskRow`** (06 §1; `specs/ux-foundation/02-task-row.md`), given the live record `recordsById[task.id]` (skip a task whose record is gone):

```swift
TaskRow(
    task: record, style: .list,
    labels: labelsById[record.id] ?? [],
    noteName: NotesModel.noteTitle(ofPath: record.noteId),
    isCompleting: completingIds.contains(record.id),
    actions: TaskRow.Actions(
        toggle: { complete($0) },
        open: { detailTaskId = $0.id },
        openInNote: { openNote($0.noteId, $0.line) },
        reschedule: { record, day in Task { await service.reschedule(record, due: day); Haptics.play(.impact) } }
    )
)
```
  This call matches `TaskRow` as built (checked at `efb9477`): `delete` and `select` are omitted and default to nil. `.list` brings the swipes (leading Complete → `toggle`; trailing Tomorrow → `reschedule(record, SmartBuckets.isoDay(offsetFromToday: 1))`; no Delete swipe because `delete` is nil), the context menu (Open Details, Open in Note, Reschedule › Today / Tomorrow / No Date — "No Date" calls `reschedule(record, nil)`, which `service.reschedule(_:due:)` accepts), human dates through `DueDateText` ("Today", "3 days overdue") and one VoiceOver element with the Complete, Due Tomorrow and Open in Note actions. Tapping the **title** opens details; the rest of the row does nothing on tap, as on the Tasks tab. `delete` is left nil on purpose: no Delete on Today (it would need A4's confirm + `UndoCenter` toast host plumbed in; use the Tasks tab). `labelsById = service.taskLabels()` is read in `reload()`. Add `@State private var completingIds: Set<String> = []` and `@State private var labelsById: [String: [String]] = [:]`. Rows in the Tomorrow group use `style: .compact` with the same actions; `.compact` has no swipes (context menu and VoiceOver actions remain) and always shows the trailing due label, so each of those rows also reads "Tomorrow" — accepted (06 §15.4). Do not build a private task-row view and do not wrap `TaskRow` in another button; if `TaskRow` lacks something, report it and stop on that point (`App/Todo/Components/` is read-only for this branch).
- `complete(_ record: TaskRecord)`: the same shape as `TodoView.completeWithFade` (~`:760-770`; A2 left the fade in the caller, `TaskRow` only dims while `isCompleting`): guard against a second tap (`completingIds.contains`), insert into `completingIds` (with `withAnimation(.easeOut(duration: 0.15))` unless `reduceMotion`), wait 400 ms, `await service.toggle(record)` (the record carries the `rawLine` the write's drift protection needs), `Haptics.play(.success)`, remove from `completingIds`.

### C. Shell wiring (`AppShell.swift`, after spec 01)

- Replace `private var todayTab: some View { calendarTab }` with `TodayView(service: indexService, extrasStore: extrasStore, notesModel: notesModel, resetSignal: todayResetSignal, openNote: { id, line in notesModel.openNote(id, jumpToLine: line); selectedTab = "notes" }, openDailyNote: { notesModel.openDailyNote(for: $0); selectedTab = "notes" })`.
- `@State private var todayResetSignal = 0` (on `AppShell`, next to `quickAddSignal`) and one line in spec 01's `tabSelection` setter: `if newValue == "today", selectedTab == "today" { todayResetSignal += 1 }`.
Nothing else in the file. `todayTab` is used only inside `shellContent`'s iOS `TabView`, so the lock screen replaces Today like every other tab; do not touch `body`'s `ZStack`, `lockScreen`, `lock()` or `unlock()`.

### D. Follow-ups from the B03-pkg review (2026-12-15) — do these on `ui/b03-today-app`

`TodayModel` merged in PR #18 and its review passed; these are small and belong to the app branch, which may edit `Packages/CalendarKit` for them.

1. **Canceled events are not "remaining".** `summary.eventsRemaining` skips events whose status is canceled (they stay on the timeline, struck through as today). Add a case.
2. **Defensive drop.** `TodayModel.build` ignores `.overdue` tasks when `!isToday` (doc comment: another day has no Overdue section; `TodayView.reload()` should not pass them anyway). Add a case.
3. **Pin what the tests only exercise** (`TodayModelTests.swift`):
   - a past day (`date` Nov 12, an 8–9 event, `now` Nov 13): the event is neither past nor current and `eventsRemaining == 1` — pins the `isToday` guards;
   - `agendaEventsOverloadUsesGivenCalendar` with an **all-day** event ending 23:59:59 Chicago, evaluated with the Chicago calendar and with a UTC one (today's timed-event version passes even if the parameter is ignored);
   - the overdue `noteId` tiebreak, the tomorrow-preview task order, and the all-day `(title, id)` id tiebreak;
   - a spring-forward (23-hour) day for `dayOffset` / `day(offset:)`;
   - a timed event straddling midnight: on today's timeline and in tomorrow's preview.

## Acceptance criteria

1. `CalendarKitTests/TodayModelTests.swift` passes ×3 on macOS and in the `linux-packages` CI job (Foundation only; no `Date.formatted`). Tests (fixed Chicago calendar, `now` = 2026-11-13 10:30):
   - `emptyDay`: no events/tasks → empty arrays, `summary == (0,0,0)`, `dailyNoteId == "Daily/2026-11-13.md"`, `timeline == [nowMarker]`, `dayOffset == 0`, `tomorrow` non-nil and empty with `dayKey == "2026-11-14"`.
   - `allDaySeparatedAndSortedByTitle`; `multiDayAllDayAppearsOnMiddleDay` (Nov 12–14 all-day, shown on the 13th); `allDayEndingAtMidnightNotShownNextDay` (the `AgendaBuilder` clamp).
   - `nowMarkerBetweenEvents` (9–10, 11–12 → `[event(past), nowMarker, event]`); `nowMarkerAfterLastEvent`; `nowMarkerAbsentForAnotherDay` (`date` = Nov 14, `now` = Nov 13 → no marker, nothing past/current, `isToday == false`, `dayOffset == 1`, `tomorrow == nil`).
   - `currentEventFlagged` (10–11 → `isCurrent`, not past); `canceledEventKept`.
   - `overdueSortedByPriorityThenDueDayThenNoteLine` (four tasks with nil/2/1 priorities and two due days); `dueTodaySortedByPriorityThenNoteLine`.
   - `tomorrowPreviewHoldsTomorrowsEventsAndTasks` (one event today, one all-day and one timed tomorrow, one `.dueTomorrow` task → `tomorrow.events` = all-day then timed, `tomorrow.tasks.count == 1`, today's `timeline` and `summary` unaffected); `tomorrowTasksIgnoredOnAnotherDay`.
   - `dayOffsetTable`: `date` Nov 12 → −1, Nov 13 23:59 → 0, Nov 20 → 7; and across the DST change (`now` = 2026-10-31 12:00, `date` = 2026-11-02 00:30 → 2).
   - `dayHelperIsDSTSafe`: `day(offset: 1, from: 2026-10-31 23:30)` == 2026-11-01 00:00 Chicago and `day(offset: 2, …)` == 2026-11-02 00:00 (the 25-hour day).
   - `timeBlockFieldsDoNotChangeTheModel`: the same input with `start`/`end` set on a task builds an identical `timeline`, `summary` and ordering.
   - `summaryCounts` (3 timed events: one ended, one current, one future → `eventsRemaining == 2`; 2 overdue + 1 today + 1 tomorrow → `tasksOpen == 3`).
   - `agendaEventsOverloadUsesGivenCalendar` (an event at 23:30 Chicago is in the Chicago day and not in the next one, regardless of the machine's zone).
2. Phone: the Today tab matches §B; complete/Tomorrow/detail/open-in-note all work and the file lines change (verify one on the Mac); "Create today's note" creates and opens it; ‹ and › step a day, the daily-note row and "Due …" header follow, "Back to Today" and re-tapping the Today tab return to today; the Tomorrow group is collapsed after a relaunch, expands to events + tasks, and "Show Tomorrow" steps to it; the view updates after an edit on the Mac syncs (via `tasksVersion`) without any user action; background → foreground reloads instantly with no spinner and no freeze.
3. Cold start with Today as the launch tab: tasks from the last session appear within about a second, the caption reads "Updating…" until the scan ends, and "Nothing due today" never flashes before the tasks.
4. `grep -nE 'rescan|reindexFromDisk|\.refresh\(\)|refreshable' App/Today/TodayView.swift` returns nothing.
5. Calendar access is never requested on appear (only from the "Connect Calendars…" row); `CalendarService.events` is called with a one-day window, or two days when showing today.
6. Accessibility (06 §2): `grep -nE 'onTapGesture|\.system\(size:' App/Today/TodayView.swift` returns nothing. VoiceOver: the header reads the date as a heading and "Previous day" / "Next day" buttons; an event row is one element ("10:00 to 11:00, Budget review, Room 4", plus "now" when current, "canceled" when canceled); the Tomorrow group announces collapsed/expanded; task rows expose `TaskRow`'s actions. At AX3 the header title wraps to two lines, the arrows stay 44 pt, and "New Task", "Back to Today" and "Show Tomorrow" are not truncated.
7. macOS: the file compiles to nothing (`#if os(iOS)`); Calendar tab unchanged; CI green on the draft PR into `ui/program`; Robert's `verify.sh` green. `git diff --stat origin/ui/program -- Packages/DesignKit App/Todo/Components` is empty; `grep -n 'delete:' App/Today/TodayView.swift` returns nothing (no Delete on Today).

## Files expected to change

`Packages/CalendarKit/Sources/CalendarKit/TodayModel.swift` (new), `Packages/CalendarKit/Sources/CalendarKit/Agenda.swift` (one `calendar:` overload), `Packages/CalendarKit/Tests/CalendarKitTests/TodayModelTests.swift` (new), `App/Today/TodayView.swift` (new), `App/Shell/AppShell.swift` (the three edits in §C), optionally `App/Calendar/CalendarView.swift` (`Color(hex:)` visibility only: `private extension` → `extension`, or copy the initializer).
Must NOT touch: `TodoView.swift`, `NotesView.swift`, `VaultIndexService.swift`, `CalendarService.swift`, `NotesModel.swift`, `CalendarModel.swift`, `App/Todo/Components/` and `Packages/DesignKit` (report a gap instead of editing them), `Packages/TaskEngine` (`DueDateText` is used as is).

## Test plan

Package half (branch `ui/b03-today-pkg`): the table above; the builder's check is CI (`build-and-test` runs `swift test` in every package on macOS; `linux-packages` runs CalendarKit on Linux). App half (branch `ui/b03-today-app`): CI green plus the greps in 4 and 6; Robert walks acceptance 2, 3, 5, 6 with the scratch note (trash it afterwards) and one overdue + one due-today + one due-tomorrow task added via Quick Add and deleted again.

## Non-goals

A Mac Today mode; time-blocking or placing tasks on the timeline (Track D1; only the two fields land now); a week view; inline editing of event details; notifications (Track C2); "reschedule all overdue" (Track D2's plan-my-day sheet); showing `?next`/`?someday`; adding tasks to the daily note from Today (files-are-truth; rejected option (f) C); swipe-between-days paging gestures; remembering the shown day or the Tomorrow group's state across launches.

## Builder model

sonnet for both halves (package first). The model is pure and all writes go through existing service methods. The one thing to get right in the app half is `reload()`'s bucket mapping for `dayOffset != 0` and the cold-start loop's exit condition.
