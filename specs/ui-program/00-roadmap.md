# UI review + market-gap program — roadmap (M9.10)

Written 2026-12-14 on ClaudeBox from `main` @ `990f0f0`. Inputs (scratchpad, not kept in the repo; key findings are restated here):

- **UI audit** — code-only review against the ui-ux-pro-max knowledge base + Apple HIG (no device run; items marked *[device]* need confirming on hardware).
- **Market review, notes side** — Obsidian (native iOS 1.16, Quick Capture), Bear 2.8–2.9 (MCP), NotePlan 3.22 (MCP, timeline, widgets), Apple Notes 26–27, Craft, Capacities, Logseq DB, iA Writer / Ulysses (Liquid Glass keyboard bars).
- **Market review, tasks side** — Things 3.25, Todoist, TickTick, OmniFocus 4.9, Reminders 26–27, Sunsama, Akiflow, Structured, Fantastical (AlarmKit), Amie (MCP).

## Robert's decisions (2026-12-14)

1. Scope: **all four tracks** — A UI foundation, B UX Phase 3 revised, C capture & alerts, D planning rituals.
2. Order: **foundation first** — Phase 3's iPhone surfaces are built on A's components, not retrofitted.
3. Verify path: **branches + CI, Mac checks**. Builders run on ClaudeBox (no Xcode/Swift): one branch per spec → draft PR → GitHub CI (`build-and-test` macOS build + package tests, `format` swiftformat; `linux-packages`) must be green → Robert runs `scripts/verify.sh 3 --install` + the spec's device checklist on the Mac → merge. Nothing merges on CI alone.
4. iPhone launch tab: **a Settings choice, default Today**.

Carried forward unchanged: the Phase 3 decisions in `specs/ux-phase3/00-overview.md` (four tabs + Search, header option (c), Mac keeps its Calendar tab and gets no Today mode, Release on the phone), every CLAUDE.md invariant (files are truth, one token parser, no rescans from new surfaces, Mac toolbar-bridge trap, remote server read-only).

## What the reviews established (verified in code 2026-12-14)

| finding | evidence |
|---|---|
| Accessibility near-absent: 2 `.accessibility*` modifiers in the whole UI; 19 `onTapGesture` actions; icon-only helper buttons unlabeled | grep over `App/`, `Widgets/`, `EditorKit` |
| The task row is built ~9 separate ways (To-Do, subtasks, Logbook, Meetings, Projects, Tags, Board, Agenda) with diverging chips/menus/dates | audit §To-Do |
| Task delete (single + batch) has no confirm and no undo | `TodoView.swift:495-497`, `:766`, `:780` |
| Lock screen is an `.overlay` over live content | `AppShell.swift:79-83` |
| Editor text ignores Dynamic Type (absolute pt, read at launch, capped 28 pt); fixed-size sheets/columns | `EditorFontPreferences.swift:29,93`, `MarkdownTheme.swift:36`, `TodoView.swift:590`, `CalendarView.swift:194` |
| No design-token layer; selection tint at 4 opacities; priority/kind palettes copied 3–4× and disagree; light-mode chip contrast ≈2–2.5:1 | `TaskChips.swift`, `MeetingsView.swift:465` |
| Dates shown as raw ISO on every task surface | audit §cross-cutting |
| `editorPane minWidth: 380` > 375 pt phone width | `NotesView.swift:954` |
| One `.glassEffect` in the app despite FEATURES.md's Liquid Glass requirement | `NotesView.swift:1643` |
| `HeadlessVaultWriter.vaultRoot()` is nil on iOS unless a custom vault is set, so Siri/Shortcuts Add Task / Create Note fail on the phone when the app UI isn't alive | `UbiquityContainer.swift:23-25`, `HeadlessVaultWriter.swift:11-16` |
| No notifications, Control Center control, Live Activity, AlarmKit or Watch; widget is read-only, no deep links; no Share Extension | grep; `Widgets/TodayTasksWidget.swift` only |
| Semantic search exists (embeddings in `VaultIndexService`, `AIKit/EmbeddingProvider`) but surfaces only as unlabelled extra hits in the Notes sidebar search | `NotesView.swift:300-305` |

