# A3 — Accessibility: labelled icon controls, real buttons, selection traits, a lock screen that hides the app

Branch `ui/a3-accessibility` · commit prefix `UI A3:` · wave 3 (after A1, A2, A4, A5 have merged) · runs beside A6.

## Scope

1. Every icon-only button and icon-only menu in `App/` gets a short VoiceOver name through DesignKit's `IconButton` / `IconLabel`, and a 44 pt hit area on iOS where the strip has room.
2. The last `.font(.system(size:))` sites in `App/` go (they are all inside the helpers this spec rewrites).
3. Rows that act on `.onTapGesture` become buttons (`RowButton`), or keep the gesture and gain a trait and an action where a `Button` would break `List` selection or drag and drop.
4. Hand-rolled selection (tab bar, note tabs, sidebar rows, tag rows, palette highlight, active format buttons) carries `.isSelected`.
5. While the app is locked, the shell is not in the view tree: VoiceOver, the keyboard and sheets cannot reach note content.
6. Toasts that appear in Notes are announced.

No layout redesign. Where an icon strip cannot fit 44 pt targets on a phone, it stays dense and Track B restructures it (see Non-goals).

All line numbers below are `main` @ `990f0f0`. This spec lands after four others have edited the same files, so **find each site by the symbol name given, not by the number.**

## Verified findings

Lock screen (`App/Shell/AppShell.swift`):

- `:77-83` — `shellContent.overlay { if locked { lockScreen } }`. The shell stays mounted and focused under the overlay: VoiceOver can swipe into it, the Mac editor keeps first responder (typing edits the open note while "locked"), and an iOS sheet presented by a tab sits above the overlay.
- `:28` `@State private var locked = false`; the launch lock is applied by `.task(id: appLockEnabled)` (`:113-118`), which runs after the first frame, so the content is drawn once before the cover appears.
- `:104-107` — shell-scope menu commands run while locked. `:119` — the palette sheet is presented from `body` and lists note titles.
- `:491-510` `lockScreen`: `.regularMaterial` over the content; icon at `.system(size: 42)` (`:497`).
- What already survives a remount of the shell: `selectedTab` (`:20`, `AppShell` state), the open note, tabs and recents (`notesModel`, a `let` on `AppShell` `:15`), the To-Do view mode and density (`@AppStorage`), unsaved editor text (`NotesView.swift:306` `.onDisappear { Task { await model.flushSave() } }`), the command-bus flags (`NotesView.swift:188` publishes `notesTabVisible = false` on disappear, `:1668` true on appear).
- Mac mounts one tab at a time already (`mountedViews` `:319-331`), so every tab view tolerates being unmounted and remounted.

Icon-only controls with no accessibility name (VoiceOver reads the symbol name or the long `.help` string), all fixed-size:

| helper / site | file:line | callers |
|---|---|---|
| `ribbonButton` | `AppShell.swift:475-487`, `.system(size: 15)`, 28 pt frame | `:449-467` (5) |
| `actionIcon` | `NotesView.swift:542-554`, `.system(size: 13)`, 24 pt frame | `:423, :427, :430, :440, :459, :462, :1027, :1030, :1179, :1182, :1211, :1222, :1233, :1242, :1245, :1251` |
| sort menu label | `NotesView.swift:449-455` | |
| `sidebarMoreMenu` label | `NotesView.swift:521-527` | |
| `overflowMenu` label | `NotesView.swift:1092-1098` | |
| AI menu label | `NotesView.swift:1197-1203` | |
| heading menu label | `NotesView.swift:1289-1298` (`:1292` `.system(size: 12, weight: .semibold)`) | |
| insert menu label | `NotesView.swift:1364-1367` | |
| `formatButton` | `NotesView.swift:1387-1406` | every format-bar button |
| `linkButton` | `NotesView.swift:1425-1432` | |
| tab close button | `NotesView.swift:1535-1543` (`:1539` `.system(size: 9, weight: .bold)`) | |
| iOS mode picker images | `NotesView.swift:1150-1152` | |
| `syncBadge` images | `NotesView.swift:2848-2860` (the conflict button at `:2847` is already labelled) | |
| `actionIcon` | `TodoView.swift:277-289`, `.system(size: 13)` | `:233-252` (4) |
| density menu label | `TodoView.swift:262-268` (`:264`) | |
| saved-filter menu label | `TodoView.swift:199-203` | |
| calendar chevrons | `CalendarView.swift:68-73` | |
| Meetings run-through check | `MeetingsView.swift:408-421` | |
| tag-merge wand | `TagsView.swift:186-193` | |
| task-detail check | `TaskDetailView.swift:117-126` (has `.help`, no label) | |

