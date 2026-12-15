# UI foundation — Track A (overview)

Plan: `specs/ui-program/00-roadmap.md` (Track A table, A1–A6). Specs written 2026-12-14 on ClaudeBox from `main` @ `990f0f0`, from the code and the UI audit, **not** from running the app. Each spec's "Verified findings" says what was confirmed in code and where the audit or roadmap was adjusted. Format follows `specs/ux-phase2/` and `specs/ux-phase3/`.

## Goals

1. One design-token package (`Packages/DesignKit`) with contrast-checked chips, a labelled icon button, and an undo toast; the duplicated priority / `?kind` / label palettes collapse onto it. (A1)
2. One task row (`App/Todo/Components/TaskRow.swift`) for all 11 task-row sites, with human dates from one pure `TaskEngine.DueDateText`. (A2)
3. VoiceOver and keyboard basics: every icon-only control has a name, tap-gesture actions become buttons, selected/expanded state is exposed, the lock screen stops exposing the content behind it. (A3)
4. Task delete is recoverable: a batch asks first, and every delete offers Undo that puts the exact source lines back in the file. (A4)
5. Text follows the system text size: the editor and Reading mode scale with Dynamic Type live and reach the accessibility sizes; the fixed Quick Add detent, calendar time column and link sheet go. (A5)
6. Mac keyboard for the To-Do list and ⌘I for italic. (A6)

Track B (`specs/ux-phase3/`, re-baselined in parallel) builds its iPhone surfaces on A's names: `DS`, `ChipView`, `IconButton`, `UndoCenter`/`UndoToast`, `TaskEngine.DueDateText`, `TaskRow`. Those names are fixed; signatures are the ones in specs 01 and 02.

## Specs, waves, branches

| spec | file | branch | commit prefix | model |
|---|---|---|---|---|
| A1 DesignKit + tokens + chips | `01-designkit.md` | `ui/a1-designkit` | `UI A1:` | sonnet |
| A2 `DueDateText` + shared `TaskRow` | `02-task-row.md` | `ui/a2-task-row` | `UI A2:` | sonnet |
| A3 Accessibility pass + lock screen | `03-accessibility.md` | `ui/a3-accessibility` | `UI A3:` | sonnet |
| A4 Task delete confirm + undo | `04-task-delete-undo.md` | `ui/a4-task-delete-undo` | `UI A4:` | sonnet |
| A5 Dynamic Type | `05-dynamic-type.md` | `ui/a5-dynamic-type` | `UI A5:` | sonnet |
| A6 Mac keyboard | `06-mac-keyboard.md` | `ui/a6-mac-keyboard` | `UI A6:` | sonnet |

No spec is a purely mechanical sweep, so none is assigned to haiku.

```
wave 1:                      A1
wave 2 (parallel, worktrees): A2      A4      A5
wave 3 (parallel, worktrees): A3      A6
```

This is the roadmap's order unchanged. One piece of scope moved: the roadmap gives A5 the removal of `.font(.system(size:))`, but every remaining site is inside an icon helper or menu label that A3 rewrites, so A3 does it (05 §Scope). Two things make the parallel waves safe, and both are deliberate:

- **A1 plants a seam for A4.** In wave 2, A2 rewrites `TodoView.row` (which holds two of the three `deleteTask` call sites) while A4 changes what delete does. A1 therefore routes all three delete sites through one new `TodoView.deleteTasks(_:)` with today's behaviour (01 §Step 7). A2 keeps calling it; A4 replaces only its body.
- **A3 keeps `formatButton`'s signature.** A6 edits one string at a `formatButton` call site (`NotesView.swift:1307`) while A3 changes the helper's body; A3 derives the VoiceOver label from `command.title` so the call sites do not change.

Each branch starts from `ui/program` after the previous wave is merged into it. Inside a wave the first PR to merge wins; the others rebase (the hunks below do not overlap, so a rebase is mechanical) and re-run CI.

## File ownership (who may edit what)

A spec may edit only the files in its row, and in shared files only the named hunks. Line numbers are `main` @ `990f0f0`; after wave 1 they shift, so find the hunk by the quoted function name.