Market position: Notetaker leads on plain-file ownership + rebuildable index, the deepest inline task grammar written back to source, PM/Gantt/Meetings over the same tasks, per-note locking honoured by MCP/export, and the three-layer MCP setup. It trails on **iPhone capture, alerts, interactive widgets, time-blocking and planning rituals** — exactly where the 2026 market moved.

## Tracks, waves and specs

Integration branch: `ui/program` (holds this roadmap, the specs and the PLAN.md M9.10 section). Each spec = one builder pass = one branch `ui/<id>-<slug>` off `ui/program` = one draft PR **into `ui/program`** (CI runs on every pull request). Robert merges `ui/program` → `main` at each track boundary after `verify.sh` and the device checklists. Commit prefix `UI <id>:` (e.g. `UI A2: shared TaskRow`). Each commit carries its PROGRESS.md row; parallel branches will collide on row numbers — renumber at merge, never rewrite another row's text.

### Track A — UI foundation (`specs/ux-foundation/`, written now)

Shared names both A and B rely on (the A specs may refine signatures, not rename):

- `Packages/DesignKit` — new SwiftUI-only package (no I/O, no app import, no other package deps): `DS` tokens (type scale mapped to text styles, spacing scale, radii, semantic colours incl. selection, priority and `?kind` palettes with AA-contrast chip styles, glass-usage helpers), `ChipView`, `UndoToast` + `UndoCenter`, `IconButton` (labelled, ≥44 pt hit area on iOS).
- `TaskEngine.DueDateText` — pure, Foundation-only, locale-aware human date labels ("Today", "Tomorrow", "Fri", "Dec 22", "3 days overdue") with table tests (Linux CI).
- `App/Todo/Components/TaskRow.swift` — the one task row; variants via a style enum, not forks.

| spec | what | depends on |
|---|---|---|
| A1 | DesignKit package + tokens + chips (contrast-checked) + `IconButton`; adopt in `TaskChips.swift` and the duplicated palettes | — |
| A2 | `DueDateText` (TaskEngine) + shared `TaskRow`; migrate all ~9 task-row sites | A1 |
| A3 | Accessibility pass: label every icon helper, `onTapGesture`→`Button`, selected/expanded traits, lock screen hides content from VoiceOver + keyboard focus | A1 (uses `IconButton`) |
| A4 | Task delete: batch confirm + `UndoToast` undo that restores the exact source line through `VaultIndexService` (files stay truth) | A1 |
| A5 | Dynamic Type: editor sizes relative to text styles (live, uncapped to AX sizes), remove fixed sheet/column sizes and `.system(size:)` fonts | A1 |
| A6 | Mac keyboard: To-Do complete/reschedule/delete shortcuts via `ShellCommand`; ⌘I italic (⇧⌘I kept as alias) | A2 |

Waves: **A1** → **A2 ∥ A4 ∥ A5** (A2 owns task-row view files; A4 owns `TodoView` delete paths + `VaultIndexService`; A5 owns EditorKit + sheet sizes — the A1 spec assigns exact file ownership) → **A3 ∥ A6** (A3 touches many views, so it runs after the row migration).

### Track B — UX Phase 3, revised (`specs/ux-phase3/`, amended now)

Re-baseline the five specs from `c7aa738` to current `main`, and fold in `06-amendments.md`:

- **Build on A:** `TodayView`, `SearchView`, `BrowseView` use `TaskRow`, `DueDateText`, `DS`, `IconButton`; widget rows use `DS` + `DueDateText` only (`TaskRow` lives in the app target).
- **Launch tab:** Settings choice (Notes · Tasks · Today · Browse), default **Today**.
- **Editor (02):** accessory-bar buttons 44 pt; on iPhone the accessory bar replaces the format row (no duplicate); long-press on token buttons offers choices (`>` → Today / Tomorrow / Friday / Pick date); remove `minWidth: 380` on iOS; Notes sidebar icon strip to 44 pt targets.
- **Today (03):** `TodayTask` gains optional `start`/`end` (unused until D1, so time-blocking doesn't force a rewrite); prev/next-day arrows; collapsed Tomorrow footer.
- **Deep links (04):** route table designed for widgets **and** notifications (`notetaker://today`, `notetaker://task/<id>`, `notetaker://note/<path>`, `notetaker://capture`); widget check-off (interactive, AppIntent) promoted from stretch to goal.
- **Search (05):** keyword hits ship as specced; a second provider wraps the existing embeddings behind `NoteSearchProviding` (semantic toggle in the Search tab) if the index already stores vectors on iOS — otherwise stays the Track S seam.
- **Shell (01):** the in-place "‹ Browse" swap loses swipe-back — prove on device, fall back to a `NavigationStack` push if it feels wrong; iPhone task-detail layout (labelled pickers, Cancel/Save in nav bar, discard-edits guard); calendar header that fits 375 pt.
- **Acceptance (all):** VoiceOver labels on every new control, Dynamic Type to AX3 without truncating primary actions.

Waves (from the Phase 3 overview, unchanged in shape): **05 ∥ 02 ∥ 03-pkg** → **01** → **03-app** → **04**.

### Track C — capture & alerts (`specs/capture-alerts/`, written when B is merged)

| spec | what |
|---|---|
| C1 | Time-of-day token: `>fri 9:30` / `>2026-12-18T09:30` in `TaskTokenParser` (+ rewriter, style ranges, autocomplete, tests — one pass, per CLAUDE.md) |
| C2 | Due-task notifications: `UNUserNotificationCenter` schedule **derived from the index** (rebuilt on index change, never stored as truth); actions Complete / Tomorrow / Snooze routed through `VaultIndexService`; optional morning digest; per-platform Settings |
| C3 | Interactive widgets: check-off AppIntent shared by Home Screen, Lock Screen (accessory families) and Control Center "New Task" / "Today's note" controls; capture widget |
| C4 | Share Extension (PLAN M5 open box): text/URL/file → Inbox, today's note, or a chosen note; destination chip; saves via the headless vault writer |
| C5 (opt.) | Live Activity for a focus task; AlarmKit for `!p1` timed tasks |

### Track D — planning rituals (`specs/planning/`, written when C2 is merged)

| spec | what |
|---|---|
| D1 | Time-blocking: drag a task onto the Today/Calendar timeline → time-block token on the source line (C1 grammar); optional EventKit event in a dedicated calendar (first write-path into EventKit — needs its own permission + design) |
| D2 | Plan-my-day sheet from Today: yesterday's leftovers (roll / reschedule / drop), free-hours bar from calendar, reflection line written into the daily note |
| D3 | Weekly review: per-project `reviewed:` frontmatter + interval, stalled-project and `?waiting` checks, a review queue surface |

### Not in this program (raised by the reviews; separate decision)

- Opt-in **write** tools on the local stdio MCP server (Bear/NotePlan/Craft MCPs write). A security change to MCPKit; would need its own design doc. The remote server stays read-only regardless.
- Favorites vs Pinned vs Bookmarks consolidation (three near-duplicate concepts) — needs Robert's call.
- Bases-style property views, web clipper, Watch app, graph-view rework.

## Process

Per `/delegate`: specs written by a Fable spec-writer, shown to Robert before building; builders default to `sonnet` (`haiku` for mechanical sweeps, one attempt), in worktrees whenever file sets overlap; a fresh Fable critic per wave reads only specs + diff + CI output; max 3 critique rounds. Builders cannot run `verify.sh` on ClaudeBox — their self-check is green CI on the draft PR plus a grep-based acceptance list in each spec; device checklists go to Robert.