`grep -rn "\.system(size:" App` at `990f0f0`: 12 hits. A1 removes `TaskChips.swift:90`; the other 11 are in the table above plus the lock icon.

Tap-gesture rows (not focusable, no button trait):

| site | file:line | selection today |
|---|---|---|
| saved-search row | `NotesView.swift:715-717` | none |
| title double-click to rename | `NotesView.swift:1023` | n/a |
| note tabs | `NotesView.swift:1531-1556` | capsule fill |
| `tagChipRow` | `NotesView.swift:2340` | `listRowBackground` |
| `tagLabel` | `NotesView.swift:2408` | none |
| `SelectableTag` deselect row | `NotesView.swift:2477` | none |
| folder row expand | `NotesView.swift:2556` | n/a (expands) |
| Mac To-Do sidebar views / saved filters | `TodoView.swift:334-339`, `:346-353` | `listRowBackground` |
| calendar row expand | `CalendarView.swift:223` | n/a (expands) |
| Tags: project rows, note rows | `TagsView.swift:448-450`, `:502-503` | none |

Task rows (`TodoView.swift:679, :725`, `MeetingsView.swift:342`, `ProjectsView.swift:328`, `TagsView.swift:471`) are A2's and are already one accessibility element with named actions by the time this spec starts. `GraphView.swift:90` is a non-goal.

Other:

- `topTabBar` (`AppShell.swift:416-444`) and `CommandPalette.rowView` (`CommandPalette.swift:178-195`) show selection by fill only.
- Meetings sidebar badge (`MeetingsView.swift:84-91`) reads as a bare number.
- Notes toasts (`trashNotice` `NotesView.swift:910-940`, rename notice) appear silently; their timers are the `.task(id:)` blocks at `:816-841`.
- The whole app has 2 accessibility modifiers today (`grep -rn "accessibilityLabel\|accessibilityAddTraits\|AccessibilityNotification" App | wc -l`).

## Design

### Lock screen: replace, do not cover

`AppShell.body` renders **either** the lock screen **or** the shell:

```swift
var body: some View {
    ZStack {
        if locked {
            lockScreen
        } else {
            shellContent
        }
    }
    .onChange(of: scenePhase) { … }      // unchanged
    …
}
```

The `ZStack` is there so the modifier chain (`onChange`, `task`, `sheet`) hangs off a view whose identity does not change with `locked`.

Consequences, all intended:

- Nothing of the vault is in the accessibility tree, the responder chain or the window while locked. Sheets presented by a tab are dismissed with their presenter.
- State that lives in view `@State` of a tab is reset by a lock: the To-Do filter text and multi-selection, list scroll positions, the editor's caret and scroll position, an open sheet's half-typed content (Quick Add, rename). State listed under Verified findings survives. A lock only happens after the grace period in the background (`AppLockPolicy.shouldLock`, default 60 s), so this is the same loss as an app relaunch, which iOS already inflicts after a long background.
- Unsaved editor text is flushed by the existing `onDisappear` (`NotesView.swift:306`); `NotesModel` holds the text, so the note reopens with it.

Rejected: keeping the shell mounted under an opaque cover with `.accessibilityHidden(true)` and `.allowsHitTesting(false)`. It does not take first responder away from the Mac editor and does not cover iOS sheets, which are the two real leaks.