### Wave 1 — A1 alone

`Packages/DesignKit/**` (new) · `project.yml` · `CLAUDE.md` (one bullet) · `Packages/EditorKit/Package.swift` · `Packages/EditorKit/Sources/EditorKit/MarkdownTheme.swift` (`:282-286`, `:306-340`) · `App/Todo/TaskChips.swift` · `App/Todo/TodoView.swift` (`:337`, `:348`, `:495-497`, `:509-517`, `:710`, `:741`, `:767`, `:780`, `:836-843`) · `App/Todo/MeetingsView.swift` (`:89-90`, `:176`, `:462-472`) · `App/Todo/TaskAlternateViews.swift` (`:48`) · `App/Notes/NotesView.swift` (`:867`, `:931`, `:1013`, `:1135`, `:1643`, `:1837-1839`, `:2337`, `:2708`) · `App/Calendar/CalendarView.swift` (`:92`, `:228`) · `Widgets/TodayTasksWidget.swift` (`:78`) · `PROGRESS.md`.

### Wave 2

| file | A2 | A4 | A5 |
|---|---|---|---|
| `Packages/TaskEngine/**` | ■ `DueDateText.swift` (new) + tests | | |
| `Packages/MarkdownKit/**` | | ■ `TaskLineRemoval.swift` (new) + tests | |
| `Packages/EditorKit/**` | | | ■ `EditorFontPreferences.swift`, `EditorTextScaling.swift` (new), `MarkdownTheme.swift` (`:34-36`, `:125-138`) + tests |
| `Packages/ReadingKit/**` | | | ■ `ReadingStyle.swift` (`:35-64`) |
| `App/Todo/Components/**` (new) | ■ | | |
| `App/Todo/TodoView.swift` | ■ `logbook` rows, `subtaskRow`, `displayText`, `row`, `metaLine`, `currentView` (Board/Agenda/Matrix call sites), `noteName` | ■ new stored properties directly under `quickAddSignal`, two modifiers on the detail column in `body` (after its `.toolbar`), `batchBar` Delete button, `deleteTasks` body + new private functions right after it | ■ `quickAddSheet` last line (`:590`) only |
| `App/Todo/TaskAlternateViews.swift` | ■ | | |
| `App/Todo/MeetingsView.swift` | ■ `personList` rows, `taskRow` | | |
| `App/Todo/TaskDetailView.swift` | ■ subtask rows (`:229-247`) | | |
| `App/Projects/ProjectsView.swift`, `ProjectBoardView.swift` | ■ | | |
| `App/Notes/TagsView.swift` | ■ To-Dos section (`:456-477`) | | |
| `App/Services/VaultIndexService.swift` | | ■ `deleteTask` (`:657-678`) + new restore function | |
| `App/NotetakerApp.swift`, `App/Shell/AppShell.swift` | | ■ (own and pass `UndoCenter`; `todoTab`) | |
| `App/Notes/NotesView.swift` | | | ■ link sheet (`:1478`), `editorTheme` and `readingStyle` (`:1815-1841`), one `@Environment`, one new helper beside `editorTheme` |
| `App/Shell/SettingsView.swift` | | | ■ `editorPane` caption (`:370-374`) |
| `App/Calendar/CalendarView.swift` | | | ■ two new properties, `row` (`:182-220`, layout only — leave the `.onTapGesture` at `:223`) |

### Wave 3

