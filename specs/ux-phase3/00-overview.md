# UX Phase 3 — iPhone shell + Today (overview) — Track B of the UI program

> **Re-baselined 2026-12-15 on `ui/program` @ `efb9477`, after Track A (A1–A6 + A5b) merged there.** Every file:line, symbol, signature and "current behaviour" claim in specs 01–05 was re-read against that commit plus the pending A7 polish PR (#16, `ui/a7-polish`, treated as landing). Stale ones are fixed in place and listed in `06-amendments.md` **§15**, which also holds the three points the orchestrator must confirm (§15.3) and the Track A component notes (§15.4). Numbers are written `~:n` where A7 or an earlier Phase 3 wave can still move them: **the symbol named next to a number is the reference, the number is a hint.**
> **Re-verified 2026-12-14 at `990f0f0`** (specs first written 2026-11-13 at `c7aa738`). `git diff c7aa738 990f0f0 --stat` touches 15 files; the ones these specs cite are `AppShell.swift` (1 line), `SettingsView.swift` (1 line), `VaultIndexService.swift` (+3 lines near the top, the scan loop's meeting block), and `MarkdownEditor.swift` (+52: the Mac editor's own undo history and an outside-swap block in the iOS `updateUIView`). The "uncommitted Meetings-linker edits" the first version warned about are merged. Every file:line in specs 01–05 was re-read; what was stale or wrong is listed in `06-amendments.md` §0 and fixed in place.
> **Amended 2026-12-14** by `06-amendments.md` (14 amendments from `specs/ui-program/00-roadmap.md`, Track B). Specs 01–05 already contain the amended design; 06 is the change record with the reasons. Builders read their spec plus 06 §1–§2 and §15.

Plan: `specs/ui-program/00-roadmap.md` (Track B), which carries forward the original roadmap line "Phase 3": options (e) iPhone shell, (c) iPhone editor header, (f) Today view; missing-features 6, 7, 10. Not written from running the app; each spec's "Verified findings" says what was confirmed in code. Format follows `specs/ux-phase2/`.

## Baseline: Phase 3 builds on Track A

**Track A (`specs/ux-foundation/`, A1–A6 + A5b) is built and merged into the integration branch `ui/program`** (`git log --oneline 990f0f0..efb9477`; PROGRESS rows 249–255; A7 polish is row 256, PR #16). **Every Phase 3 branch starts from `ui/program` and its PR targets `ui/program`**, exactly as Track A's did; `main` receives the whole program only after Robert's Mac and phone verification. Phase 3's new surfaces use A's components rather than private copies:

| from Track A | used by |
|---|---|
| `DesignKit` (`Packages/DesignKit/Sources/DesignKit/`): `DS.Spacing.{xxs,xs,s,m,l,xl,xxl}`, `DS.Radius`, `DS.HitTarget.minimum`, `DS.Typography.{pageTitle,sheetTitle,sectionHeader,rowTitle,rowTitleCompact,rowMeta,chip,footnote}`, `DS.Colors.{surfaceHeader,selectedFill,currentFill,dangerText,warningText,successText}`, `DS.Hue` / `DS.Palette.priority(_:)`, `IconButton(_:systemImage:help:size:density:tint:action:)`, `IconLabel`, `RowButton(isSelected:action:label:)`, `ChipView(_:hue:systemImage:)`, `UndoCenter` + `.undoToast(_:)` | 01 (Browse, calendar header), 03 (Today), 05 (Search), 04 (widget colours; `NotetakerWidgets` already depends on DesignKit + TaskEngine, `project.yml` `dependencies:` ~`:54-56`, and the widget already imports DesignKit) |
| `App/Todo/Components/TaskRow.swift` (`TaskRow.Style` = `.list/.compact/.subtask/.card/.completed`, `TaskRow.Actions(toggle:open:openInNote:reschedule:delete:select:)`) + `TaskEngine.DueDateText` (`label/spoken/dayHeading/dayOffset`) | 03 (every task row on Today; "N days overdue") |
| A3's labels and the lock screen that **replaces** the shell, A4's delete + `UndoCenter`, A5's Dynamic Type and removed fixed sizes, A6's `ShellCommandBus` Task commands | 01, 02, 04 inherit them; they must not be undone (see "Lock screen" under Hard constraints) |

Consequences for builders: (1) line numbers in specs 01–05 were re-read at `ui/program` @ `efb9477`; A7 (PR #16) and earlier Phase 3 waves still move a few, so the symbol named next to a number is the reference; (2) every "skip if Track A already did this" / "Track A will …" note has been resolved into a statement of what Track A actually did (06 §15.2); (3) if a Track A component lacks something, report the gap and stop on that point; **do not edit `Packages/DesignKit` or `App/Todo/Components/` from a Phase 3 branch** — the orchestrator routes the gap (06 §15.4 lists what is already known: nothing blocks).

## Goals

1. The phone has **four tabs plus Search**: Notes · Tasks · Today · Browse (+ the system search tab), and opens on the tab chosen in Settings (default **Today**). Every destination that exists today stays reachable (mapping below). Release builds only on the phone.
2. The iPhone editor gets option (c) adaptive: the nav-bar title, a mode button and a ⋯ menu; **no in-content tool row on a compact phone**; the inspector fits a phone; the Notes list's icon strip becomes nav-bar items.
3. A **keyboard accessory bar** (44 pt buttons; formatting + task-token insertion, touch-and-hold for token choices) for the iOS editor, and **haptics** (check-off, reschedule, Quick Add) through one helper.
4. A unified **Today** tab: calendar events + overdue/due-today tasks + the daily note, with previous/next-day stepping and a collapsed Tomorrow group, built on a pure `TodayModel` in CalendarKit with table tests. Reads the index; never rescans.
5. **One deep-link route table** (`notetaker://today`, `/tasks`, `/task/<id>`, `/note/<path>`, `/capture`) used by the widget now and notifications later; the Today's Tasks widget's rows open the right place and its circles **complete the task in the file**.
6. **Search tab** on the existing FTS5 keyword search plus a "Related" section from the stored on-device embeddings, behind a seam (`NoteSearchProviding`) that Track S later fills with a fused ranking without touching the view.
7. **Accessibility is a deliverable**: every new control has a VoiceOver name, and every new surface works at Dynamic Type AX3 without truncating a primary action (06 §2).

## Decisions already made by Robert (not reopened here)

2026-11-13: four tabs + search; option (c) adaptive header on the phone; the Mac keeps its Calendar tab and gets no Today mode; Today is an iPhone tab; Release on the phone.
2026-12-14 (roadmap): foundation first (Track A before Phase 3); the iPhone launch tab is a Settings choice, default Today; builders work on branches with draft PRs and CI, Robert verifies on the Mac and the phone, nothing merges on CI alone.

## Destination mapping (iPhone)

| today (six tabs, Release) | Phase 3 home | spec |
|---|---|---|
| Notes tab | **Notes** tab (list bar restructured: New Note + "More" menu in the nav bar) | 02 |
| To-Do tab (list/board/agenda/matrix/log, filters, Quick Add toolbar button, streaks) | **Tasks** tab = the same `TodoView`, title "Tasks" on iOS | 01 |
| Calendar tab (day/week agenda) | **Browse › Calendar** (the same `CalendarView`, pushed, with a header that fits a phone); the *today* slice is on the **Today** tab | 01, 03 |
| Projects tab | **Browse › Projects** | 01 |
| Meetings tab | **Browse › Meetings** | 01 |
| Tags tab | **Browse › Tags** (Notes sidebar tag filter unchanged) | 01 |
| Settings (gear in every tab's nav bar) | gear stays on Notes/Tasks/Today/Browse destinations **and** a Browse › Settings row | 01 |
| Trash (Notes sidebar action bar) | Notes › More › Trash… **and** a Browse › Trash row (opens `TrashSheet`) | 02, 01 |
| Quick Add (To-Do toolbar + ribbon signal) | Tasks tab toolbar (unchanged) **and** Today tab `+` (same sheet, extracted) **and** `notetaker://capture` | 01, 03, 04 |
| Today's Daily Note (Notes sidebar ⋯ menu) | Notes › More **and** the Today tab's daily-note row | 02, 03 |
| Keyword search (Notes `.searchable`) | unchanged in Notes **and** the new **Search** tab | 05 |
| Link graph, lock, project flag, proofread, AI, focus, inspector (editor action bar) | editor ⋯ menu in the nav bar | 02 |
| Format buttons, Source/Live/Reading picker (editor row) | keyboard accessory bar; mode button in the nav bar (iPad keeps the row) | 02 |
| Vault tab / Debug settings pane | Debug builds only (unchanged; the phone runs Release) | — |
| Command palette | still not on iOS (Mac only); Search covers "find a note" | non-goal |

## Specs, branches and build groups

Each spec = one builder pass = one branch = one draft PR. Commit prefix `UI B<nn>:` (e.g. `UI B05: search tab on keyword + related hits`).

| spec | branch | what | files (app) | files (packages) | model |
|---|---|---|---|---|---|
| **01 shell** | `ui/b01-shell` | 4 tabs + Search tab role, launch-tab setting, `BrowseView` (Calendar pushed; Projects/Meetings/Tags swapped in place with a back button and edge swipe), "Tasks" title, `Haptics` + Settings toggle, `QuickAddSheet` extraction with a phone layout, task detail on iPhone, calendar header at 375 pt | `App/Shell/{AppShell, BrowseView (new), BrowseBackButton (new), Haptics (new), SettingsView}.swift`, `App/Todo/{TodoView, QuickAddSheet (new), TaskDetailView}.swift`, `App/Projects/ProjectsView.swift`, `App/Todo/MeetingsView.swift`, `App/Notes/TagsView.swift`, `App/Calendar/CalendarView.swift` | — | sonnet |
| **02 editor** | `ui/b02-editor` | iPhone chrome: nav-bar mode button + ⋯ menu, no tool row on compact; iPad one row at 44 pt; inspector as a sheet; accessory bar (`EditorAccessoryItems`, `EditorAccessoryBar`, date-picker input); `EditorCommand.insertToken`; Notes list bar; no `minWidth: 380` on iOS | `App/Notes/NotesView.swift` | `Packages/EditorKit/Sources/EditorKit/{MarkdownEditing, MarkdownEditor, EditorAccessoryItems (new), EditorAccessoryBar (new)}.swift` + `Tests/EditorKitTests/{MarkdownEditingTests, EditorAccessoryItemsTests (new)}.swift` | sonnet |
| **03 today** | `ui/b03-today-pkg`, then `ui/b03-today-app` | `TodayModel` (CalendarKit, pure, table tests; time-block fields, day offset, tomorrow preview) → `TodayView` (iOS; `TaskRow`, day stepping, Tomorrow group) | `App/Today/TodayView.swift` (new), `App/Shell/AppShell.swift` (three small edits) | `Packages/CalendarKit/Sources/CalendarKit/{TodayModel (new), Agenda}.swift` + `Tests/CalendarKitTests/TodayModelTests.swift` (new) | sonnet |
| **04 deep links** | `ui/b04-deep-links` | `notetaker://` scheme, `DeepLink` route table + tests, `TaskLineCompletion` + tests, shared `TaskSnapshot`, `TaskCompletion` + `CompleteTaskIntent`, widget links and check buttons, `onOpenURL` routing (cold-start safe), task-open request into `TodoView` | `project.yml` + `App/Info.plist`, `App/Shell/AppShell.swift`, `App/NotetakerApp.swift` (one modifier), `App/Todo/TodoView.swift`, `App/Services/VaultIndexService.swift` (`publishWidgetSnapshot`), `Widgets/TodayTasksWidget.swift`, `Shared/{TaskSnapshot, TaskCompletion}.swift` (new), `CLAUDE.md` | `Packages/AppIntentsKit/{Package.swift, Sources/AppIntentsKit/{DeepLink, TaskLineCompletion}.swift (new)}` + tests | sonnet (the cold-start ordering in §E and the wrong-line guards in §C3 are the subtle parts; follow them literally) |
| **05 search** | `ui/b05-search` | `NoteSearchHit` + `NoteSearchProviding` + `FTSQuery.sanitized` (IndexKit), `IndexDatabase.searchHits`/`embeddedNoteCount`, `VaultIndexService.searchHits`/`semanticHits`/`semanticCoverage`, `KeywordNoteSearch`, `SemanticNoteSearch`, `SearchView` | `App/Services/VaultIndexService.swift`, `App/Search/{KeywordNoteSearch, SemanticNoteSearch, SearchView}.swift` (new) | `Packages/IndexKit/Sources/IndexKit/{NoteSearch (new), IndexDatabase}.swift` + `Tests/IndexKitTests/NoteSearchTests.swift` (new) | sonnet |

### Order and parallelism (file overlap is the constraint)

```
wave 0 (done):                  Track A merged into ui/program (efb9477); A7 polish (PR #16) lands next
wave 1 (parallel, worktrees):   05 search      02 editor      03-pkg (TodayModel + tests only)
wave 2:                         01 shell       (needs 05's SearchView to exist; 02 may still be running — disjoint files)
wave 3:                         03-app         (TodayView; needs 01's Haptics/QuickAddSheet, the Today tab slot and tabSelection)
wave 4:                         04 deep links  (needs 01 + 03-app: it edits AppShell and TodoView after them, and 05 is merged so
                                                VaultIndexService has no open branch)
```

Fixed PROGRESS.md rows (rows up to 256 are taken; a builder uses exactly its own row and never renumbers or rewrites another):

| wave | spec | branch (from `ui/program`, PR into `ui/program`) | PROGRESS row |
|---|---|---|---|
| 1 | 05 search | `ui/b05-search` | **257** |
| 1 | 02 editor | `ui/b02-editor` | **258** |
| 1 | 03-pkg (`TodayModel`) | `ui/b03-today-pkg` | **259** |
| 2 | 01 shell | `ui/b01-shell` | **260** |
| 3 | 03-app (`TodayView`) | `ui/b03-today-app` | **261** |
| 4 | 04 deep links | `ui/b04-deep-links` | **262** |

- **A → all**: every Phase 3 branch imports DesignKit; 03-app uses `TaskRow`; 04's widget work builds on the `dependencies:` list A1 gave `NotetakerWidgets`.
- **05 → 01**: `AppShell` wires `SearchView`; 01 must not create a placeholder. **01 → 03-app → 04**: all three edit `AppShell.swift` (01 restructures the iOS `TabView` and `restoredTab()`; 03 swaps the Today tab's content and adds one line to `tabSelection`; 04 adds `onOpenURL`, `pendingDeepLink`, the in-app completion handler). **01 → 04** also on `TodoView.swift` (01: title, haptics, Quick Add extraction; 04: `openTaskRequest`). **05 → 04** on `VaultIndexService.swift` (05: search methods; 04: `publishWidgetSnapshot`) — different waves, no conflict.
- 02 is disjoint from everything (NotesView + EditorKit) and can run across waves 1–3. 03-pkg is disjoint (CalendarKit only).
- Worktrees for parallel builders. New Swift files under `App/` and `Shared/` need no `project.yml` edit (directory sources). Only 04 edits `project.yml`.
- Each wave's branches start from `ui/program` after the previous wave was merged into it; inside a wave the first PR to merge wins and the others rebase. PROGRESS.md rows are fixed per spec (table above; next free row is 257), so parallel branches do not collide. A row added out of numeric order is fine; never rewrite another row's text.

### File-overlap matrix

| file | 01 | 02 | 03 | 04 | 05 |
|---|---|---|---|---|---|
| `App/Shell/AppShell.swift` | ■ | | ■ (3 edits) | ■ | |
| `App/NotetakerApp.swift` | | | | ■ (1 modifier) | |
| `App/Todo/TodoView.swift` | ■ | | | ■ | |
| `App/Todo/TaskDetailView.swift` | ■ | | | | |
| `App/Shell/SettingsView.swift` | ■ | | | | |
| `App/Notes/NotesView.swift` | | ■ | | | |
| `App/Services/VaultIndexService.swift` | | | | ■ (`publishWidgetSnapshot`) | ■ (search methods) |
| `App/Calendar/CalendarView.swift` | ■ (`embedded`, iOS header) | | (■ `Color(hex:)` visibility, optional) | | |
| `App/{Projects,Todo/Meetings,Notes/Tags}` views | ■ (1 property + 1 modifier each) | | | | |
| `App/Today/`, `App/Search/` (new) | | | ■ | | ■ |
| `Shared/` (new files) | | | | ■ | |
| `Packages/EditorKit` | | ■ | | | |
| `Packages/CalendarKit` | | | ■ | | |
| `Packages/IndexKit` | | | | | ■ |
| `Packages/AppIntentsKit` | | | | ■ | |
| `Widgets/`, `project.yml`, `App/Info.plist`, `CLAUDE.md` | | | | ■ | |
| `Packages/DesignKit`, `App/Todo/Components/` | read-only for every Phase 3 spec | | | | |

## Hard constraints (every spec; from CLAUDE.md and Phases 1–2)

- **Files are truth; the index is derived.** Every task mutation goes through `VaultIndexService` (`toggle`, `reschedule`, `quickAdd`, `addTask`; delete is `deleteTask`, which since A4 returns a `DeletedTask?` receipt for `restoreDeletedTask` and is only called through `TodoView.deleteTasks` — no Phase 3 surface deletes tasks), never a local write. The one exception is 04's widget check-off when the app's UI is not alive: it makes the same coordinated, drift-protected line edit through `TaskLineCompletion` + `VaultFileStore`, and stores nothing but the derived widget snapshot. One `TaskTokenParser`; no local token regexes. The `?kind` vocabulary is read from `AutocompleteContext.kindVocabulary` (`EditorKit/Autocomplete.swift:15`), not retyped.
- **Never rescan from a new iPhone surface.** `VaultIndexService` is `@MainActor` and `reindexFromDisk()`/`rescan()` (`VaultIndexService.swift` ~`:164-236`, ~`:919`) walk the whole vault (~1,900 notes) on the main thread; two overlapping ones froze the phone (PROGRESS 242). `TodayView`, `SearchView`, `BrowseView` read the index (`openTasks()`, `searchHits`, `semanticHits`), observe `tasksVersion`, and never call `rescan()`, `reindexFromDisk()` or `notesModel.refresh()`. Acceptance for 03 and 05 includes a grep. (02's Notes "More › Refresh from iCloud" is the existing explicit user action, moved, not a new caller.)
- **Dependencies point down.** CalendarKit stays dependency-free and I/O-free (`TodayModel` takes plain inputs; the app maps `TaskRecord`/`SmartBuckets` into them). IndexKit's new search types are Foundation-only (Linux CI builds IndexKit). AppIntentsKit gains MarkdownKit + TaskEngine (pure) and stays I/O-free. DesignKit imports nothing of ours.
- **macOS must not change.** Every `.toolbar`, `.navigationTitle` or sheet added here is `#if os(iOS)`; macOS branches stay byte-identical except where a spec says otherwise (02's three extractions, 05's sanitizer move, 04's URL routing and `handlesExternalEvents`, 01's hidden control labels in task detail). Shared files both platforms compile: `AppShell.swift`, `NotesView.swift`, `TodoView.swift`, `TaskDetailView.swift`, `SettingsView.swift`, `CalendarView.swift`, `ProjectsView.swift`, `MeetingsView.swift`, `TagsView.swift`, `VaultIndexService.swift`, `MarkdownEditor.swift`, `TodayTasksWidget.swift`, everything in `Shared/`.
- **Compact-width traps.** Navigation on the phone is driven by a `List`'s own selection or a `NavigationStack`; never `onTapGesture` rows that are expected to push, never `Set` selections, never fixed-width sheets (`.sheetFrame`, `App/Shell/SheetFrame.swift`). Do not nest a `NavigationSplitView` inside a `NavigationStack` (spec 01 swaps the three split views in place and pushes only `CalendarView`, which is not one).
- **Lock screen (Track A3; new since the re-baseline).** `AppShell.body` is `ZStack { if locked { lockScreen } else { shellContent } }`: while locked the whole shell is **out of the hierarchy**, not covered. Three rules follow. (a) Every tab, including the new Today, Browse and Search tabs, lives inside `shellContent`'s iOS `TabView`; nothing a Phase 3 spec adds may sit beside or above `shellContent` in that `ZStack`. (b) Any sheet a spec presents is attached **inside** a tab's view (as `BrowseView`, `TodayView`, `QuickAddSheet`'s hosts do), so it is torn down with the shell; a sheet attached to `AppShell`'s outer chain would have to be closed in `lock()` the way `showingPalette` is — do not add one. (c) State that must survive a lock is `@State` on `AppShell` (`selectedTab`, `browseDestination`, `todayResetSignal`, `pendingDeepLink`); `@State` inside a tab (a navigation path, Today's `dayOffset`, a search query, a half-typed Quick Add) is rebuilt on unlock, by design. Modifiers that must work while locked (`onOpenURL`, the service-start `.task`) go on the outer chain, next to the existing `.onChange(of: scenePhase)`. Do not touch `locked`, `lastUnlocked`, `launchLockChecked`, `backgroundedAt`, `lock()`, `unlock()`, the `.task(id: appLockEnabled)` block or `AuxiliaryWindowCloser`.
- **Accessibility (06 §2).** New files contain no `onTapGesture` for actions, no `.font(.system(size:))`, no icon-only `Button` without a title (`IconButton`, or `Button(_:systemImage:)`), no fixed heights on text rows. Each spec has the grep and the VoiceOver/AX3 device checks.
- **Deployment floor iOS 26.0 / macOS 26.0.** No 27-only API and no `if #available`: everything named here (`Tab(role: .search)`, `Button(intent:)`, `LiveActivityIntent`, `UILargeContentViewerInteraction`, `navigationDestination(isPresented:)`) exists on 26.0.
- **How builders work (no Xcode on ClaudeBox)** — same loop as Track A (`specs/ux-foundation/00-overview.md`, "How builders work", including its SwiftFormat notes and the local SwiftFormat binary):
  1. Branch from `ui/program` (`git fetch origin && git switch -c ui/b<nn>-<slug> origin/ui/program`), implement, commit with the `UI B<nn>:` prefix and **the spec's fixed PROGRESS.md row** (wave table above).
  2. `git push -u origin <branch>`, then `gh pr create --draft --base ui/program`. **CI runs only on pull requests** (and on pushes to `main`), so a pushed branch without a PR gets no run: open the draft PR first, then iterate.
  3. CI must be green on all three jobs: `build-and-test` (`xcodegen generate`, `swift test` in every `Packages/*/`, macOS build, iOS Simulator **Debug** build), `format` (SwiftFormat 0.62.1 lint), `linux-packages`.
  4. **Reading a failure:** `gh run view --log-failed` does not work from the build box (the Actions log host is outside the egress allowlist). Failing steps re-emit their error lines as check-run annotations (`scripts/ci-annotate.sh`): `JOB=$(gh run view <run> --json jobs --jq '.jobs[]|select(.conclusion=="failure")|.databaseId')`, then `gh api repos/rchaight/notetaker/check-runs/$JOB/annotations --jq '.[].message'`.
  5. **A cancelled job is not a failure of your code.** GitHub's macOS runners are sometimes out of capacity; the job ends `cancelled` with "The job was not acquired by Runner …" and no annotations. Re-trigger with an empty commit (`git commit --allow-empty -m "UI B<nn>: retrigger CI (macOS job not acquired)" && git push`); do not change code to "fix" it.
  6. Run the spec's grep acceptance, paste the output into the PR description, mark the PR ready and report. The orchestrator runs a critic and merges into `ui/program`.
  Builders cannot run `xcodegen`, `swift test` or `scripts/verify.sh`. CI does not build iOS **Release**; `#if DEBUG` slips surface only in Robert's `verify.sh`. Robert runs `scripts/verify.sh 3 --install`, `scripts/install-ios.sh --yes` and each merged spec's device checklist on `ui/program`; only then does `ui/program` merge into `main`. Nothing reaches `main` on CI alone. Do not edit PLAN.md or `Notetaker.xcodeproj`.
- **Device gates.** Three things cannot be proven without a device and are flagged as gates in their specs: the five-tab layout with `Tab(role: .search)` (01 step 1), the Browse back button + edge swipe (01), and the widget check-off's process (04 §C3). The builder ships the design as written and reports; Robert runs the gate; a failed gate goes back as a new instruction, not a builder's improvisation.
- **Test hygiene.** Tests never touch the real iCloud vault: IndexKit/CalendarKit/EditorKit/AppIntentsKit tests use in-memory databases or strings and create no files. Device checks that need a note use one scratch note named `_phase3-scratch.md` at the vault root and **trash it afterwards**. Quick-Added test tasks are deleted again.

## Decisions taken in the specs (Robert can override)

1. Tab ids stay `notes`/`todo`; new `today`/`browse`/`search`. The "Tasks" label is iOS-only; the Mac keeps "To-Do" everywhere. (01)
2. Browse › Calendar is a real push. Projects, Meetings and Tags are shown **in place of** the Browse list with a leading "‹ Browse" button and a leading-edge swipe, because they are `NavigationSplitView`s and cannot be nested. Re-tapping the Browse tab pops to the list. (01; amended, 06 §4)
3. Haptics default **on** with a Settings › General toggle (iOS only). "System Haptics" off in iOS Settings silences UIKit generators by itself. Reduce Motion removes the strike-and-fade animation; it does not gate haptics. (01)
4. The iPhone title *is* the nav-bar title (inline). Rename lives in the ⋯ menu and the list's long-press, not on the title. (02)
5. On compact width the inspector is a sheet (medium/large detents); on iPad regular width it stays the 270 pt side panel. (02)
6. On a compact phone there is no in-content editor row: formatting is in the accessory bar, the mode control is a nav-bar button (tap flips Reading ⇄ the last editing mode, touch-and-hold picks any), and Insert Image / Edit Link / the daily-note arrows are in the ⋯ menu. iPad keeps one row and gets a tokens-only bar. (02; amended, 06 §8)
7. Accessory-bar token buttons type their sigil on tap (`>`, `!`, `?`, `&`, `#`, `@`) and offer whole tokens on touch-and-hold; `>` also offers Pick Date…, which swaps the keyboard for date wheels. (02; amended, 06 §9)
8. Today opens on today and steps one day at a time with ‹ ›; re-tapping the tab returns to today. Another day shows that day's events and the tasks due that day, with no Overdue section. A collapsed Tomorrow group sits at the bottom of today. `?next`/`?someday` tasks are excluded exactly as the Tasks list excludes them. No Delete on Today's rows. (03; amended, 06 §11)
9. Deep links are path-style (`notetaker://task/<id>`). A task link whose id no longer matches an open task opens the task's **note at that line** instead; a missing note lands on the Today tab. (04; amended, 06 §12)
10. The widget's check-off is iPhone-only, runs without opening the app, and refuses to touch a line that no longer matches the snapshot. Lock Screen families and Control Center controls are Track C3. (04; amended, 06 §13)
11. Search shows keyword hits (FTS5 BM25, with a body snippet) and, under them, a "Related" section from the stored embeddings; "Include related notes" defaults **on**; empty query shows saved searches and recent notes. (05; amended, 06 §14)
12. The iPhone launches on the tab chosen in Settings › General › Launch (Notes · Tasks · Today · Browse), default Today; the last tab is not remembered across a cold start; a deep link overrides the launch tab for that launch. (01, 04; amended, 06 §3)

## Open questions for Robert (defaults applied unless you say otherwise)

1. **Widget check-off, if the gate fails.** The design assumes iOS runs a `LiveActivityIntent` from a widget button in the app's process. If the device shows it running in the widget extension, the fix is adding the iCloud container entitlement to the widget extension (three keys, a provisioning change, wider file access for the extension). Default: do not add it without your say-so; check-off then waits.
2. **Mode control on the phone.** Default: a nav-bar button (decision 6). The alternative keeps a 44 pt in-content row holding only the Source/Live/Reading picker, which costs the vertical space the amendment set out to recover.
3. **"Include related notes" default.** Default on, because the Notes sidebar already mixes semantic hits in, unlabelled. Off is one literal in `SearchView`.
4. **Browse back, if the gate fails.** Default: accept the in-place swap with the edge swipe. If it feels wrong on the device, the next step is 06 §4's "embedded" refactor (each of Projects/Meetings/Tags gets a compact-width mode that pushes inside Browse's stack), written as spec 07.
5. **Today's `+`.** Default: the extracted Quick Add sheet right on Today (no tab switch). Unchanged from the first version.
6. **`#` and `@` on the accessory bar** type only the character (no iOS autocomplete popover yet). Default: include.

Answered since the first version: launch tab (Settings choice, default Today); Tomorrow preview (yes, collapsed); accessory widget families (moved to Track C3).

## Risks

- **Nothing here was compiled or run.** CI is the compile check; three behaviours are device gates (above). Budget two or three CI round-trips per spec, plus the occasional empty-commit retrigger when a macOS runner is not acquired.
- **Lock replaces the shell** (A3). A lock tears down every tab's view state and every sheet; only `AppShell` state survives. Deep links that arrive while locked therefore cannot be delivered as signals to a `TodoView` that does not exist (04 §E; 06 §15.3 C1).
- `Tab(role: .search)` and the five-tab layout under the iOS 26 SDK on a real phone are inferred from the API; 01's first commit proves it.
- Today is now the launch tab, so its cold-start state is the first thing seen: 03 polls the already-open database until the first scan ends rather than showing an empty day.
- Every `.toolbar` added by 01/02/03 is iOS-only; the macOS trap list (CLAUDE.md) stays in force.
- `onOpenURL` can fire before the index is ready on a cold launch; 04 parks the link until `state == .ready`. On the Mac a URL can open a second window; 04 adds `handlesExternalEvents` (inferred, on the Mac checklist).
- The accessory bar edits text through the same `MarkdownEditing.apply` + `textStorage.replaceCharacters` path as `updateUIView`; that path does not register undo (pre-existing). Since `0cad24b`, `updateUIView` also resets the text view when it differs from the binding, so the bar must publish synchronously (02 §H).
- Removing the phone's format row moves two modifiers (link sheet, image importer) to a new host on iOS; attached twice or not at all, they break silently (02 §B).
- `TodayView` reads EventKit synchronously on the main thread (as `CalendarView.reload` does); one or two days of events are small. It must not fetch a week.
- `TaskRecord.id` is `<noteId>#<line>` and shifts when lines move; widget links and check-offs can go stale between the snapshot and the tap — hence decision 9 and the `rawLine` guards in 04.
- Semantic coverage on the phone is whatever the phone has embedded so far (no backfill); the Search footer reports it. The cosine scan reads every stored vector per query; 05 moves it off the main actor but does not cache it (Track S).

## Manual checklist for Robert

**iPhone (Release via `scripts/install-ios.sh --yes`)**

- [ ] Launch: tab bar shows Notes · Tasks · Today · Browse and a Search tab; **Today** is selected on a fresh install; Settings › General › Launch changes the tab the next cold start opens on. Settings has no Debug entry and there is no Vault tab.
- [ ] Browse: Projects, Meetings, Tags each open with a "‹ Browse" button top-left; the gear is still there; the button and a swipe from the left edge return to the list; inside a pushed detail the swipe pops one level first. Calendar pushes with the system back button. Tapping the Browse tab while inside a destination returns to the list. Trash row opens the Trash sheet; Settings row opens Settings; New Task opens Quick Add; Today's Daily Note opens the note on the Notes tab.
- [ ] Browse › Calendar: the header fits (‹ title › on one row; Day/Week, Today, daily-note button on the next); week/day agenda works as before.
- [ ] Tasks: title reads "Tasks"; tap Today/Overdue/a saved filter → list pushes; swipe-complete gives a haptic and the file line reads `[x] … ✅today` (check on the Mac); swipe Tomorrow gives a lighter tap and rewrites `>date`; Quick Add (Cancel/Add in its nav bar) "call Amber @Amber ?waiting >friday !p2" → one line in Inbox.md with every token, success haptic. Settings › General › Haptic feedback off → no haptics.
- [ ] Task detail: Cancel and Save in the nav bar; edit a field and swipe down → the sheet stays; Cancel → "Discard changes?"; Save writes the line.
- [ ] Today: date title with ‹ ›, "N events · N tasks · N overdue" summary; all-day events, timed events with a "now" line in the right place, current meeting bold; Overdue ("N days overdue") and Due today sections; complete/Tomorrow swipes and tap → task detail; "Open today's note" opens it on Notes (creates it if missing); `+` adds a task; ‹ › step days and "Back to Today" returns; the Tomorrow group is collapsed, expands, and "Show Tomorrow" steps to it. Calendar access not granted → one "Connect Calendars…" row, tasks still shown. Kill and relaunch: tasks appear within about a second, "Updating…" until the scan ends. Leave the app for a minute and return: current without a spinner, no freeze.
- [ ] Search: type a word that appears only in a note's body → the note appears with a snippet; a "Related" section follows for a topical query; tap opens it on Notes; empty query lists saved searches and recent notes; "zzzz" → "No Results"; the toggle hides Related; the footer reports "Covers N of M notes".
- [ ] Editor (phone): nav bar shows the file name, a mode button and ⋯; **no row above the text**; mode button flips Reading ⇄ editing, touch-and-hold lists the three modes; ⋯ has (daily note) Previous/Next Day, Insert Image…, Edit Link…, Rename…, Proofread…, Summarize, Extract Action Items, Lock/Remove Lock, Make/Remove Project, Focus Mode ✓, Show Inspector ✓, Link Graph…, Move to Trash…. Inspector opens as a sheet; tapping a backlink closes it and opens that note.
- [ ] Keyboard up: accessory bar ☐ `>` `!` B I `#` `@` `?` `&` H • 1. ❝ link S code ＋ and ⌄, each a full-height target; tap `>` types `>`; touch-and-hold `>` › Tomorrow on "call Amber" gives "call Amber >tomorrow"; `>` › Pick Date… shows date wheels and inserts `>yyyy-mm-dd`; `?` › Waiting; ☐ on a plain line gives "- [ ] "; ⌄ dismisses the keyboard. Reading mode: no bar. The note autosaves (Mac sees the edit).
- [ ] Notes list: no icon strip; New Note and "More" in the nav bar; More has New Folder, templates, daily note, Import, Add Files, Sort, Collapse, Refresh, Trash.
- [ ] App Lock on (Settings › Security), background the app past the grace period, return: the lock screen shows with **no tab bar** and nothing of Today/Browse/Search behind it (VoiceOver finds only "Notetaker is locked" and Unlock); after Face ID the same tab is selected and Browse is on the same destination; a sheet that was open (Quick Add, task detail, Settings) is gone.
- [ ] No regressions: tap a wikilink in Reading mode → opens; long-press a note › Rename… fits the screen and works; Move to Trash asks, Undo works, Trash sheet restores; conflict badge resolves; Face ID lock prompts; tap a checkbox in the editor → ✅ stamped; Tags via Browse: tap a tag → detail, long-press › Rename.
- [ ] Widget: add Today's Tasks (small and medium); tap the small widget → app opens on Today; tap a task's text in the medium widget → that task's detail on Tasks (or its note, if the line moved); **tap a task's circle → the task is completed in the file and leaves the widget without the app opening**, also with the app swiped away. Kill the app, tap the widget: same results on a cold launch, even with the launch tab set to Notes.
- [ ] **VoiceOver** (one pass over Browse, Today, Search, Quick Add, task detail, the editor nav bar, the accessory bar, the Notes list bar, the widget): every control announces a name; no "button" with no label; token buttons expose their choices in the actions rotor; event rows and search results read as one element each.
- [ ] **Larger Text at AX3** (Settings › Accessibility › Display & Text Size › Larger Text, third accessibility step): Browse, Today, Search, Quick Add and task detail scroll, titles wrap, and no primary action (Add, Save, Cancel, back, New Task, the day arrows, Back to Today) is cut off; touch-and-hold an accessory-bar button shows the large-content HUD.

**iPad or iPad simulator (once, after 02)**

- [ ] Editor keeps one row (format cluster + mode picker) with comfortable targets; the keyboard bar shows only the six token buttons; inspector is the side panel; daily ◀ ▶ are in the nav bar.

**Mac regression (after each wave)**

- [ ] Seven tabs (Debug) / six (Release) unchanged; ⌘1–⌘6, menus (including A6's Task menu: ⌘↩ / ⌘O / ⌘T / ⌥⌘T on a selected task), palette, ⌘W as in Phase 2; To-Do title still "To-Do"; task Delete still asks for a batch and offers Undo (A4); App Lock still closes the Task and Settings windows (A3).
- [ ] Editor header unchanged (title row, tool row, ⋯); link sheet and Insert › Image… still open; no accessory bar; inspector still a side panel; the Notes icon strip is unchanged.
- [ ] Notes sidebar search returns the same notes as before 05 (sanitizer moved, not changed).
- [ ] Quick Add sheet (⇧⌘N, ribbon) still shows the destination picker and adds the line; the Task window still shows Cancel / Save / Save & Exit.
- [ ] Today's Tasks widget on the Mac desktop still renders (no check buttons); `open "notetaker://today"` brings the app to the To-Do tab **in the existing window**; `open "notetaker://note/Inbox.md"` opens Inbox; `open "notetaker://capture"` opens Quick Add.
- [ ] After 04: `xcodegen generate && git diff --exit-code App/Info.plist` is clean.
- [ ] `scripts/verify.sh 3 --install` green on `ui/program` after every merge; `linux-packages` CI green after 03-pkg and 05 (CalendarKit, IndexKit).
