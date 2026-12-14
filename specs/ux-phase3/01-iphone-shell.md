# 01 — iPhone shell: four tabs + Search, Browse, launch tab, haptics, Quick Add sheet, task detail, calendar header

> **Re-verified 2026-12-14 at `990f0f0`.** Every file:line below was re-checked against `main` @ `990f0f0`; none had moved (the only change to `AppShell.swift` since `c7aa738` is `MeetingNotesLinker.shared` at `:34`). **These numbers are pre-Track A.** Track A (specs/ux-foundation) lands first and rewrites task rows, delete paths, fixed sizes and icon helpers in `TodoView.swift`, `SettingsView.swift`, `CalendarView.swift` and `TaskDetailView.swift`; find each site by the symbol named next to the number, not by the number.
> **Amended 2026-12-14** by `06-amendments.md` §1 (build on Track A), §2 (accessibility acceptance), §3 (launch tab), §4 (Browse back), §5 (task detail), §6 (calendar header), §7 (Quick Add sheet). Amended passages are marked.

## Goal

The phone shows Notes · Tasks · Today · Browse plus the system Search tab, and opens on the tab chosen in Settings (default Today). Projects, Meetings and Tags move under Browse with a back button; Calendar is pushed from Browse; Trash, Settings, Quick Add and the daily note get Browse rows. A `Haptics` helper exists with its first call sites and a Settings toggle. The Quick Add sheet becomes a reusable view so Today (spec 03) can present it. Task detail gets a phone layout, and the calendar header fits 375 pt. macOS is untouched.

## Verified findings

- iOS shell is a `TabView(selection:)` with six `Tab(…, value:)` entries and `.tabViewStyle(.sidebarAdaptable)` (`App/Shell/AppShell.swift:288-310`). Tab ids are strings; `restoredTab()` returns `"notes"` on iOS (`:67-75`). `perform(_:)` maps `.goProjects/.goMeetings/.goCalendar/.goTags` to `selectedTab` (`:212-218`); nothing sends those on iOS today, but the mapping must still compile and do something sensible.
- Each destination view owns its navigation container and a gear: `ProjectsView` (`NavigationSplitView`, `.navigationTitle("Projects").settingsButton()`, `App/Projects/ProjectsView.swift:19-25`, selection `selectedId` `:14`), `MeetingsView` (`App/Todo/MeetingsView.swift:74-98`, selection `selectedPerson` `:16`), `TagsView` (`App/Notes/TagsView.swift:48-52`), `CalendarView` (iOS `NavigationStack { inner.navigationTitle("Calendar").settingsButton() }`, `App/Calendar/CalendarView.swift:32-35`). `settingsButton()` is an iOS `.toolbar` item + sheet (`App/Shell/SettingsButton.swift`). The three split views cannot be nested in a `NavigationStack`; `CalendarView`'s `inner` (`:41-58`) is a plain `VStack` and can be pushed.
- `TodoView` title is `"To-Do"` twice (`App/Todo/TodoView.swift:112,116`); the Quick Add sheet is `quickAddSheet` (`:561-591`) + `submitQuickAdd()` (`:593-605`) over `@State quickAddText/quickAddDestination/showingQuickAdd` (`:17-19`), opened by the toolbar button (`:124`), the sidebar icon (`:233`) and `quickAddSignal` (`:142-144`). `service.quickAdd` returns `Bool` (`VaultIndexService.swift:535`, `@discardableResult`); the result is ignored today. The sheet has a fixed `.presentationDetents([.height(200)])` (`:590`) and its placeholder says `p1` while its help line says `!p1–p4` (`:565`, `:574`).
- Completion UX: `completeWithFade` (`:618-628`) animates `completingIds` then awaits `service.toggle`. Swipe actions (`:770-790`) call `service.reschedule(task, due: Self.tomorrowISO())` and `service.deleteTask`. No haptic or `sensoryFeedback` anywhere in the repo.
- Trash sheet is `TrashSheet(model:indexService:)` (`NotesView.swift:309-311`); Settings is `SettingsView()` presented as a sheet on iOS; the iOS Settings list is `paneLink` rows (`SettingsView.swift:130-153`) and `generalPane` has "About" and "Notes list" sections (`:311-335`).
- `AppShell.show(_:thenSignal:)` (`:248-258`) switches tab then raises a signal after the tab mounts; on iOS all tabs stay mounted, so the delay is harmless.
- `TaskDetailView` (`App/Todo/TaskDetailView.swift`) is one view for the Mac window and the iOS sheet (five call sites: `TodoView.swift:156`, `NotetakerApp.swift:70`, `MeetingsView.swift:146`, `TagsView.swift:530`, `ProjectsView.swift:186`). Body = `ScrollView { form }` + `Divider` + `footer` (`:36-57`); `footer` holds Cancel / Save / Save & Exit (`:322-353`). Controls with empty labels: `Picker("", …)` Priority `:148` and Kind `:163`, `Toggle("", …)` Milestone `:183`, `DatePicker("", …)` `:417-418`. It reloads the whole form on every `tasksVersion` bump (`.task(id:)` `:56`). The staged-field diff that decides what is written is in `saveLine` (`:363-405`); `baseline` is the loaded record (`:25`, `:76`). `TaskExtrasStore.Extras` is `Equatable` (`TaskExtrasStore.swift:12`).
- `CalendarView.header` (`CalendarView.swift:66-93`) is one `HStack`: ‹ · Today · › · segmented Day/Week at a fixed 120 pt (`:80`) · title (`lineLimit(1)`) · Spacer · "Daily Note" with icon. Minimum content is about 420 pt; a 375 pt phone has 343 pt after padding.