Other lock changes:

- `@State private var locked = UserDefaults.standard.bool(forKey: "appLockEnabled")` — locked from the first frame. Keep the `.task(id: appLockEnabled)` block for the launch lock. Amended after review: turning the setting on mid-session no longer locks at once; it sets `lastUnlocked = Date()` so the grace period starts and Settings stays open (locking there now closes the Settings window, or tears down the iOS Settings sheet, before the grace control can be set).
- Where `locked` becomes true (the `scenePhase` branch and the `.task`), also set `showingPalette = false`.
- The command handler at `:104-107` gains a guard: `guard !locked || command == .closeWindow else { return }`.
- `lockScreen`: background `DS.Colors.surfaceHeader.ignoresSafeArea()` in place of the material rectangle (there is nothing behind it to blur now); icon `.font(.largeTitle).imageScale(.large)` and `.accessibilityHidden(true)`; the title `Text` gets `.accessibilityAddTraits(.isHeader)`; the outer `ZStack` gets `.accessibilityAddTraits(.isModal)`. The Unlock button and the `.task { await unlock() }` are unchanged.

**Step 1b — Mac auxiliary windows close on lock (Robert, 2026-12-14).** macOS only (`#if os(macOS)`). Wherever `locked` becomes `true` (the `scenePhase` branch and the `.task(id: appLockEnabled)` block), call `AuxiliaryWindowCloser.closeAll()`, a new `enum` in `App/Shell/AuxiliaryWindowCloser.swift`:

```swift
#if os(macOS)
import AppKit

/// Closes the windows the app lock does not cover: every Task window
/// (`WindowGroup("Task", id: "task-detail", for: String.self)` in
/// `NotetakerApp.swift:68`) and the Settings window (`Settings {}`, `:83`).
@MainActor
enum AuxiliaryWindowCloser {
    static func closeAll() {
        // No isVisible filter: minimised and ⌘H-hidden windows report false (A3 review).
        for window in NSApp.windows where shouldClose(window) {
            window.close()
        }
    }

    static func shouldClose(_ window: NSWindow) -> Bool {
        let id = window.identifier?.rawValue ?? ""
        return id.hasPrefix("task-detail") || id == "com_apple_SwiftUI_Settings_window"
    }
}
#endif
```

The two identifier spellings are SwiftUI's current convention (scene id prefix for a `WindowGroup`; the fixed Settings identifier), not API. So in **Debug** builds, `closeAll()` also `NSLog`s every window's `identifier` and title before closing (all of `NSApp.windows`, not only visible ones: minimised and ⌘H-hidden windows report `isVisible == false` and must close too). The device check below confirms both windows close; if one does not, the log gives the real identifier to put in `shouldClose`. Do not close by title, and never close the window that hosts `AppShell` (its identifier has neither form). The menu-bar extra is an `NSPanel`-backed window with neither identifier, so it is unaffected. Unsaved edits in an open Task window are lost on lock, the same as on a relaunch (accepted).

Device check (add to the list below): Mac, App Lock on, open a Task window and Settings, then let the app lock → both windows are gone and the vault window shows the lock screen; after unlocking, nothing reopens on its own.

### One rule for icon controls

- An icon-only **button** is `IconButton(title, systemImage:, help:, size:, density:, action:)`.
- An icon-only **menu** uses `IconLabel(title, systemImage:, size:, density:)` as its label, with `.foregroundStyle(.secondary)` on the label where the old one had it, and keeps `.menuIndicator(.hidden)`, `.buttonStyle(.plain)` and its `.help`.
- `title` is the VoiceOver name: two or three words, Title Case, no shortcut, no explanation. `help` keeps today's long tooltip string unchanged.
- A control whose icon shows state says the state in the title when the action flips (Lock Note / Remove Lock) and uses `.accessibilityAddTraits(.isSelected)` when it is a toggle that is on (Focus Mode, Inspector, Select Multiple, active format buttons).

Density:

| strip | density | why |
|---|---|---|
| Mac ribbon | n/a (Mac) | `size: .large` keeps the 28 pt cell |
| Notes sidebar strip (`sidebarActionBar`, `sidebarMoreMenu`, sort menu) | `.dense` | 8 controls + spacing need 380 pt at 44 pt each; an iPhone is 375–440 pt wide. Track B 02 moves most of them into a menu. |
| Notes `noteActionBar` and the daily-note chevrons | `.dense` | up to 9 controls beside the mode picker |
| To-Do sidebar strip, calendar header, everything else | `.standard` | 5 or fewer controls |

`.dense` controls are labelled like the others; only the hit area stays 24 pt on iOS.

### Rows

- A row whose only behaviour is the tap becomes `RowButton(isSelected:action:) { label }`. List modifiers (`listRowBackground`, `contextMenu`, `help`, `tag`) move to the `RowButton`.
- A row that must stay a gesture keeps it and gains, on the same view, `.accessibilityAddTraits(.isButton)` plus what the table below lists. Reasons to stay a gesture: it sits in a `List(selection:)` where a `Button` swallows the row click (`TodoView.swift:67-69` records that failure for this code base), or it is a drag source or drop target.

## Step-by-step changes

Add `import DesignKit` to any file below that lacks it (keep imports sorted).

### `App/Shell/AppShell.swift`

1. `body`, `locked` initial value, palette dismissal, command guard, `lockScreen`: as in Design.
2. `topTabBar`: on the tab `Button`, add `.accessibilityAddTraits(selectedTab == tab.id ? .isSelected : [])` and `.accessibilityLabel(tab.title)`. Keep `.help`.
3. `ribbonButton`: new signature `ribbonButton(_ icon: String, _ title: String, help: String, action: @escaping () -> Void)`; body `IconButton(title, systemImage: icon, help: help, size: .large, action: action)`. Delete the old body. Callers in `ribbon`:

| icon | title | help (unchanged text) |
|---|---|---|
| `square.and.pencil` | New Note | New note |
| `calendar` | Today's Daily Note | Today's daily note |
| `plus.circle` | New Task | New task (Quick Add) |
| `calendar.day.timeline.left` | New Project | New project |
| `command` | Command Palette | Command palette (⌘K) |

### `App/Notes/NotesView.swift`

4. `actionIcon`: new signature

```swift
private func actionIcon(
    _ icon: String, _ title: String, help: String,
    isOn: Bool = false, action: @escaping () -> Void
) -> some View {
    IconButton(title, systemImage: icon, help: help, density: .dense, action: action)
        .accessibilityAddTraits(isOn ? .isSelected : [])
}
```

Every caller passes its existing string as `help:` and adds a title:

| caller (symbol, old line) | title |
|---|---|
| `sidebarActionBar` `:423` | New Note |
| `:427` | Import Document |
| `:430` | Add Files or Folders |
| `:440` | Refresh from iCloud |
| `:459` | Collapse All Folders |
| `:462` | Trash |
| title row / `noteActionBar` `:1027`, `:1179` | Previous Day |
| `:1030`, `:1182` | Next Day |
| `:1211` | Proofread |
| `:1222` | `model.selectedIsLockable ? "Remove Lock" : "Lock Note"` |
| `:1233` | `isProject ? "Remove Project Flag" : "Make Project"` |
| `:1242` | Link Graph |
| `:1245` | Focus Mode, `isOn: focusMode` |
| `:1251` | Inspector, `isOn: showInspector` |

5. The refresh spinner (`:435-438`): add `.accessibilityLabel("Refreshing from iCloud")`.
6. Menu labels → `IconLabel(…, density: .dense).foregroundStyle(.secondary)`:

| menu | systemImage | title |
|---|---|---|
| sort (`:449-455`) | `arrow.up.arrow.down` | Sort Order |
| `sidebarMoreMenu` (`:521-527`) | `ellipsis.circle` | More |
| `overflowMenu` (`:1092-1098`) | `ellipsis.circle` | Note Actions |
| AI (`:1197-1203`) | `sparkles` | AI Actions |

