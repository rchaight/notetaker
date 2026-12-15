# 01 — iPhone shell: four tabs + Search, Browse, launch tab, haptics, Quick Add sheet, task detail, calendar header

> **Re-baselined 2026-12-15 on `ui/program` @ `efb9477` (Track A merged).** Every file:line, symbol and "current behaviour" claim below was re-read at that commit plus the pending A7 PR (#16); the changes are listed in `06-amendments.md` §15.1. Track A changed this spec's ground more than any other: **A3 restructured `AppShell.body`** (the lock screen now *replaces* `shellContent`), A4 and A6 added `undoCenter` and `commands` to `AppShell`/`TodoView`, A2 moved the task row and its swipes into `TaskRow`, A5 already replaced Quick Add's fixed detent, A3 already labelled the calendar header and the task-detail circle. Numbers written `~:n` are hints; the symbol named next to each is the reference (A7 moves a few lines in `TodoView.swift` and `SettingsView.swift`).
> Branch `ui/b01-shell` from `ui/program`, PR into `ui/program`, PROGRESS row **260** (`00-overview.md`).
> **Amended 2026-12-14** by `06-amendments.md` §1 (build on Track A), §2 (accessibility acceptance), §3 (launch tab), §4 (Browse back), §5 (task detail), §6 (calendar header), §7 (Quick Add sheet). Amended passages are marked.

## Goal

The phone shows Notes · Tasks · Today · Browse plus the system Search tab, and opens on the tab chosen in Settings (default Today). Projects, Meetings and Tags move under Browse with a back button; Calendar is pushed from Browse; Trash, Settings, Quick Add and the daily note get Browse rows. A `Haptics` helper exists with its first call sites and a Settings toggle. The Quick Add sheet becomes a reusable view so Today (spec 03) can present it. Task detail gets a phone layout, and the calendar header fits 375 pt. macOS is untouched.

## Verified findings

- **`AppShell` after Track A** (`App/Shell/AppShell.swift`, 556 lines):
  - Stored properties: `indexService`, `notesModel`, `extrasStore`, `commands: ShellCommandBus` (A6; owned by `NotetakerApp`), `undoCenter: UndoCenter` (A4). `@State selectedTab = AppShell.restoredTab()` (~`:22`); lock state `locked` (starts from `UserDefaults "appLockEnabled"`), `lastUnlocked`, `launchLockChecked`, `backgroundedAt` (~`:28-36`).
  - `body` (~`:83-210`) is `ZStack { if locked { lockScreen } else { shellContent } }` followed by the outer modifier chain: `.onChange(of: scenePhase)` (calls `lock()` when `AppLockPolicy.shouldLock`), `.onChange(of: commands.requestID)` (performs `.shell`-scope commands; **ignored while locked** except `.closeWindow`), `.onChange(of: selectedTab)` (macOS persists it), `.task(id: appLockEnabled)` (launch lock via `launchLockChecked`), the palette `.sheet`, `.task { await notesModel.start() }`, the service-start `.task` (~`:170-182`), then the macOS-only tasks. **The lock screen replaces the shell rather than covering it**: while locked, no tab view exists.
  - `shellContent` (~`:296-332`) is a `@ViewBuilder` shared by both platforms: `#if os(macOS)` ribbon + `topTabBar` + `mountedViews`; `#else` the iOS `TabView(selection: $selectedTab)` with six `Tab(…, value:)` entries and `.tabViewStyle(.sidebarAdaptable)` (~`:308-330`). **This `#else` branch is what this spec rewrites**; because it stays inside `shellContent`, the lock screen keeps replacing every tab, including the new ones, with no lock-code change.
  - Tab ids are strings; `restoredTab()` (~`:73-81`, key `selectedTabKey` ~`:67`) returns the saved tab on macOS and `"notes"` on iOS. `perform(_:)` (~`:215-252`) maps `.goProjects/.goMeetings/.goCalendar/.goTags/.goVault` to `selectedTab` (~`:234-238`); nothing sends those on iOS today, but the mapping must still compile and do something sensible.
  - Tab builders are private computed properties: `meetingsTab`, `calendarTab`, `tagsTab`, `notesTab`, `todoTab`, `projectsTab` (~`:353-402`). `todoTab` passes `quickAddSignal`, `undoCenter` and `commands` to `TodoView`; keep all three.
  - `lockScreen`, `lock()` (closes the palette, on the Mac `AuxiliaryWindowCloser.closeAll()`, sets `locked`) and `unlock()` live in an `extension AppShell` at the bottom (~`:507-546`).
  - `show(_:thenSignal:)` (~`:268-278`) switches tab, then raises a signal 120 ms later so the tab has mounted (a tab's `.onChange(of: signal)` ignores the value it is first built with). iOS builds a tab's content on first selection, so the delay matters on iOS too.
- Each destination view owns its navigation container and a gear: `ProjectsView` (`NavigationSplitView`, sidebar chain `.navigationTitle("Projects").settingsButton()`, `App/Projects/ProjectsView.swift` ~`:20-26`, selection `selectedId` ~`:15`), `MeetingsView` (`App/Todo/MeetingsView.swift` ~`:75-100`, chain at ~`:99-100`, selection `selectedPerson` ~`:17`), `TagsView` (`App/Notes/TagsView.swift` ~`:49-53`), `CalendarView` (iOS `NavigationStack { inner.navigationTitle("Calendar").settingsButton() }`, `App/Calendar/CalendarView.swift` ~`:35-42`). `settingsButton()` is an iOS `.toolbar` item + sheet (`App/Shell/SettingsButton.swift`). The three split views cannot be nested in a `NavigationStack`; `CalendarView`'s `inner` (~`:44-61`) is a plain `VStack` and can be pushed.
- `TodoView` (`App/Todo/TodoView.swift`) after Track A: parameters `service`, `extrasStore`, `quickAddSignal`, `undoCenter` (A4), `commands` (A6), `openNote`. Title `"To-Do"` twice (~`:118`, `:122`). The Quick Add sheet is `quickAddSheet` (~`:703-733`) + `submitQuickAdd()` (~`:735-747`) over `@State showingQuickAdd/quickAddText/quickAddDestination` (~`:25-27`), opened by the toolbar button (~`:130`), the sidebar strip's "New To-Do" `actionIcon` (in `sidebarActionBar`, ~`:279`) and `quickAddSignal` (handler ~`:175-177`). **A6's `commandTargets` reads `showingQuickAdd`** (the Task menu disables itself while Quick Add is up), so that `@State` stays in `TodoView`. `service.quickAdd` returns `Bool` (`VaultIndexService.swift` ~`:534-535`, `@discardableResult`) and `addTask(to:input:)` returns `Bool` (~`:829`); both results are ignored today. **A5 already replaced the fixed 200 pt detent**: the sheet ends `.sheetFrame(minWidth: 420).presentationDetents([.medium, .large])`. Its placeholder still says `p1` while its help line says `!p1–p4`; the toolbar button's `.help` (~`:133`) says `p1` too.
- Completion UX: `completeWithFade` (~`:760-770`) is still in `TodoView` (A2 did **not** move it into `TaskRow`): it animates `completingIds`, waits 400 ms, awaits `service.toggle`. A6 added a second, batch path `completeTasks(_:)` (~`:931-945`, Task menu / Space key on selected rows) with its own `withAnimation`. **Swipes are no longer in `TodoView`**: `TaskRow` (style `.list`) owns the leading Complete swipe, the trailing Tomorrow and Delete swipes, the context menu (Open Details, Open in Note, Reschedule › Today / Tomorrow / No Date, Delete Task) and the VoiceOver actions; `TodoView.row` (~`:818-843`) hands it one `TaskRow.Actions` whose `reschedule:` closure is `{ task, due in Task { await service.reschedule(task, due: due) } }` and whose `delete:` goes to `deleteTasks` (A4: confirm for a batch, `UndoCenter` toast). There is no "Snooze to Tomorrow" item any more. No haptic or `sensoryFeedback` anywhere in the repo.
- Trash sheet is `TrashSheet(model:indexService:)` (`NotesView.swift` ~`:311-313`); Settings is `SettingsView()` presented as a sheet on iOS; the iOS Settings list is `paneLink` rows (`SettingsView.swift` ~`:130-153`) and `generalPane` (~`:311-340`) has "About" and "Notes list" sections plus, on macOS only, A6's "Shortcuts" section. (A7 makes the App Lock toggle in `securityPane` ask for authentication before turning off and shifts the lines below `editorPane`; `generalPane` is not touched.)
- `TaskDetailView` (`App/Todo/TaskDetailView.swift`) is one view for the Mac window and the iOS sheet (five call sites: `TodoView.swift` ~`:189`, `NotetakerApp.swift` ~`:74`, `MeetingsView.swift` ~`:148`, `TagsView.swift` ~`:525`, `ProjectsView.swift` ~`:187`). Body = `ScrollView { form }` + `Divider` + `footer` (~`:36-57`); `footer` holds Cancel / Save / Save & Exit (~`:312-345`; the Save & Exit closure is ~`:321-338`). **Track A3 did not title the controls**: still `Picker("", …)` Priority ~`:149` and Kind ~`:164`, `Toggle("", …)` Milestone ~`:184`, `DatePicker("", …)` in `datePickerRow` ~`:403-416`. A3 did add `.accessibilityLabel(task.checked ? "Reopen" : "Complete")` to the complete circle (~`:115-127`), and A2 made the subtask rows `TaskRow(style: .subtask)`. It reloads the whole form on every `tasksVersion` bump (`.task(id:)` ~`:56`). The staged-field diff that decides what is written is in `saveLine` (~`:353-395`); `baseline` is the loaded record (~`:25`). `TaskExtrasStore.Extras` is `Equatable` (`TaskExtrasStore.swift:12`).
- `CalendarView.header` (`CalendarView.swift` ~`:69-100`) is one `HStack`: ‹ · Today · › · segmented Day/Week at a fixed 120 pt (~`:86`) · title (`lineLimit(1)`) · Spacer · "Daily Note" with icon. **A3 already labelled it**: the arrows are `Button { } label: { IconLabel("Previous Week" / "Previous Day" …) }`, the picker is `Picker("Range", …).labelsHidden()`, the background is `DS.Colors.surfaceHeader`; the file imports DesignKit. A5 added `@Environment(\.dynamicTypeSize)` and a `@ScaledMetric timeColumnWidth` for `row`. Minimum header content is about 420 pt; a 375 pt phone has 343 pt after padding.

## Design

### Step 1 — prove the five-tab layout on the device (gate)

Before Browse exists: change only the iOS `TabView` (the `#else` branch of `shellContent`) to Notes · Tasks · Today (content: `calendarTab` for now) · Browse (content: `Text("Browse")`) · `Tab("Search", systemImage: "magnifyingglass", value: "search", role: .search) { searchTab }` (spec 05's view). **The builder cannot run this** (no Xcode on ClaudeBox): push it as the first commit of the branch, get CI green, and ask Robert to install that commit. Pass = five tabs render, Search shows the system search field, switching works. If `role: .search` misbehaves on this SDK, fall back to a plain fifth tab and record it in PROGRESS; nothing downstream depends on the role. Continue with the rest of the spec while waiting; do not design around a failure that has not been reported.

### AppShell (iOS branch only)

All of this is inside `shellContent`'s `#else` branch (~`:307-331`), which `body` already swaps against `lockScreen`:

```swift
#else
TabView(selection: tabSelection) {
    Tab("Notes", systemImage: "note.text", value: "notes") { notesTab }
    Tab("Tasks", systemImage: "checklist", value: "todo") { todoTab }
    Tab("Today", systemImage: "sun.max", value: "today") { todayTab }      // spec 03 swaps the content
    Tab("Browse", systemImage: "square.grid.2x2", value: "browse") { browseTab }
    Tab("Search", systemImage: "magnifyingglass", value: "search", role: .search) { searchTab }
}
.tabViewStyle(.sidebarAdaptable)
#endif
```

- **Composition with the lock screen (A3; do not change any lock code).** `body` stays `ZStack { if locked { lockScreen } else { shellContent } }`. Because the five tabs are `shellContent`'s iOS branch, a lock removes all of them (Today, Browse and Search included) from the view tree, the accessibility tree and the responder chain, and tears down any sheet presented from inside a tab (Browse's Trash and Settings sheets, Quick Add, task detail). `selectedTab` and `browseDestination` are `@State` on `AppShell`, outside the swapped subtree, so after unlock the user is on the same tab and the same Browse destination; state held inside a tab (a pushed detail, Today's day offset, a search query) starts fresh, which is A3's intent. Therefore: declare `browseDestination` (and spec 03's `todayResetSignal`) next to `quickAddSignal` on `AppShell`, never inside a tab view; attach nothing new to the outer chain of `body`; do not move `selectedTab`.
- `@State private var browseDestination: BrowseDestination?` (enum in `BrowseView.swift`: `projects, meetings, tags, calendar`). `tabSelection` is a `Binding<String>` whose setter does `if newValue == "browse", selectedTab == "browse" { browseDestination = nil }` then `selectedTab = newValue` (re-tap pops to the list; macOS keeps using `$selectedTab`).
- `todayTab`: `private var todayTab: some View { calendarTab }` with a `// spec ux-phase3/03 replaces this with TodayView` comment.
- **Launch tab (amended, 06 §3).** Add `static let launchTabKey = "ui.launchTab"` (internal, next to `selectedTabKey` ~`:67`) and `static let launchTabs = ["notes", "todo", "today", "browse"]`. `restoredTab()` gets an iOS branch; the macOS branch and the final `return "notes"` for macOS are unchanged:

```swift
private static func restoredTab() -> String {
    #if os(macOS)
        … unchanged …
        return "notes"
    #else
        let saved = UserDefaults.standard.string(forKey: launchTabKey) ?? "today"
        return launchTabs.contains(saved) ? saved : "today"
    #endif
}
```
  The value is read once, when `@State selectedTab` is created (~`:22`), which happens before the first frame whether or not the app starts locked (`locked` is also initial state), so an app that launches locked unlocks onto the launch tab. Nothing writes the key from the shell; the existing `.onChange(of: selectedTab)` persists `ui.selectedTab` on macOS only and stays as it is. iOS does not remember the last tab across a cold start: a warm resume keeps whatever tab was showing, a cold start opens the launch tab, and a deep link (spec 04) overrides it for that launch. `browseDestination` is not persisted. Search is not offered as a launch tab.
- **`browseTab` (amended, 06 §4):**

```swift
@ViewBuilder private var browseTab: some View {
    switch browseDestination {
    case nil, .calendar:          // one branch: BrowseView keeps its identity while Calendar is pushed
        BrowseView(
            destination: $browseDestination,
            model: notesModel, indexService: indexService,
            onQuickAdd: { show("todo") { quickAddSignal += 1 } },
            onDailyNote: { notesModel.openDailyNote(); selectedTab = "notes" },
            openDailyNote: { date in notesModel.openDailyNote(for: date); selectedTab = "notes" }
        )
    case .projects: projectsTab(onBrowseBack: back)
    case .meetings: meetingsTab(onBrowseBack: back)
    case .tags:     tagsTab(onBrowseBack: back)
    }
}
private func back() { browseDestination = nil }
```
  Turn the existing `projectsTab`/`meetingsTab`/`tagsTab` properties (~`:353-402`) into functions with `onBrowseBack: (() -> Void)? = nil` and pass it through; the macOS `mountedViews` call sites become `projectsTab()` etc. and pass nothing. `calendarTab` stays a property (Mac tab, and the Today placeholder until spec 03). `todoTab` keeps passing `undoCenter` and `commands`.
- `perform(_:)`: under `#if os(iOS)`, `.goProjects/.goMeetings/.goTags/.goCalendar` set `browseDestination` and `selectedTab = "browse"`; `#else` keeps the current lines. `.goVault` on iOS: no-op. The `guard !locked || command == .closeWindow` in the `.onChange(of: commands.requestID)` handler stays, so none of this runs while locked.
- `searchTab`: see spec 05 §B for the exact call (it gained two arguments).
- Do not touch the macOS branch of `shellContent`, `mountedViews` (beyond the three `()` call sites), `topTabBar`, `ribbon`, `lockScreen`, `lock()`, `unlock()`, the `.task(id: appLockEnabled)` block, `launchLockChecked`, the `scenePhase` handler, the palette sheet or the Meetings-linker `.task` line (~`:186`).

### BrowseView (new, `App/Shell/BrowseView.swift`, whole file `#if os(iOS)`)

```swift
enum BrowseDestination: Hashable { case projects, meetings, tags, calendar }

struct BrowseView: View {
    @Binding var destination: BrowseDestination?
    let model: NotesModel
    let indexService: VaultIndexService
    var onQuickAdd: () -> Void
    var onDailyNote: () -> Void
    var openDailyNote: (Date) -> Void          // for the pushed CalendarView
    @State private var showingTrash = false
    @State private var showingSettings = false
}
```
`NavigationStack { List { … }.navigationTitle("Browse").settingsButton().navigationDestination(isPresented: calendarShown) { CalendarView(openDailyNote: openDailyNote, embedded: true) } }` where `calendarShown = Binding(get: { destination == .calendar }, set: { if !$0 { destination = nil } })`. Rows use `DS.Typography.rowTitle` and `DS.Spacing` (06 §1); no fixed heights. `import DesignKit` in the new file.
- Section "Browse": rows Projects (`calendar.day.timeline.left`), Meetings (`person.3`), Tags (`number`), Calendar (`calendar`): plain `Button` rows that set `destination`, each `Label(title, systemImage:)` with a trailing `chevron.right` in `.tertiary` marked `.accessibilityHidden(true)`. Buttons, not `NavigationLink`: for the three split views nothing is pushed (the shell swaps the view); Calendar is pushed by the `navigationDestination` above. A plain `Button` in a `List` is one of the two row forms 06 §1 allows; `RowButton` is the other and is not needed here (it exists for rows outside a `List`). Give each row button `.foregroundStyle(.primary)` so the labels do not take the accent tint.
- Section "Actions": "New Task…" (`plus.circle`) → `onQuickAdd`; "Today's Daily Note" (`calendar`) → `onDailyNote`; "Trash…" (`trash`) → `showingTrash` + `.sheet { TrashSheet(model: model, indexService: indexService) }`.
- Section "App": "Settings…" (`gearshape`) → `showingSettings` + `.sheet { SettingsView() }` (the gear stays in the nav bar; the row makes Settings discoverable).

### Browse back (amended, 06 §4) — new `App/Shell/BrowseBackButton.swift`

Calendar is a real push, so it gets the system back button and the edge swipe for free. `CalendarView` gains `var embedded = false`; its iOS `body` becomes `if embedded { inner.navigationTitle("Calendar").navigationBarTitleDisplayMode(.inline).settingsButton() } else { NavigationStack { inner.navigationTitle("Calendar").settingsButton() } }`.

Projects, Meetings and Tags are swapped in place (they are `NavigationSplitView`s):

```swift
extension View {
    /// iOS, `action` non-nil: a leading "‹ Browse" nav-bar button, plus a 20 pt strip on the leading
    /// edge whose rightward drag (≥ 60 pt, < 40 pt vertical) calls `action`, so the edge swipe still
    /// goes back. macOS, or nil: returns `self`.
    @ViewBuilder func browseBackButton(_ action: (() -> Void)?) -> some View
}
```
iOS body: `.toolbar { ToolbarItem(placement: .topBarLeading) { Button(action: action) { Label("Browse", systemImage: "chevron.backward").labelStyle(.titleAndIcon) } } }` `.overlay(alignment: .leading) { Color.clear.frame(width: 20).contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 20).onEnded { v in if v.translation.width > 60, abs(v.translation.height) < 40 { action() } }).accessibilityHidden(true) }`.
Applied to the **sidebar column's content**, next to `.settingsButton()`: `ProjectsView.swift` ~`:25-26`, `MeetingsView.swift` ~`:99-100`, `TagsView.swift` ~`:52-53`. Because it sits on the sidebar column, the strip is on screen only at the destination's root; once a detail is pushed, the system's own edge swipe pops it as today. Each of the three views gains `var onBrowseBack: (() -> Void)? = nil` (stored property with a default so existing call sites compile unchanged).

**Device gate (Robert):** at each destination's root, swipe from the left edge → Browse list; inside a pushed detail, the same swipe pops to the destination's list and a second one goes to Browse; a row's leading swipe action (where one exists) still works when started more than 20 pt from the edge. If this feels wrong, the fallback is 06 §4's "embedded" refactor, written as its own spec (07); do not start it without Robert's call.

### "Tasks" title (`TodoView.swift`)

`private static let title: String = { #if os(iOS) "Tasks" #else "To-Do" #endif }()`; both `.navigationTitle("To-Do")` lines use it. The Settings "To-Do" pane keeps its name.

### Quick Add sheet extraction (amended, 06 §7) — new `App/Todo/QuickAddSheet.swift`

Move `quickAddSheet` + `submitQuickAdd` (`TodoView.swift`, symbols `quickAddSheet` and `submitQuickAdd`) into:

```swift
struct QuickAddSheet: View {
    let service: VaultIndexService
    @Binding var isPresented: Bool
    @State private var text = ""
    @State private var destination = "Inbox.md"
}
```
- **macOS body** = `quickAddSheet` exactly as it stands on `ui/program` (A5 already changed its sizing): "Quick Add" headline, `TextField`, "Add to" `Picker` over `service.projects()` + Inbox, the help line, Cancel / Add Task, `.padding(20).sheetFrame(minWidth: 420).presentationDetents([.medium, .large])`.
- **iOS body**: `NavigationStack { Form { TextField(…, axis: .vertical); Picker("Add to", …); Section footer = the help line } .navigationTitle("New Task").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") … }; ToolbarItem(placement: .confirmationAction) { Button("Add") … .disabled(text is blank) } } }.presentationDetents([.medium, .large])` (the detents A5 introduced; never a fixed height). The text field is focused on appear (`@FocusState`).
- Copy, both platforms: placeholder `email dean tomorrow !p1 #admin`; help line unchanged ("Natural dates work (tomorrow, friday, jul 20) — or tokens: >date  !p1–p4  #label  &every 3 days"). The toolbar button's `.help` in `TodoView` (~`:133`) gets the same `!p1`.
- Behaviour identical: destination `Inbox.md` → `service.quickAdd(input)`, otherwise `service.addTask(to:input:)`; the sheet closes before the write. Haptics (below) go inside `submit`.

`TodoView` presents `QuickAddSheet(service: service, isPresented: $showingQuickAdd)` and drops its `quickAddText`/`quickAddDestination` states. **`showingQuickAdd` stays a `@State` of `TodoView`**: A6's `commandTargets` reads it. Do not touch `commandTargets`, `publishTaskCommandState`, `performTaskCommand`, `handleListKey`, the `.onKeyPress`/`.onDeleteCommand` lines, `deleteTasks`/`performDelete`/`restoreDeleted`, `.undoToast(undoCenter)` or the batch-delete `confirmationDialog` (A4, A6, A7).

### Haptics (new, `App/Shell/Haptics.swift`)

```swift
enum Haptics {
    enum Kind { case success, warning, impact, selection }
    static let enabledKey = "hapticsEnabled"                 // absent = true
    static var isEnabled: Bool { (UserDefaults.standard.object(forKey: enabledKey) as? Bool) ?? true }
    @MainActor static func play(_ kind: Kind)                 // iOS: UINotificationFeedbackGenerator (.success/.warning),
                                                              // UIImpactFeedbackGenerator(.light), UISelectionFeedbackGenerator;
                                                              // guard isEnabled; macOS: empty body.
}
```
Call sites in this spec (all in `TodoView.swift` and `QuickAddSheet.swift`; `TaskRow.swift` is not edited):
- `TodoView.completeWithFade` → `Haptics.play(.success)` **after** `await service.toggle(task)` returns (a stamp that did not happen must not feel like one). A2 left the animation and the write here, so this is still the one place; every `.list` row's circle, leading swipe and VoiceOver "Complete" action reach it through `TaskRow.Actions.toggle`.
- Reschedule → `.impact` after the write returns, in the `reschedule:` closure of the `TaskRow.Actions` built in `TodoView.row`: `reschedule: { task, due in Task { await service.reschedule(task, due: due); Haptics.play(.impact) } }`. That one closure serves the trailing "Tomorrow" swipe, the context menu's Reschedule › Today / Tomorrow / No Date and VoiceOver's "Due Tomorrow", so all of them get the same light tap (the pre-Track A "Snooze to Tomorrow" item no longer exists; 06 §15.1). Leave `alternateViewActions` (Board/Agenda/Matrix), `batchBar` and A6's `rescheduleTasks` without haptics.
- `QuickAddSheet.submit` → `.success` when the write returns `true`, `.warning` on `false`.
- Reduce Motion: `@Environment(\.accessibilityReduceMotion)` in `TodoView`; when true, `completeWithFade` **and A6's `completeTasks(_:)`** insert into `completingIds` without `withAnimation` (the 400 ms delay stays: it is the write debounce, not decoration). `completeTasks` gets no haptic (it is the Mac menu/keyboard path). Do not add a third completion path.

### Settings (`SettingsView.swift`, iOS only, inside `generalPane` under `#if os(iOS)`, after "About")

```swift
@AppStorage(AppShell.launchTabKey) private var launchTab = "today"
@AppStorage(Haptics.enabledKey) private var hapticsEnabled = true
…
Section {
    Picker("Open on", selection: $launchTab) {
        Text("Notes").tag("notes"); Text("Tasks").tag("todo"); Text("Today").tag("today"); Text("Browse").tag("browse")
    }
} header: { Text("Launch") } footer: {
    Text("The tab Notetaker shows when it starts. Opening the app from a widget or a link goes straight to that item instead.")
}
Section { Toggle("Haptic feedback", isOn: $hapticsEnabled) } header: { Text("Feedback") } footer: {
    Text("Also follows iOS Settings › Sounds & Haptics › System Haptics.")
}
```

### Task detail on iPhone (amended, 06 §5) — `App/Todo/TaskDetailView.swift`

All five call sites present the same view, so the phone layout lives inside it. The Mac window keeps its layout and its footer.

- **Labels (both platforms, invisible):** `Picker("Priority", …)`, `Picker("Kind", …)`, `Toggle("Milestone", …)`, each keeping `.labelsHidden()`; `datePickerRow` gains a first parameter `_ label: String` ("Due date" / "Start date") passed to `DatePicker(label, …)`. Track A3 did none of these four (it labelled only the complete circle), so all four are this spec's.
- **Dirty state (both platforms compile it):**

```swift
@State private var loadedExtras = TaskExtrasStore.Extras()      // set in load() next to `extras = …`
private var isDirty: Bool    // true when saveLine would rewrite something or extras != loadedExtras
```
  `isDirty` mirrors the conditions in `saveLine` exactly (title trimmed and non-empty ≠ `base.text`; `dueDate`/`startDate` as ISO ≠ `base.dueDate`/`base.startDate`; `priority`; assignee trimmed, `@` stripped ≠ `base.assignee ?? ""`; kind; milestone vs `labels.contains("milestone")`), with `base = baseline`; false when `baseline == nil`.
- **Reload guard:** in `load()`, return early when `isDirty && task?.id == taskId` so a `tasksVersion` bump (iCloud sync, another surface) does not wipe staged edits; the next save still goes through `rewriteTaskLine`'s drift protection.
- **iOS body:** wrap the existing `Group` in `NavigationStack { … .navigationTitle("Task").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { isDirty ? (confirmingDiscard = true) : dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Save") { saveAndExit(task) }.disabled(extrasStore.state == .loading) } } }` with `.interactiveDismissDisabled(isDirty)` and `.confirmationDialog("Discard changes?", isPresented: $confirmingDiscard, titleVisibility: .visible) { Button("Discard Changes", role: .destructive) { dismiss() }; Button("Keep Editing", role: .cancel) {} }`. `saveAndExit` is the current "Save & Exit" closure (~`:321-338`, in `footer`) moved into a private func and called from both the Mac footer button and the iOS toolbar button.
- **iOS footer:** not shown (`#if os(macOS)` around `Divider()` + `footer(task)`); `saveState`, when non-nil, is a `.caption` `.secondary` line at the bottom of the scroll content instead.
- **Hit targets (iOS):** the complete circle's label image (~`:115-127`) gets `.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())` under `#if os(iOS)`. **Keep A3's `.accessibilityLabel(task.checked ? "Reopen" : "Complete")`** and add no second label (the same words `TaskRow` uses; the first version of this spec said "Reopen task" / "Complete task", 06 §15.1). The Priority segmented control drops `.frame(maxWidth: 260)` (~`:160`) on iOS so it can use the row.
- **A lock discards staged edits.** With App Lock on, a lock tears the sheet down with the shell (A3), `isDirty` or not; `.interactiveDismissDisabled` cannot prevent that and must not try to. Accepted (06 §15.3 C2).

### Calendar header at 375 pt (amended, 06 §6) — `App/Calendar/CalendarView.swift`

`header` gets an iOS branch; the macOS `HStack` (~`:69-100`, with A3's `IconLabel` arrows and labelled picker) is unchanged under `#if os(macOS)`.

```swift
#else
private var header: some View {
    VStack(spacing: DS.Spacing.s) {                        // DesignKit, specs/ux-foundation/01-designkit.md
        HStack {
            IconButton(isWeek ? "Previous week" : "Previous day", systemImage: "chevron.left") { step(-1) }
            Text(titleText).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
            IconButton(isWeek ? "Next week" : "Next day", systemImage: "chevron.right") { step(1) }
        }
        HStack {
            Picker("Range", selection: $rangeMode) { Text("Day").tag("day"); Text("Week").tag("week") }
                .pickerStyle(.segmented).frame(maxWidth: 200)
            Spacer(minLength: DS.Spacing.s)
            Button("Today") { anchor = calendar.startOfDay(for: Date()) }
            IconButton("Open daily note", systemImage: "note.text") { openDailyNote(anchor) }
        }
    }
    .padding(.horizontal, DS.Spacing.l).padding(.vertical, DS.Spacing.s)
    .background(DS.Colors.surfaceHeader)
}
#endif
```
No fixed widths. `IconButton(_ title:systemImage:help:size:density:tint:action:)` is A1's (`Packages/DesignKit/Sources/DesignKit/IconButton.swift`; labelled, 44 pt on iOS at the default density, `.plain` style, `.secondary` unless `tint:` is given — pass `tint: .accentColor` for the two arrows and the daily-note button so they read as controls). `DS.Spacing.s` = 8, `.l` = 16; `DS.Colors.surfaceHeader` is what the Mac header already uses. The nav title stays "Calendar". A3's labelled Mac header moves, byte-identical, into the `#if os(macOS)` branch. Leave `row` (A5's stacked layout and A3's `.onTapGesture` + button trait) alone.

## Acceptance criteria

0. Lock composition: `grep -n 'if locked' App/Shell/AppShell.swift` still shows the one `ZStack` branch in `body`; `git diff origin/ui/program -- App/Shell/AppShell.swift` shows no change to `lockScreen`, `lock()`, `unlock()`, the `scenePhase` handler or the `.task(id: appLockEnabled)` block, and `browseDestination` is declared on `AppShell`. Phone, App Lock on: after the grace period the lock screen shows no tab bar and VoiceOver finds nothing but the lock screen; after Face ID the tab and the Browse destination are the ones left; a Quick Add / Trash / Settings / task-detail sheet that was open is gone. Fresh launch with App Lock on and Launch = Today: lock screen first, then Today.
1. Phone: tab bar = Notes · Tasks · Today · Browse (+ Search). Projects, Meetings and Tags open with "‹ Browse" and the gear; Calendar is pushed with the system back button; back returns to the list by button and by edge swipe (gate above); re-tapping the Browse tab while inside a destination returns to the list; the destination is remembered across a tab switch.
2. Every row of the destination mapping table in `00-overview.md` works on the phone, including the Trash and Settings rows and Browse › New Task… opening Quick Add on the Tasks tab.
3. Tasks tab title "Tasks"; Mac title "To-Do" in both the tab and the detail (`grep -n '"To-Do"' App/Todo/TodoView.swift` returns only the `#else` branch of the constant).
4. Haptics fire for complete / Tomorrow / Quick Add success on the phone and stop when the toggle is off; `Haptics.play` compiles to a no-op on macOS; Reduce Motion on → no fade animation, same file write.
5. Quick Add via ⇧⌘N (Mac), the Tasks toolbar button, the sidebar icon, the ribbon/palette signal and Browse › New Task… all show the same sheet and write the same line (every token preserved, as Phase 1 spec 03). On the phone the sheet has Cancel/Add in its nav bar and nothing clips at AX3. `grep -n 'height(200)' App/Todo/*.swift` returns nothing (already true since A5; it must stay true). `grep -n 'showingQuickAdd' App/Todo/TodoView.swift` still shows the `@State` and A6's `commandTargets` guard.
6. Launch tab: a fresh install opens on Today; Settings › General › Launch › Open on = Notes, kill the app, relaunch → Notes; same for Tasks and Browse; a garbage value (`defaults write … ui.launchTab zzz`) opens Today. `grep -n 'launchTabKey' App/Shell/*.swift` shows `AppShell.swift` and `SettingsView.swift` only.
7. Task detail on the phone: nav bar Cancel and Save; editing any field then swiping the sheet down does not dismiss; Cancel asks "Discard changes?"; Save writes the line and closes; with a field edited, a change arriving from the Mac does not reset the form. Mac task window looks and behaves as before (footer with Cancel / Save / Save & Exit).
8. Browse › Calendar at 375 pt (iPhone SE/mini or Display Zoom): nothing truncated or squeezed in the header in Day and Week; the Mac header is unchanged (`git diff` shows the old `HStack` only moved under `#if os(macOS)`).
9. Accessibility (06 §2): `grep -n 'onTapGesture' App/Shell/BrowseView.swift App/Shell/BrowseBackButton.swift App/Todo/QuickAddSheet.swift` returns nothing; VoiceOver reads every Browse row, "Browse, back button" (or "Browse, button"), the calendar header's four controls and the task-detail pickers by name ("Priority", "Kind", "Milestone", "Due date", "Start date"); at AX3 the Browse list, Quick Add and task detail scroll and no primary action (Add, Save, Cancel, back) is truncated.
10. macOS branch of `AppShell.swift` unchanged (`git diff origin/ui/program` shows edits only under `#else`/`#if os(iOS)`, the `onBrowseBack` parameters and their three `()` call sites in `mountedViews`, `tabSelection`, `browseDestination`, and the two static constants). The Mac's Task menu (A6), task delete + Undo (A4) and App Lock closing the Task/Settings windows (A3) behave as before. `git diff --stat origin/ui/program -- Packages/DesignKit App/Todo/Components` is empty. CI green on the draft PR into `ui/program` (`build-and-test`, `format`, `linux-packages`); Robert runs `scripts/verify.sh 3 --install`.

## Files expected to change

`App/Shell/AppShell.swift`, `App/Shell/BrowseView.swift` (new), `App/Shell/BrowseBackButton.swift` (new), `App/Shell/Haptics.swift` (new), `App/Shell/SettingsView.swift` (two iOS sections), `App/Todo/TodoView.swift`, `App/Todo/QuickAddSheet.swift` (new), `App/Todo/TaskDetailView.swift`, `App/Projects/ProjectsView.swift`, `App/Todo/MeetingsView.swift`, `App/Notes/TagsView.swift` (one property + one modifier each), `App/Calendar/CalendarView.swift` (`embedded`, iOS header).
Must NOT touch: `NotesView.swift` (02), `VaultIndexService.swift` (05, 04), `Widgets/`, `project.yml`, any package (including `Packages/DesignKit`), `ShellCommands.swift` (no new commands this phase), `App/Todo/Components/` (`TaskRow.swift`, `DueDateLabel.swift`: Track A owns them; use, do not edit), `App/Shell/AuxiliaryWindowCloser.swift`, and in `AppShell.swift` the lock code named above.

## Test plan

No package logic. Builder: CI green plus the greps and diffs in acceptance 0, 3, 5, 6, 9, 10. Robert: device walk-through of acceptance 0–9 (the phone checklist in `00-overview.md` covers them), `verify.sh`; Mac regression: ⌘1–⌘6 still land on the six tabs, ⇧⌘N still opens Quick Add from any tab with the destination picker, the Task window saves.

## Non-goals

Today's content (03), Search content (05), deep links (04), a command palette on iOS, iPad-specific layouts, animating the Browse swap, a "More" tab, changing the macOS shell, a Settings redesign, converting task detail to a `Form`, resolving dependency ids to task text (audit D4), "Last used tab" as a launch option.

## Builder model

sonnet. Step 1 (device proof of the five-tab layout) is the first commit; report it and keep going. The riskiest part is `browseBackButton`'s edge strip and the `nil, .calendar` branch sharing one `BrowseView`; keep both exactly as written.