## Design

### Step 1 — prove the five-tab layout on the device (gate)

Before Browse exists: change only the iOS `TabView` to Notes · Tasks · Today (content: `calendarTab` for now) · Browse (content: `Text("Browse")`) · `Tab("Search", systemImage: "magnifyingglass", value: "search", role: .search) { searchTab }` (spec 05's view). **The builder cannot run this** (no Xcode on ClaudeBox): push it as the first commit of the branch, get CI green, and ask Robert to install that commit. Pass = five tabs render, Search shows the system search field, switching works. If `role: .search` misbehaves on this SDK, fall back to a plain fifth tab and record it in PROGRESS; nothing downstream depends on the role. Continue with the rest of the spec while waiting; do not design around a failure that has not been reported.

### AppShell (iOS branch only)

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

- `@State private var browseDestination: BrowseDestination?` (enum in `BrowseView.swift`: `projects, meetings, tags, calendar`). `tabSelection` is a `Binding<String>` whose setter does `if newValue == "browse", selectedTab == "browse" { browseDestination = nil }` then `selectedTab = newValue` (re-tap pops to the list; macOS keeps using `$selectedTab`).
- `todayTab`: `private var todayTab: some View { calendarTab }` with a `// spec ux-phase3/03 replaces this with TodayView` comment.
- **Launch tab (amended, 06 §3).** Add `static let launchTabKey = "ui.launchTab"` (internal, next to `selectedTabKey` `:61`) and `static let launchTabs = ["notes", "todo", "today", "browse"]`. `restoredTab()` gets an iOS branch; the macOS branch and the final `return "notes"` for macOS are unchanged:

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
  The value is read once, when `@State selectedTab` is created (`:20`); nothing writes it from the shell. iOS does not remember the last tab across a cold start: a warm resume keeps whatever tab was showing, a cold start opens the launch tab, and a deep link (spec 04) overrides it for that launch. `browseDestination` is not persisted. Search is not offered as a launch tab.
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
  Turn the existing `projectsTab`/`meetingsTab`/`tagsTab` properties (`:333-380`) into functions with `onBrowseBack: (() -> Void)? = nil` and pass it through; the macOS `mountedViews` call sites pass nothing. `calendarTab` stays a property (Mac tab, and the Today placeholder until spec 03).
- `perform(_:)`: under `#if os(iOS)`, `.goProjects/.goMeetings/.goTags/.goCalendar` set `browseDestination` and `selectedTab = "browse"`; `#else` keeps the current lines. `.goVault` on iOS: no-op.
- `searchTab`: see spec 05 §B for the exact call (it gained two arguments).
- Do not touch the macOS `shellContent`, `mountedViews`, `topTabBar`, `ribbon`, the lock screen, the palette sheet or the Meetings-linker `.task` line (`:166`).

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
`NavigationStack { List { … }.navigationTitle("Browse").settingsButton().navigationDestination(isPresented: calendarShown) { CalendarView(openDailyNote: openDailyNote, embedded: true) } }` where `calendarShown = Binding(get: { destination == .calendar }, set: { if !$0 { destination = nil } })`. Rows use `DS.Typography.rowTitle` and `DS.Spacing` (06 §1); no fixed heights.
- Section "Browse": rows Projects (`calendar.day.timeline.left`), Meetings (`person.3`), Tags (`number`), Calendar (`calendar`): plain `Button` rows that set `destination`, each `Label(title, systemImage:)` with a trailing `chevron.right` in `.tertiary` marked `.accessibilityHidden(true)`. Buttons, not `NavigationLink`: for the three split views nothing is pushed (the shell swaps the view); Calendar is pushed by the `navigationDestination` above.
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
Applied to the **sidebar column's content**, next to `.settingsButton()`: `ProjectsView.swift:24-25`, `MeetingsView.swift:97-98`, `TagsView.swift:51-52`. Because it sits on the sidebar column, the strip is on screen only at the destination's root; once a detail is pushed, the system's own edge swipe pops it as today. Each of the three views gains `var onBrowseBack: (() -> Void)? = nil` (stored property with a default so existing call sites compile unchanged).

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
- **macOS body** = the sheet as it stands on `main` when the builder starts (Track A5 may already have touched its sizing): `TextField`, "Add to" `Picker` over `service.projects()` + Inbox, Cancel / Add Task, `.sheetFrame(minWidth: 420)`.
- **iOS body**: `NavigationStack { Form { TextField(…, axis: .vertical); Picker("Add to", …); Section footer = the help line } .navigationTitle("New Task").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") … }; ToolbarItem(placement: .confirmationAction) { Button("Add") … .disabled(text is blank) } } }.presentationDetents([.medium, .large])`. No `.height(200)`. The text field is focused on appear (`@FocusState`).
- Copy, both platforms: placeholder `email dean tomorrow !p1 #admin`; help line unchanged ("Natural dates work (tomorrow, friday, jul 20) — or tokens: >date  !p1–p4  #label  &every 3 days"). The toolbar button's `.help` in `TodoView` (`:127`) gets the same `!p1`.
- Behaviour identical: destination `Inbox.md` → `service.quickAdd(input)`, otherwise `service.addTask(to:input:)`; the sheet closes before the write. Haptics (below) go inside `submit`.

`TodoView` presents `QuickAddSheet(service: service, isPresented: $showingQuickAdd)` and drops its `quickAddText`/`quickAddDestination` states.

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
Call sites in this spec: `TodoView.completeWithFade` → `Haptics.play(.success)` **after** `await service.toggle(task)` returns (a stamp that did not happen must not feel like one); swipe "Tomorrow" and context "Snooze to Tomorrow" → `.impact` after `reschedule` returns; `QuickAddSheet.submit` → `.success` when the write returns `true`, `.warning` on `false`. Reduce Motion: `@Environment(\.accessibilityReduceMotion)`; when true, `completeWithFade` sets `completingIds` without `withAnimation` (the 400 ms delay stays: it is the write debounce, not decoration). If Track A2 moved the completion animation into `TaskRow`, put the haptic at the call that awaits `service.toggle`, wherever that now is; do not add a second completion path.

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

- **Labels (both platforms, invisible):** `Picker("Priority", …)`, `Picker("Kind", …)`, `Toggle("Milestone", …)`, each keeping `.labelsHidden()`; `datePickerRow` gains a first parameter `_ label: String` ("Due date" / "Start date") passed to `DatePicker(label, …)`. Skip any of these Track A3 already did.
- **Dirty state (both platforms compile it):**

```swift
@State private var loadedExtras = TaskExtrasStore.Extras()      // set in load() next to `extras = …`
private var isDirty: Bool    // true when saveLine would rewrite something or extras != loadedExtras
```
  `isDirty` mirrors the conditions in `saveLine` exactly (title trimmed and non-empty ≠ `base.text`; `dueDate`/`startDate` as ISO ≠ `base.dueDate`/`base.startDate`; `priority`; assignee trimmed, `@` stripped ≠ `base.assignee ?? ""`; kind; milestone vs `labels.contains("milestone")`), with `base = baseline`; false when `baseline == nil`.
- **Reload guard:** in `load()`, return early when `isDirty && task?.id == taskId` so a `tasksVersion` bump (iCloud sync, another surface) does not wipe staged edits; the next save still goes through `rewriteTaskLine`'s drift protection.
- **iOS body:** wrap the existing `Group` in `NavigationStack { … .navigationTitle("Task").navigationBarTitleDisplayMode(.inline).toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { isDirty ? (confirmingDiscard = true) : dismiss() } }; ToolbarItem(placement: .confirmationAction) { Button("Save") { saveAndExit(task) }.disabled(extrasStore.state == .loading) } } }` with `.interactiveDismissDisabled(isDirty)` and `.confirmationDialog("Discard changes?", isPresented: $confirmingDiscard, titleVisibility: .visible) { Button("Discard Changes", role: .destructive) { dismiss() }; Button("Keep Editing", role: .cancel) {} }`. `saveAndExit` is the current "Save & Exit" closure (`:331-347`) moved into a private func and called from both the Mac footer button and the iOS toolbar button.
- **iOS footer:** not shown (`#if os(macOS)` around `Divider()` + `footer(task)`); `saveState`, when non-nil, is a `.caption` `.secondary` line at the bottom of the scroll content instead.
- **Hit targets (iOS):** the complete circle (`:115-126`) gets `.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())` and `.accessibilityLabel(task.checked ? "Reopen task" : "Complete task")`; the Priority segmented control drops `.frame(maxWidth: 260)` on iOS so it can use the row.

### Calendar header at 375 pt (amended, 06 §6) — `App/Calendar/CalendarView.swift`

`header` gets an iOS branch; the macOS `HStack` (`:67-92`) is unchanged under `#if os(macOS)`.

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
No fixed widths. `IconButton(_ title:systemImage:help:size:density:tint:action:)` is A1's (labelled, 44 pt on iOS at the default density). The nav title stays "Calendar". Track A3 also edits `header` (labels on the Mac buttons); keep its Mac changes inside the `#if os(macOS)` branch.

## Acceptance criteria

1. Phone: tab bar = Notes · Tasks · Today · Browse (+ Search). Projects, Meetings and Tags open with "‹ Browse" and the gear; Calendar is pushed with the system back button; back returns to the list by button and by edge swipe (gate above); re-tapping the Browse tab while inside a destination returns to the list; the destination is remembered across a tab switch.
2. Every row of the destination mapping table in `00-overview.md` works on the phone, including the Trash and Settings rows and Browse › New Task… opening Quick Add on the Tasks tab.
3. Tasks tab title "Tasks"; Mac title "To-Do" in both the tab and the detail (`grep -n '"To-Do"' App/Todo/TodoView.swift` returns only the `#else` branch of the constant).
4. Haptics fire for complete / Tomorrow / Quick Add success on the phone and stop when the toggle is off; `Haptics.play` compiles to a no-op on macOS; Reduce Motion on → no fade animation, same file write.
5. Quick Add via ⇧⌘N (Mac), the Tasks toolbar button, the sidebar icon, the ribbon/palette signal and Browse › New Task… all show the same sheet and write the same line (every token preserved, as Phase 1 spec 03). On the phone the sheet has Cancel/Add in its nav bar and nothing clips at AX3. `grep -n 'height(200)' App/Todo/*.swift` returns nothing.
6. Launch tab: a fresh install opens on Today; Settings › General › Launch › Open on = Notes, kill the app, relaunch → Notes; same for Tasks and Browse; a garbage value (`defaults write … ui.launchTab zzz`) opens Today. `grep -n 'launchTabKey' App/Shell/*.swift` shows `AppShell.swift` and `SettingsView.swift` only.
7. Task detail on the phone: nav bar Cancel and Save; editing any field then swiping the sheet down does not dismiss; Cancel asks "Discard changes?"; Save writes the line and closes; with a field edited, a change arriving from the Mac does not reset the form. Mac task window looks and behaves as before (footer with Cancel / Save / Save & Exit).
8. Browse › Calendar at 375 pt (iPhone SE/mini or Display Zoom): nothing truncated or squeezed in the header in Day and Week; the Mac header is unchanged (`git diff` shows the old `HStack` only moved under `#if os(macOS)`).
9. Accessibility (06 §2): `grep -n 'onTapGesture' App/Shell/BrowseView.swift App/Shell/BrowseBackButton.swift App/Todo/QuickAddSheet.swift` returns nothing; VoiceOver reads every Browse row, "Browse, back button" (or "Browse, button"), the calendar header's four controls and the task-detail pickers by name ("Priority", "Kind", "Milestone", "Due date", "Start date"); at AX3 the Browse list, Quick Add and task detail scroll and no primary action (Add, Save, Cancel, back) is truncated.
10. macOS branch of `AppShell.swift` unchanged (`git diff` shows edits only under `#else`/`#if os(iOS)`, the `onBrowseBack` parameters, `tabSelection`, and the two static constants). CI green on the draft PR (`build-and-test`, `format`, `linux-packages`); Robert runs `scripts/verify.sh 3 --install`.

## Files expected to change

`App/Shell/AppShell.swift`, `App/Shell/BrowseView.swift` (new), `App/Shell/BrowseBackButton.swift` (new), `App/Shell/Haptics.swift` (new), `App/Shell/SettingsView.swift` (two iOS sections), `App/Todo/TodoView.swift`, `App/Todo/QuickAddSheet.swift` (new), `App/Todo/TaskDetailView.swift`, `App/Projects/ProjectsView.swift`, `App/Todo/MeetingsView.swift`, `App/Notes/TagsView.swift` (one property + one modifier each), `App/Calendar/CalendarView.swift` (`embedded`, iOS header).
Must NOT touch: `NotesView.swift` (02), `VaultIndexService.swift` (05, 04), `Widgets/`, `project.yml`, any package, `ShellCommands.swift` (no new commands this phase), `App/Todo/Components/TaskRow.swift` (Track A owns it; use it, do not edit it).

## Test plan

No package logic. Builder: CI green plus the greps in acceptance 3, 5, 6, 9. Robert: device walk-through of acceptance 1–9 (the phone checklist in `00-overview.md` covers them), `verify.sh`; Mac regression: ⌘1–⌘6 still land on the six tabs, ⇧⌘N still opens Quick Add from any tab with the destination picker, the Task window saves.

## Non-goals

Today's content (03), Search content (05), deep links (04), a command palette on iOS, iPad-specific layouts, animating the Browse swap, a "More" tab, changing the macOS shell, a Settings redesign, converting task detail to a `Form`, resolving dependency ids to task text (audit D4), "Last used tab" as a launch option.

## Builder model

sonnet. Step 1 (device proof of the five-tab layout) is the first commit; report it and keep going. The riskiest part is `browseBackButton`'s edge strip and the `nil, .calendar` branch sharing one `BrowseView`; keep both exactly as written.