| file | A3 | A6 |
|---|---|---|
| `Packages/DesignKit/**` | — (uses it; report a gap instead of editing) | — |
| `App/Shell/AppShell.swift` | ■ `body` (`:77-83`, `:104-107`), `topTabBar`, `ribbon`, `ribbonButton`, `lockScreen`/`unlock` | ■ `todoTab` (one argument) |
| `App/Notes/NotesView.swift` | ■ `sidebarActionBar`, `sidebarMoreMenu`, `actionIcon` + its call sites, saved-search rows, toasts' `.task` blocks, `overflowMenu` label, `modePicker`, `noteActionBar`, `formattingControls` (menu labels only), `formatButton` **body**, `linkButton`, `tabStrip`, `tagChipRow`, `tagLabel`, `SelectableTag`, folder row gesture, `syncBadge` | ■ `toolRow` (alias button), the string at `:1307` |
| `App/Todo/TodoView.swift` | ■ `filterBar` menu label, `sidebarActionBar`, `actionIcon`, macOS `sidebarLists` | ■ one new stored property under `undoCenter`, modifiers at the end of `body`, key handlers on `taskList`'s `List`, new private functions at the end of the type |
| `App/Shell/ShellCommands.swift` | | ■ |
| `App/Shell/SettingsView.swift` | | ■ `generalPane` Shortcuts section (`:323-331`) |
| `App/Shell/CommandPalette.swift`, `App/Calendar/CalendarView.swift` (`header`, `row` gesture), `App/Todo/MeetingsView.swift` (sidebar badge, `MeetingRunView` row), `App/Notes/TagsView.swift` (project + note rows, `:190`), `App/Todo/TaskDetailView.swift` (`:117-121`) | ■ | |

Never edited by any Track A spec: `Notetaker.xcodeproj` (generated — see below), `Notetaker 2…5.xcodeproj`, `specs/ui-program/`, `specs/ux-phase3/`, `PLAN.md`, `FEATURES.md`, `Packages/{VaultKit,IndexKit,CalendarKit,ProjectKit,ConversionKit,AIKit,SecurityKit,AppIntentsKit,MCPKit,RemoteServer,ProofKit}`.

## Hard constraints (every spec)

- **Files are truth; the index is derived.** Task mutations go through `VaultIndexService` and its drift-protected `TaskLineToggler.locate` path. A4's undo writes the removed lines back into the note file; nothing about a deleted task is kept anywhere that a rescan could not make irrelevant (the undo receipt lives in memory for seconds).
- **One token parser.** No spec parses `>`, `!`, `#`, `@`, `?` tokens itself. `DueDateText` takes the ISO day string the index already holds.
- **Mac toolbar-bridge trap.** No new `.toolbar`, `.navigationTitle`, `.searchable`, `.inspector`, `.safeAreaInset` header or translucent material on a Mac detail pane. Never `.toolbar(.hidden, for: .windowToolbar)`. New chrome on the Mac is in-content and opaque (`DS.Colors.surfaceHeader`). The existing `.toolbar` on To-Do and Projects detail panes is not touched by Track A (audit P4/T12: separate decision).
- **Pure packages stay pure.** `TaskEngine` and `MarkdownKit` additions are Foundation-only with no I/O; they are built and tested on Linux by `linux-packages`. `DesignKit` is SwiftUI-only: no file or network I/O, no `UserDefaults`, no import of another package, never imports the app.
- **Deployment floor is iOS 26.0 / macOS 26.0.** No 27-only API. Everything named in these specs exists on 26.0.
- **Swift 6 language mode in packages** (`swift-tools-version: 6.0`): new public types are `Sendable` where they are values; UI classes are `@MainActor`.
- **No rescans.** Nothing here calls `rescan()`, `reindexFromDisk()` or `notesModel.refresh()`.
- **No behaviour change outside the spec.** In shared files, edit the named hunks only.

## How builders work (no Xcode on ClaudeBox)

Builders cannot compile, run `xcodegen`, `swift test`, `swiftformat` or `scripts/verify.sh`. The loop is:

1. Branch from `ui/program` (the integration branch, which holds these specs; `ui/a<n>-<slug>`), implement the spec, commit with the `UI A<n>:` prefix. The commit also adds one PROGRESS.md row (rows 248–249 are taken; wave 2 uses A2 = 250, A4 = 251, A5 = 252 and wave 3 uses A3 = 253, A6 = 254, so parallel branches do not collide; never rewrite another row's text).
2. `git push -u origin <branch>` and open a **draft** PR into the integration branch (`gh pr create --draft --base ui/program`).
3. Wait for CI (`.github/workflows/ci.yml`) and read the logs with `gh run view --log-failed`:
   - `build-and-test` (macOS): `xcodegen generate`, `swift test` in **every** `Packages/*/` (so `DesignKit` needs a test target with at least one test), then the macOS and iOS Simulator app builds.
   - `format`: `swiftformat --lint .` with SwiftFormat 0.62.1 and the repo's `.swiftformat`.
   - `linux-packages`: TaskEngine, MarkdownKit, CalendarKit, ProjectKit, IndexKit, AIKit, MCPKit, RemoteServer on `swift:6.4-noble`.
   - **Reading failures from ClaudeBox:** `gh run view --log-failed` cannot work here (the Actions log host is outside the egress allowlist). CI (since 6e5d3dd on `ui/program`) calls `scripts/ci-annotate.sh` on failure, so each failing step re-emits its error lines as annotations: `JOB=$(gh run view <run> --json jobs --jq '.jobs[]|select(.conclusion=="failure")|.databaseId')` then `gh api repos/rchaight/notetaker/check-runs/$JOB/annotations --jq '.[].message'`.
   - **Lint locally before every push:** SwiftFormat 0.62.1 for Linux (same version as CI) is at `/tmp/claude-1500/s/555161147417/scratchpad/sf/x/swiftformat_linux` — run `<that path> --lint .`, or `<that path> <files>` to fix formatting. A missing binary is not a blocker; the `format` job still catches it.
4. Fix and push until all three jobs are green. Then run the spec's **grep acceptance** list locally and paste the output into the PR description.
5. Mark the PR ready and report. The orchestrator runs a fresh critic on spec + diff + CI output and, on `pass`, merges the PR into `ui/program` so the next wave can branch from it. Robert runs `scripts/verify.sh 3 --install` and every merged spec's device checklist on the Mac before `ui/program` merges into `main` (at the end of Track A). Nothing reaches `main` on CI alone.

`Notetaker.xcodeproj` is generated and tracked. Builders never edit it; CI regenerates it for the build. After a merge that changes `project.yml` or adds files, Robert's `verify.sh` run regenerates it and he commits the result.

### SwiftFormat rules that bite when you cannot run the formatter

The `format` job is the oracle; these are the usual causes of a red run in this repo (`.swiftformat`: Swift 6.0, indent 4, max width 120, `wrapMultilineStatementBraces` and `andOperator` disabled):

- Lines over 120 columns: wrap arguments one per line.
- `#if` bodies are indented one level (see any `#if os(macOS)` in `AppShell.swift`).
- Imports sorted alphabetically (`DesignKit` before `IndexKit`; `@testable import X` sorts by `X`), one blank line after them.
- Access control goes on the extension: `public extension DS { struct RGB … }`, not `extension DS { public struct RGB … }`.
- No `= nil` on optional `var`s (`var open: ((TaskRecord) -> Void)?`), no redundant `self.`, no redundant `return` in single-expression bodies, no redundant type annotations.
- Trailing commas in multi-line array/dictionary literals; none in single-line ones.
- Ranges are spaced: `1 ... 4`, `0 ..< n`.
- Hex literals are upper case: `0xFF3B30`.
- A private declaration that is no longer used is a lint failure: delete what you orphan.
- Unused closure parameters become `_`.

## Decisions taken in the specs (Robert can override)

1. **Chips keep coloured text**, on an opaque tinted pill, with fixed sRGB values per hue chosen for ≥ 5.0:1 in both appearances (table in 01). The alternative (primary text + hue dot) is one line in `ChipView` if the result looks too heavy.
2. **`DueDateText` copy**: "Yesterday", "N days overdue", "Today", "Tomorrow", weekday within 6 days, "Dec 22", "Jan 5, 2027"; a start date reads "Starts Fri" / "Started Dec 1". Relative words are English; dates follow the system locale. (02)
3. **Task delete removes the task's nested block** (indented subtasks and note bullets directly under it), not just the one line, and Undo restores the block. Today's line-only delete leaves orphaned indented lines. (04)
4. **Undo that cannot find its place appends** the lines at the end of the note and says so, rather than failing. (04)
5. **The lock screen replaces the content** instead of covering it, on both platforms. On the Mac this costs the same as a tab switch (one tab is mounted at a time already). On iPhone an open sheet or a pushed navigation level is lost when the app locks. (03)
6. **Editor size stays a point value** ("size at the standard text size") and is multiplied by the Dynamic Type ratio on iOS; the Mac has no Dynamic Type, so ⌘= / ⌘− and Settings remain the only control there. The stored maximum rises from 28 to 40 pt. (05)
7. **To-Do shortcuts**: ⌘↩ complete, ⌘O open details, ⌘T due today, ⌥⌘T due tomorrow; Space / Return / ⌫ (complete / open / delete, with A4's Undo) work while the list has focus. Delete has a menu item but no menu key: ⌘⌫ as a global key equivalent would take "delete to start of line" away from text fields in the Task and Settings windows. (06)
8. **⇧⌘I alias** is an invisible button in the Mac editor's tool row, because a SwiftUI menu item has one key equivalent. (06)

## Robert's answers (2026-12-14)

1. **Lock replaces content** (decision 5) — accepted, including the per-view state reset on unlock.
2. **Delete removes the task and its nested block** (decision 3) — accepted; `includingNestedBlock` stays `true`.
3. **Mac Task and Settings windows close on lock** — added to A3 (step 1b). Unsaved edits in an open Task window are lost on lock, the same as a relaunch.
4. **The iOS `HeadlessVaultWriter.vaultRoot()` bug** (Siri/Shortcuts Add Task / Create Note cannot reach the vault on the phone) is fixed now as a separate `FIX:` on `ui/a0-fix-headless-vault-root`, outside Track A's file sets.
5. Notes sidebar strip on iPhone stays 24 pt after A3 (Track B 02 restructures it); widget rows use `DS` / `ChipView` / `DueDateText`, not `TaskRow` — both as the specs say.

## Risks

- **Nothing here was compiled.** Signatures were checked against the code by reading; the first CI run of each branch is the real compile check. Budget two or three CI round-trips per spec.
- **A2 is the largest diff** (11 call sites, 7 files) and changes row hit-testing (text tap becomes a `Button`). Mac list selection and iOS swipe actions are on its device checklist.
- **A5's Dynamic Type path only compiles for iOS in the app's simulator build**; EditorKit's package tests run on macOS, so the iOS branch has no unit test. The pure ratio maths is tested on both.
- **A6's focus-scoped keys** (`onKeyPress`, `onDeleteCommand` on a `List`) and the invisible alias button are inferred from the API, not run. Each has a stated fallback.
- **A1 changes colours everywhere chips and tag text appear**, including the editor's tag pills. All contrast numbers are computed from sRGB values, not measured on a display.

## Device checklist for Robert (all specs; each spec repeats its own)

Run after each merge: `scripts/verify.sh 3 --install`, then on the Mac (light and dark) and on the phone (`scripts/install-ios.sh --yes`):

- [ ] A1: chips readable in light and dark on To-Do, Board, Matrix, Reading mode and the editor's tag pills; a label's colour is the same in the To-Do list, the editor and Reading mode; Increase Contrast switches chip text to primary.
- [ ] A2: every task list shows "Today / Tomorrow / Fri / Dec 22 / N days overdue"; tapping a row's text opens details everywhere, including Board, Matrix and Agenda cards; context menu has Reschedule; VoiceOver reads one element per row with Complete / Tomorrow / Open in Note / Delete actions.
- [ ] A3: VoiceOver names every icon button in the ribbon, both sidebars, the format bar and the tab strip; locked app exposes nothing but the lock screen to VoiceOver and the keyboard; unlock returns to the same tab and note.
- [ ] A4: swipe-delete shows Undo; Undo puts the line back where it was (check the file); batch delete asks first; editing the note between delete and Undo still restores.
- [ ] A5: change the iPhone text size (Control Centre) with a note open — Source, Live and Reading resize at once; AX3 is usable; Quick Add shows its buttons at AX3; the Mac editor is unchanged at default settings.
- [ ] A6: on the Mac, select tasks and use ⌘↩, ⌘T, ⌥⌘T, ⌘O and Space / Return / ⌫; ⌘I and ⇧⌘I both italicise.