7. Format bar. These keep their 26 × 22 frame (the bar scrolls; resizing it is Track B's), so they get a label, not `IconLabel`:
   - `formatButton`: **signature unchanged** (A6 relies on it). In the body add to the `Button`: `.accessibilityLabel(command.title)` and `.accessibilityAddTraits(isActive ? .isSelected : [])`.
   - `linkButton`: `.accessibilityLabel("Link")`.
   - heading menu: replace `.font(.system(size: 12, weight: .semibold))` with `.font(.caption.weight(.semibold))`; add `.accessibilityLabel("Text Style")` and `.accessibilityValue(selectionContext.headingLevel > 0 ? "Heading \(selectionContext.headingLevel)" : "Body")` to the `Menu`.
   - insert menu: `.accessibilityLabel("Insert")` on the `Menu`.
8. `modePicker`, iOS branch (`:1150-1152`): add `.accessibilityLabel(mode.title)` to the `Image`.
9. `tabStrip`: the capsule becomes a button with the close button beside it, not inside it.

```swift
HStack(spacing: 4) {
    Button {
        if id != model.selectedID {
            model.select(id)
        }
    } label: {
        Text(title(of: id)).font(.callout).lineLimit(1)
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(id == model.selectedID ? .isSelected : [])
    IconButton("Close Tab", systemImage: "xmark", help: "Close tab", size: .small, density: .dense) {
        model.closeTab(id)
    }
    .accessibilityLabel("Close \(title(of: id))")
}
```

   Keep the existing padding, capsule background and `.contentShape(Capsule())` on the `HStack`; delete the `.onTapGesture`. `title(of:)` stands for the existing `URL(fileURLWithPath: id).deletingPathExtension().lastPathComponent` expression: bind it with `let` inside the `ForEach`, do not add a helper unless one already exists. The click target for selecting a tab is now the title text plus its padding: put the horizontal and vertical padding **inside** the button label (leading side) so the whole capsule left of the close button selects.
10. Saved-search rows (`:715-717`): `RowButton { searchText = query } label: { Label(query, systemImage: "magnifyingglass") }` with the `.contextMenu` moved onto it. The section is not inside `List(selection:)`'s tagged rows; if the builder finds the row stops responding on the Mac (see the rule in Design), fall back to the gesture plus `.accessibilityAddTraits(.isButton)` and say so in the PR.
11. Title double-click (`:1023`): keep the gesture; add `.accessibilityAction(named: "Rename") { openRenameFromTitleRow() }` and `.accessibilityAddTraits(.isHeader)` to the same `Text`.
12. Gesture rows that stay gestures:

| site | add |
|---|---|
| `tagChipRow` (`:2340`) | `.accessibilityAddTraits(selectedTag == tag ? [.isButton, .isSelected] : .isButton)` |
| `tagLabel` (`:2408`) | `.accessibilityAddTraits(selectedTag == node.path ? [.isButton, .isSelected] : .isButton)` |
| `SelectableTag` deselect row (`:2477`) | `.accessibilityAddTraits(.isButton)` |
| folder row (`:2556`) | `.accessibilityAddTraits(.isButton)`, `.accessibilityValue(expandedFolders.contains(key) ? "Expanded" : "Collapsed")` |

13. `syncBadge` (`:2848-2860`): `.accessibilityLabel("Uploading to iCloud")`, `"Not downloaded"`, `"Downloading newer version"` on the three images, in that order.
14. Toast announcements. In each existing `.task(id:)` block, directly after its first `guard`, post once:

| block | announcement |
|---|---|
| `.task(id: model.lastTrashed)` | `"Moved to Trash. Undo available."` |
| `.task(id: model.trashFailure)` | the failure string |
| `.task(id: renameToastKey)` | `"Renamed. Undo available."` |
| `.task(id: model.renameFailure)` | the failure string |

   Form: `AccessibilityNotification.Announcement(text).post()` (iOS 17 / macOS 14 API). Do not change the timers. A4's `UndoToast` announces itself inside DesignKit; nothing to add for To-Do.

### `App/Todo/TodoView.swift`

15. `actionIcon`: same new signature as step 4 but `density: .standard` (omit the argument). Callers (`:233-252`):

| caller | title |
|---|---|
| quick add | New To-Do |
| save filter | Save Current Filter |
| logbook | Logbook |
| select mode | `selectionMode ? "Exit Select Mode" : "Select Multiple"`, `isOn: selectionMode` |

16. Density menu label (`:262-268`) → `IconLabel("View Options", systemImage: "rectangle.arrowtriangle.2.inward").foregroundStyle(.secondary)`.
17. Saved-filter menu (`:199-203`): add `.accessibilityLabel("Saved Filters")` and `.accessibilityValue(filterText.isEmpty ? "" : "Filter active")` to the `Menu` (label image unchanged: it sits in the filter field's row).
18. macOS `sidebarLists` (`:330-357`): both row kinds become `RowButton(isSelected: viewMode == mode) { viewModeRaw = mode.rawValue } label: { Label(…) }` (and the saved-filter equivalent with its toggle action). Keep `.listRowBackground(…)` on the `RowButton`; after A1 the fill is `DS.Colors.selectedFill`. This `List` has no `selection:` binding, so buttons work here.

### Other files

19. `App/Calendar/CalendarView.swift` `header` (`:68-73`): the two chevrons become `Button { step(-1) } label: { IconLabel(isWeek ? "Previous Week" : "Previous Day", systemImage: "chevron.left") }` and the mirror; keep `.help`. Do **not** add `.buttonStyle(.plain)` (they are bordered today; keep whatever style the `HStack` gives them).
20. `CalendarView.row` (`:221-227`): keep the gesture (A5 owns this row's layout; do not restructure). Add `.accessibilityElement(children: .combine)`, `.accessibilityAddTraits(.isButton)`, `.accessibilityValue(expanded.contains(key) ? "Expanded" : "Collapsed")` before `.listRowBackground`.
21. `App/Todo/MeetingsView.swift` sidebar badge (`:84-91`): `.accessibilityLabel("\(entry.discuss) to discuss")` on the badge `Text`.
22. `MeetingRunView` check button (`:408-421`): `.accessibilityLabel(covered.contains(item.id) ? "Mark Not Covered" : "Mark Covered")`; on the row `HStack` add `.accessibilityElement(children: .combine)` only if the row has no other control (read the row first; if it has one, skip the combine).
23. `App/Notes/TagsView.swift`: project rows (`:448-450`) and note rows (`:491-504`) → `RowButton { openNote(…) } label: { … }`, `.help` kept; the trailing `arrow.up.right.square` image gets `.accessibilityHidden(true)`. Wand button (`:186-193`): `.accessibilityLabel(suggesting ? "Suggesting Tag Merges" : "Suggest Tag Merges")`.
24. `App/Shell/CommandPalette.swift` `rowView`: `.accessibilityAddTraits(highlighted ? .isSelected : [])` on the `Button`.
25. `App/Todo/TaskDetailView.swift` (`:117-126`): `.accessibilityLabel(task.checked ? "Reopen" : "Complete")` on the button. Nothing else in this file.

## Tests

No package code changes, so no unit tests. The checks are CI (both app builds and `swiftformat --lint`), the greps below and the device list. Do not add a UI-test target.

## Acceptance criteria

```
gh pr checks                                                    # all three jobs pass
grep -rn "\.system(size:" App                                   # no output
grep -rn "Image(systemName: icon)" App                          # 2 hits: `formatButton` (its body keeps the image; it gains a label instead) and RenameNoteSheet's decorative row icon (not a button)
grep -n "shellContent" App/Shell/AppShell.swift                 # 2 hits: the else branch and the definition
grep -n "\.overlay" App/Shell/AppShell.swift | grep -i lock     # no output
grep -n 'bool(forKey: "appLockEnabled")' App/Shell/AppShell.swift   # one hit
grep -n "regularMaterial" App/Shell/AppShell.swift              # no output
grep -rn "onTapGesture" App | grep -v "GraphView" | wc -l       # 7 or fewer: title double-tap, tagChipRow, tagLabel,
                                                                # SelectableTag, folder row, calendar row, + saved search if it fell back
grep -rn "IconButton(\|IconLabel(" App | wc -l                  # 12 or more
grep -rn "RowButton" App | wc -l                                # 5 or more (three sites use trailing-closure `RowButton {`, so grep the bare name)
grep -rn "isSelected" App/Shell/AppShell.swift App/Shell/CommandPalette.swift App/Notes/NotesView.swift | wc -l   # 7 or more
grep -n "AccessibilityNotification.Announcement" App/Notes/NotesView.swift | wc -l   # 4
grep -n "private func formatButton" -A 3 App/Notes/NotesView.swift   # signature identical to main
```

Device checklist for Robert:

- [ ] iPhone, App Lock on: background the app past the grace period and return. The lock screen shows; VoiceOver finds only "Notetaker is locked" and Unlock. After Face ID the same tab and the same note are open.
- [ ] iPhone: open Quick Add, background past the grace period, return. No sheet is visible over or after the lock screen.
- [ ] Mac, App Lock on: with a note open and the caret in the editor, let it lock, then type. After unlocking, the note has no new text. ⌘K, ⌘N and ⌘1–⌘6 do nothing while locked.
- [ ] Mac: quit and relaunch with App Lock on. No note text is visible at any moment before Touch ID. After unlocking, the notes list fills and the last note opens.
- [ ] Mac: with App Lock off the app behaves as before, and switching tabs still keeps the open note.
- [ ] Mac and iPhone: turn App Lock on in Settings. Settings stays open and the grace-period control can be set; the app locks only after backgrounding past the grace period, or at the next launch.
- [ ] VoiceOver on iPhone, Notes sidebar strip: each icon reads a short name (New Note, More, Import Document, Add Files or Folders, Refresh from iCloud, Sort Order, Collapse All Folders, Trash).
- [ ] VoiceOver on a note: the action bar reads Proofread, Lock Note, Make Project, Link Graph, Focus Mode, Inspector; Focus Mode reads "selected" when on; format buttons read Bold, Italic and so on, with "selected" inside bold text.
- [ ] Mac: the ribbon, the note tabs and the To-Do sidebar look as before (same sizes, same fills). A note tab still selects on click anywhere left of its ×, and × closes it.
- [ ] Mac To-Do sidebar: clicking Board / Calendar / a saved filter works with one click; Full Keyboard Access can tab to the rows.
- [ ] Tags tab: clicking a project or a note opens it.
- [ ] Calendar: the chevrons read Previous Day / Next Day (Week in week mode); a row reads its time and title and "Collapsed" / "Expanded".
- [ ] Trash a note with VoiceOver on: "Moved to Trash. Undo available." is spoken.

## Non-goals

Restructuring the Notes sidebar strip or the note action bar so every target is 44 pt (Track B 02, audit N2/N3); `GraphView.swift:90` node taps (audit N11, needs a list alternative); the unlabelled pickers and date fields in `TaskDetailView` (Track B 04 rebuilds that form); replacing the hand-rolled Mac To-Do sidebar with `List(selection:)`; rotor headings for list sections; localisation of the new strings; the menu-bar Quick Add and the global capture hotkey while locked (write-only, they show no vault content).

## Model

sonnet. The riskiest part is the lock change: it is four lines, but it remounts the whole shell on every unlock, and nothing on Linux can show whether a tab relies on staying mounted (a `.task` that must not rerun, a signal counter read on first build, the iOS `TabView` restoring its selection). The first four device checks are the test; if any fails, revert step 1's `body` change alone and keep the rest of the spec.
