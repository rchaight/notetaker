# 06 — Amendments to UX Phase 3 (Track B of the UI program)

> **Re-baselined 2026-12-15 on `ui/program` @ `efb9477`, after Track A merged: see §15** (corrections, resolved "Track A will…" notes, conflicts for the orchestrator, Track A component notes). §1, §3, §5 and §12 were updated in place where Track A changed what they describe.
> Written 2026-12-14 against `main` @ `990f0f0`. Source: `specs/ui-program/00-roadmap.md` ("Track B — UX Phase 3, revised") and Robert's four decisions there. Evidence ids (S3, N1, E2, T3, D1, C1, W1 …) are the finding numbers in the UI audit; "market" refers to the market reviews summarised in the roadmap's "What the reviews established" table.

**How to read this.** Specs 01–05 already contain the amended design, marked "amended, 06 §n" where it changed. This file is the change record: what each amendment is, which spec carries it, the design in brief (the spec has the full code), how it is accepted, and why. Where this file and a spec disagree, **the spec wins** and the disagreement is a bug in this file. Builders read their own spec, then §1, §2 and §15 here; the other sections are for review.

| § | amendment | spec |
|---|---|---|
| 0 | corrections found while re-baselining | 00–05 |
| 1 | build on Track A | all |
| 2 | accessibility and Dynamic Type are acceptance | all |
| 3 | launch tab is a Settings choice, default Today | 01 (+04) |
| 4 | Browse back: push Calendar, back button + edge swipe for the rest, device gate, fallback | 01 |
| 5 | task detail on iPhone | 01 |
| 6 | calendar header that fits 375 pt | 01 |
| 7 | Quick Add sheet on iPhone | 01 |
| 8 | the accessory bar replaces the format row on iPhone | 02 |
| 9 | accessory bar: 44 pt, order, tap = sigil, touch-and-hold = choices, Pick Date | 02 |
| 10 | no `minWidth: 380` on iOS; Notes list bar instead of the icon strip | 02 |
| 11 | Today: time-block fields, day stepping, Tomorrow group, loading state | 03 |
| 12 | one deep-link route table for widgets and notifications | 04 |
| 13 | widget check-off is a goal | 04 |
| 14 | Search: a "Related" section from the stored embeddings | 05 |
| 15 | re-baseline after Track A (`efb9477`): corrections, resolved notes, conflicts, component notes | 00–05 |

---

## §0 Corrections found while re-baselining (`c7aa738` → `990f0f0`)

`git diff c7aa738 990f0f0 --stat`: 15 files, of which four are cited by these specs. Everything in `AppShell.swift`, `TodoView.swift`, `VaultIndexService.swift`, `SettingsView.swift`, `CalendarView.swift`, CalendarKit, `CalendarService.swift`, `NotesModel.swift`, `IndexDatabase.swift` that the specs cite was re-read and still matches (ranges are restated in each spec's "Verified findings"). What did not:

| was | is | fixed in |
|---|---|---|
| iOS `MarkdownEditor` line numbers (representable, `makeUIView`, `updateUIView`, coordinator, `handleCheckboxTap`) | all shifted by `0cad24b` (+52 lines): representable `:1224`, `makeUIView` `:1308-1343`, `updateUIView` `:1345-1395`, pending-command block `:1380-1394`, coordinator `:1398`, `lastCommandID` `:1414`, `handleCheckboxTap` `:1774-1782` | 02 |
| `updateUIView` only applied commands | since `0cad24b` it also has an outside-swap block (`:1364-1370`) that resets the text view when its text differs from the binding; an accessory bar that edits text without publishing would be undone by it | 02 §H (publish synchronously) |
| "`textViewDidEndEditing` resets …" | the iOS coordinator has no such delegate method; the spec now adds it | 02 |
| wrap strings for bold/italic/etc. were said to live in `formattingControls` | they live in `ShellCommand.editorCommand` (`App/Shell/ShellCommands.swift:234-252`) | 02 |
| removing the format row was treated as free | the link sheet (`NotesView.swift:1437`) and the image `fileImporter` (`:1370-1384`) are attached to format-row views; removing the row removes them unless they are re-hosted | 02 §B |
| NotesView iOS header range | `:1123-1136` | 02 |
| widget `prefix(4)` at `:76` | `:74` | 04 |
| `project.yml` info properties `:88-120` | `:104-132` | 04 |
| "saved searches are a string array in UserDefaults" | one JSON string in `@AppStorage("savedNoteSearches")` (`NotesView.swift:80`, decoded at `:2427`) | 05 |
| "the FTS sanitizer splits on whitespace" | it splits on a single space; `FTSQuery.sanitized` keeps that exactly | 05 |
| "a file is not compiled until referenced" | every file under `App/` compiles (directory sources) | 05 |
| "uncommitted Meetings-linker edits may move lines" | merged (`6aa5aa5`, `0b7cf0f`) | 00 |
| "semantic search has no UI" (roadmap table) | the Notes sidebar already merges semantic ids into its results, unlabelled (`NotesView.swift:300-305`, `:2724-2727`); it has no *visible* UI | 05, §14 |
| "widget rows use `TaskRow`" (roadmap) | impossible: `TaskRow` lives in the app target and takes a `TaskRecord`; the widget has neither. Widget rows use `DS` and `DueDateText`, which A1 links into the widget | 04, §1 |
| CI job "`lint`" (roadmap) | the job is named `format` | 00 |

Found on the way, **not fixed by Phase 3** (reported to Robert): `HeadlessVaultWriter.vaultRoot()` returns nil on iOS (`wellKnownDocumentsURL` is macOS-only), so the "Add Task" / "Create Note" App Intents cannot reach the vault on the phone unless the app's UI is alive. Spec 04 does not depend on it (its completion path resolves the vault itself) and Track C1 (capture) must fix it.

---

## §1 Build on Track A — modifies all specs

**Design.** Track A is merged into `ui/program` (`efb9477`). Phase 3 branches start from `ui/program`, open their PRs into `ui/program`, and use (names and signatures checked against the built code, §15):

| need | use (Track A) | not |
|---|---|---|
| spacing, type, colours | `DS.Spacing.{xxs…xxl}`, `DS.Typography.*`, `DS.Colors.*` (e.g. `surfaceHeader`, `currentFill`) | literals, `Color.accentColor.opacity(0.18)` |
| an icon-only button | `IconButton("Title", systemImage: "…") { }` (44 pt target on iOS, labelled) | `Button { } label: { Image(systemName:) }` |
| a tappable row | `RowButton(isSelected:action:label:)` or a `Button` in a `List` | `onTapGesture` |
| a chip | `ChipView(_:hue:systemImage:)` | a local capsule |
| a task row (03) | `TaskRow(task:style: .list, labels:noteName:isCompleting:actions:)` with `TaskRow.Actions(toggle:open:openInNote:reschedule:)` (`delete:` and `select:` left nil; the default `style` is `.compact`, so name it) | a private row view |
| a date in words (03, 04) | `DueDateText.label/spoken/dayHeading`, `SmartBuckets.isoDay(offsetFromToday:today:calendar:)` | `TodoView.tomorrowISO()`, raw ISO |

Rules: Phase 3 branches do not edit `Packages/DesignKit` or `App/Todo/Components/` (`TaskRow.swift`, `DueDateLabel.swift`); a missing capability is reported, not patched in (the orchestrator routes it; §15.4). Line numbers in specs 01–05 were re-read at `efb9477`; the symbol next to a number is the reference. The former "skip if Track A already did this" notes are resolved (§15.2): A3 did **not** title the task-detail pickers (01 does all four) but did label the complete circle (01 keeps that label); A3 **did** label `formatButton`, the Text Style / Insert menus and `linkButton` (02 changes only their frames). Hand-offs from Track A to this track, all confirmed in the code: A3 left the Notes sidebar icon strip (dense `actionIcon`s) to 02; A5 left `editorPane`'s `minWidth: 380` to 02; A5 replaced Quick Add's 200 pt detent with `[.medium, .large]` and 01 moves that sheet (keep it resizable); A3's lock screen replaces `shellContent`, which every new tab lives in (`00-overview.md`, "Lock screen").

The widget is the exception to `TaskRow`: its rows are plain SwiftUI using `DS` colours and `DueDateText` (see §0).

**Acceptance.** In each new Phase 3 file: no private task-row view, no `Color.accentColor.opacity(` literal, no hand-built icon button; `git diff --stat origin/ui/program -- Packages/DesignKit App/Todo/Components` is empty on every Phase 3 branch.

**Why.** Robert's decision 2 (foundation first). The audit found the task row built about nine ways and the selection tint at four opacities; building Today, Browse and Search on private copies would add a tenth and a fifth.

## §2 Accessibility and Dynamic Type are acceptance — modifies all specs

**Design.** Rules for every file a Phase 3 spec creates, and every view it adds to an existing file:

1. Every control has a VoiceOver name: `IconButton` (title required), `Button("Title", systemImage:)`, or a `Label` with `.labelStyle(.iconOnly)`. Pickers and toggles keep their title and use `.labelsHidden()` when the title should not be drawn.
2. Actions are `Button`s (or `NavigationLink`, `Link`, `Button(intent:)`), never `onTapGesture`.
3. Composite rows read as one element: `.accessibilityElement(children: .combine)` on event rows and search results; section titles carry `.isHeader`; the selected/current item carries `.isSelected` or says "now".
4. Text uses text styles (`.body`, `.headline`, `DS.Typography.*`), never `.font(.system(size:))`; rows have no fixed height; titles may wrap (`lineLimit(2…)`), primary actions may not truncate.
5. Minimum target 44 × 44 pt on iOS, with one documented exception: the widget's check circle is 28 pt because a medium widget row is about 30 pt tall (04).
6. UIKit chrome (the accessory bar): 44 pt buttons, `accessibilityLabel` on each, touch-and-hold choices mirrored as `accessibilityCustomActions`, `UILargeContentViewerInteraction` on the bar, and the bar's own text capped with `maximumContentSizeCategory` so it stays one row.
7. Motion: new animations check `accessibilityReduceMotion`.

**Acceptance (per spec, in addition to its own).** (a) the spec's grep: `grep -nE 'onTapGesture|\.system\(size:' <new files>` prints nothing; (b) Robert's VoiceOver pass on the spec's surfaces finds no unnamed control; (c) at Larger Text AX3 (`accessibility3`, body 40 pt) the surface scrolls, nothing overlaps, and its primary actions (named in each spec) are fully visible and tappable.

**Why.** The audit's headline finding: two `.accessibility*` modifiers in the whole UI and 19 `onTapGesture` actions. Track A fixes the existing surfaces; Phase 3 must not add new debt.

---

## §3 Launch tab — modifies 01 (and 04 for the deep-link interaction)

**Design.**
- Key `ui.launchTab` (`AppShell.launchTabKey`), values `AppShell.launchTabs = ["notes", "todo", "today", "browse"]`, default and fallback `"today"`. Read once, in the iOS branch of `AppShell.restoredTab()`, when `selectedTab` is created. macOS is unchanged (it keeps restoring `ui.selectedTab`).
- Settings › General (iOS only), a new section above "Feedback":
  - header **Launch**; `Picker("Open on", selection: $launchTab)` with rows **Notes**, **Tasks**, **Today**, **Browse**;
  - footer: "The tab Notetaker shows when it starts. Opening the app from a widget or a link goes straight to that item instead."
- State restore: none across a cold start (the launch tab always wins); a warm resume keeps the tab and navigation that were showing; `browseDestination` and Today's `dayOffset` are not persisted. Search cannot be a launch tab. **With App Lock on (A3), a resume that locks is in between:** the tab and `browseDestination` (state on `AppShell`) are kept, while navigation inside a tab, open sheets, Today's `dayOffset` and the search query start fresh, because the lock screen replaces the shell (§15.3 C2). An app that launches locked unlocks onto the launch tab.
- Cold-start deep link: **the link wins.** `route(_:)` assigns `selectedTab` after `restoredTab()` ran; a link that arrives before the index is ready, or while the app is locked, is parked, so the launch tab (or the lock screen) shows for that moment and then the link's destination replaces it (04 §E; §15.3 C1).
- Because Today is now what a cold start shows, 03 gives it a loading state (§11).

**Acceptance.** Fresh install opens on Today; choosing Notes and relaunching opens Notes; a stored unknown value opens Today; a widget tap on a cold launch with the setting on Notes ends on the widget's destination; the Mac still reopens on its last tab.

**Why.** Robert's decision 4. Market: the leading task apps open on a Today view; the notes-first users keep their choice.

## §4 Browse back — modifies 01

**Problem.** Projects, Meetings and Tags are `NavigationSplitView`s; pushing one inside Browse's `NavigationStack` nests navigation containers (double bars, broken back stack). The first version swapped them in place with a "‹ Browse" button, which loses the edge swipe.

**Design.**
- **Calendar is pushed for real** (`navigationDestination(isPresented:)`; `CalendarView(openDailyNote:embedded: true)` drops its own `NavigationStack`), so it has the system back button and swipe.
- **Projects, Meetings, Tags stay swapped in place**, with `browseBackButton(_:)` on each one's sidebar column: a leading "‹ Browse" button, plus a 20 pt leading-edge strip whose rightward drag (≥ 60 pt, under 40 pt vertical) goes back. The strip exists only at the destination's root; inside a pushed detail the system's own swipe pops one level.
- Re-tapping the Browse tab returns to the list.
- **Device gate (Robert):** root swipe goes to Browse; detail swipe pops one level; leading row swipes still work away from the edge; VoiceOver reads the button as "Browse".
- **Fallback if it feels wrong** (the roadmap's "fall back to a `NavigationStack` push"): give each of the three views an `embedded` mode that, on compact width, renders its sidebar list as the root of the caller's stack and pushes its detail with `navigationDestination`, instead of owning a `NavigationSplitView`. That touches selection handling in three views (about 100 lines each) and is its own spec, **07**, written only on Robert's call. Not attempted in 01 because it changes three working screens to fix a gesture that may be fine.

**Acceptance.** 01's acceptance 3–4 plus the gate.

**Why.** S3 (six tabs overflow into "More") forces a Browse tab; the roadmap flagged the lost swipe as the shell's main risk. Pushing Calendar removes a quarter of the risk for free.

## §5 Task detail on iPhone — modifies 01

**Design** (`TaskDetailView.swift`; the Mac window keeps its layout and footer).
- Controls get real titles, still hidden visually: `Picker("Priority")`, `Picker("Kind")`, `Toggle("Milestone")`, `DatePicker("Due date" / "Start date")`.
- iOS: `NavigationStack`, inline title **Task**, **Cancel** (leading) and **Save** (trailing) in the nav bar; the bottom Cancel / Save / Save & Exit footer is macOS-only.
- Discard guard: `isDirty` (mirrors `saveLine`'s own conditions, plus extras ≠ `loadedExtras`); `.interactiveDismissDisabled(isDirty)`; Cancel with edits asks **"Discard changes?"** → **Discard Changes** (destructive) / **Keep Editing**.
- Reload guard: `load()` returns early while `isDirty` for the same task, so a `tasksVersion` bump does not wipe staged edits (today it reloads the form on every bump, `:56`).
- Complete circle 44 pt; its label stays A3's "Complete" / "Reopen" (§15.1; the first version said "Complete task" / "Reopen task"); the priority control may use the full row on iOS.

**Acceptance.** VoiceOver names all four controls; swipe-down with edits does nothing; Cancel asks; Save writes the line and closes; at AX3 Cancel and Save are whole; the Mac Task window is unchanged.

**Why.** D1 (unlabelled controls), D3 (bottom buttons in a sheet, silent discard on swipe-down).

## §6 Calendar header at 375 pt — modifies 01

**Design.** iOS-only header, two rows: row 1 `‹` · title (headline, up to 2 lines, centred, header trait) · `›`; row 2 Day/Week segmented picker (max 200 pt) · spacer · **Today** · daily-note icon button ("Open daily note"). The macOS single row is untouched. Arrows are `IconButton("Previous day" / "Previous week" …)`.

**Acceptance.** On a 375 pt phone nothing truncates at the default size; at AX3 the title wraps and all five controls are reachable; VoiceOver names the arrows by the current range.

**Why.** C1: the one-row header holds six items and cannot fit 375–430 pt.

## §7 Quick Add sheet on iPhone — modifies 01

**Design.** `QuickAddSheet` (extracted so Today, Browse and `notetaker://capture` can present it). iOS: `NavigationStack` + `Form`; title **New Task**; **Cancel** / **Add** in the nav bar (Add disabled while the field is blank); field placeholder "email dean tomorrow !p1 #admin"; the "Add to" destination picker; the existing help line as the section footer; detents `[.medium, .large]`. macOS keeps today's layout.

**Acceptance.** Same parsed line as before; at AX3 the field, picker, Cancel and Add are visible (the sheet can be pulled up); success haptic on add.

**Why.** T3 (fixed 200 pt detent clips at large sizes), T8 (instructions crammed into a placeholder).

---

## §8 The accessory bar replaces the format row on iPhone — modifies 02

**Design.**
- Compact width (iPhone): **no in-content row.** Nav bar: inline title, a **mode button** (tap = Reading ⇄ the last editing mode; menu = Source / Live Preview / Reading; label "Editor mode: <mode>"), and **⋯** ("Note actions") holding everything else, including Insert Image…, Edit Link… and, on a daily note, Previous Day / Next Day.
- Regular width (iPad): one row, format cluster + mode picker, 44 pt targets; the keyboard bar there shows only the token buttons (`EditorAccessoryContent.tokens`).
- The link sheet and the image importer move from the format row's views to the editor pane on iOS, so they still exist when the row does not (§0).
- The inspector is a sheet on compact width.

**Acceptance.** 02's acceptance 1–4: on the phone no row above the text; every action of the old row is reachable (table in 02 §B); the Mac header is byte-identical apart from the three named extractions.

**Why.** E2: the first version kept a 36 pt row of 26 × 22 pt buttons *and* added a keyboard bar with the same buttons — duplicate controls, both under 44 pt, and about 40 pt of a small screen.

## §9 Accessory bar: 44 pt, order, choices — modifies 02

**Design.**
- `MarkdownEditor(…, accessoryBar: EditorAccessoryContent? = nil)`; items come from pure `EditorAccessoryItems` (tested on macOS); `EditorAccessoryBar` is the UIKit view.
- Buttons 44 × 44 pt in a horizontally scrolling row, with a pinned "Hide keyboard" button at the trailing end. Order (`.full`): todo, due `>`, priority `!`, bold, italic, tag `#`, mention `@`, kind `?`, repeat `&`, heading, bullet, numbered, quote, link, strikethrough, code, insert.
- **Tap types the bare sigil** (so typing continues naturally and autocomplete can follow). **Touch-and-hold offers whole tokens** through `EditorCommand.insertToken`:
  - `>` Due date: Today, Tomorrow, Monday … Sunday, then **Pick Date…**
  - `!` Priority: P1 … P4
  - `?` Kind: one entry per word of `AutocompleteContext.kindVocabulary` (never retyped)
  - `&` Repeat: Every day, Every week, Every 2 weeks, Every month, After 1 week
  - `#` and `@` type the character only (no choices yet)
  - Text style (Title / Heading / Subheading / Body) and Insert (Table, Horizontal Rule, table structure) open their menu on tap
- **Pick Date…** replaces the keyboard with date wheels (`inputView`); Done inserts `>yyyy-mm-dd` and restores the keyboard.
- VoiceOver: each button named ("Due date", "Priority" …), choices as custom actions; Large Content Viewer on touch-and-hold.
- The bar publishes the edited text to the binding synchronously (§0).

**Acceptance.** `EditorAccessoryItemsTests` and the `insertToken` cases in `MarkdownEditingTests` pass; device: each button is a full-height target, tap and touch-and-hold behave as above, Pick Date round-trips, the note autosaves.

**Why.** E2 (44 pt); market: date and priority are the two tokens people set on almost every task, and a `>` that needs the user to remember the date grammar is the app's steepest learning step on a phone.

## §10 `minWidth: 380` and the Notes list bar — modifies 02

**Design.**
- `editorPane.frame(minWidth: 380, …)` applies on macOS only; iOS uses `.frame(maxWidth: .infinity)`. (A5 deliberately left this to 02.)
- The Notes list on iOS loses the eight-icon strip. Nav bar: **New Note** (`square.and.pencil`) and a **More** menu: New Folder…, New from Template, Today's Daily Note, Import Document…, Add Files or Folders…, Sort, Collapse All Folders, Refresh from iCloud, Trash…. The Mac keeps its strip (A3 labels it). The roadmap's "icon strip to 44 pt targets" is met by removing the strip: eight 44 pt targets need 352 pt plus spacing and do not fit.

**Acceptance.** On a 375 pt phone the editor is not clipped horizontally; every action of the old strip is in the bar or the menu; `grep -n "minWidth: 380" App/Notes/NotesView.swift` shows it only inside `#if os(macOS)`.

**Why.** E3 (380 > 375), N1 (eight 24 pt targets, 4 pt apart).

---

## §11 Today — modifies 03

**Design.**
- `TodayTask` gains `start: Date?` and `end: Date?` (default nil, unused until Track D1) and `Bucket.dueTomorrow`. `TodayModel` gains `dayOffset: Int` and `tomorrow: TomorrowPreview?`; `daysLate` is gone (`DueDateText` says "N days overdue"). The model stays pure: it is given the day, the tasks and the events; `TodayModel.day(offset:from:calendar:)` does the date arithmetic; `AgendaBuilder.events(_:overlapping:_:calendar:)` is the overload that takes the calendar.
- View state: `@State dayOffset = 0`, reset to 0 by re-tapping the Today tab (`todayResetSignal`) and by **Back to Today**, which appears whenever `dayOffset != 0`.
- Header: `‹` ("Previous day") · date title · `›` ("Next day"), then the summary line "N events · N tasks · N overdue".
- On another day: that day's events and the tasks due that day; no Overdue section, no "now" line, no Tomorrow group.
- **Tomorrow** (today only): a `DisclosureGroup` labelled "Tomorrow" with the caption "N events · N tasks", collapsed on every launch, at the bottom; expanded, it shows the first three events, the tasks due tomorrow, and **Show Tomorrow** (sets `dayOffset = 1`).
- Loading: while the service is `.starting`, read the already-open index every 500 ms and show "Updating…"; never an empty day, never a rescan.
- Rows are `TaskRow`, style `.list`, with toggle, open, open-in-note and reschedule; no Delete.

**Acceptance.** `TodayModelTests` (table in 03 §A) on macOS and Linux; 03's device list; `grep -nE 'rescan\(|reindexFromDisk\(|refresh\(' App/Today/TodayView.swift` prints nothing.

**Why.** Market: time-blocking and a daily planning view are where competing apps moved; the optional fields let D1 add blocks without changing the model's shape. Day stepping and a Tomorrow peek are the two cheapest pieces of "plan tomorrow tonight". T4 (dates in words).

---

## §12 One deep-link route table — modifies 04

**Design.** Scheme `notetaker`, path-style, parsed by one pure type (`AppIntentsKit.DeepLink`, round-trip tested):

| URL | goes to | used by |
|---|---|---|
| `notetaker://today` | Today tab (iOS); To-Do tab (Mac) | widget background, daily-summary notification (C2) |
| `notetaker://tasks` | Tasks tab | widget "+N more" |
| `notetaker://task/<id>` | that task's detail; if the id no longer matches an open task, its note at `?line=`; else Today | widget rows, due-date notifications (C2) |
| `notetaker://note/<vault-relative path>?line=<n>` | the note on the Notes tab | notifications, Shortcuts, Control Center (C3) |
| `notetaker://capture` | Quick Add over the current tab | Control Center / Action button (C1, C3) |

Unknown hosts are ignored; unknown query items are ignored (room for later parameters); paths are percent-encoded through `URLComponents`. A link arriving before the index is ready, or while the app is locked, is parked in `pendingDeepLink` and routed once: at `.ready`, or after unlock once the shell has mounted (§15.3 C1). On the Mac, `handlesExternalEvents` keeps a URL from opening a second window. The URL type is added in `project.yml` **and** by hand in `App/Info.plist` (builders cannot run xcodegen; Robert confirms with `xcodegen generate && git diff --exit-code App/Info.plist`).

**Acceptance.** `DeepLinkTests`; 04's device list (warm and cold, each route); the Mac `open "notetaker://…"` checks.

**Why.** W1 and the roadmap: notifications (Track C2) need the same destinations as the widget; designing the table once avoids a second scheme.

## §13 Widget check-off is a goal — modifies 04

**Design.**
- `CompleteTaskIntent(taskId:rawLine:)`, a `LiveActivityIntent`, in `Shared/TaskCompletion.swift` (compiled into the app and the widget extension; iOS only). The widget's circle is `Button(intent:)`.
- `TaskCompletion.complete`: if the app's UI is alive, its registered `inAppHandler` completes through `VaultIndexService.toggle` (same path as a swipe). Otherwise it resolves the vault (`UbiquityContainer.documentsURL()`), reads the note with `VaultFileStore`, applies pure `TaskLineCompletion.completing(in:anchorLine:expectedRawLine:today:calendar:)` (stamps `✅`, spawns the next occurrence of a recurring task) and writes it back coordinated. Then it removes the row from the shared `TaskSnapshot` and reloads the widget.
- **Wrong-line protection:** the snapshot carries each task's `rawLine`; the line at the anchor must equal it, otherwise the one line in the file that equals it is used, otherwise nothing is written.
- **Device gate:** the design relies on iOS running a `LiveActivityIntent` in the app's process (inferred from the API, not proven here). If the device shows it running in the widget extension, where the iCloud container is not available, the fix is the iCloud entitlement on the widget extension — **Robert's decision**, not the builder's.
- Floor: `Button(intent:)` (iOS 17) and `LiveActivityIntent` (iOS 16.1 / 17) are below the 26.0 floor; no availability checks. The Mac widget stays read-only.
- Also: `.widgetAccentable()` on the header and circles, a labelled "All clear" state, "+N more".
- Lock Screen families and Control Center controls move to Track C3.

**Acceptance.** `TaskLineCompletionTests` (plain, recurring, drifted line, missing line, already done); the gate; VoiceOver reads "Complete <task>".

**Why.** W1: FEATURES.md promises inline check-off; the market table lists "widget is read-only" as a gap. W2–W4 for the rendering fixes.

---

## §14 Search: "Related" from the stored embeddings — modifies 05

**Feasibility (verified).** The index already stores vectors on iOS: `VaultIndexService.scheduleEmbedding` runs for every changed note with no platform gate, `AppleEmbeddingProvider` (NLContextualEmbedding) compiles on iOS, vectors live in the `noteChunk` table, and `IndexDatabase.semanticMatches` is a brute-force cosine over them. So a second provider needs no rescan and no new storage. Two limits: (1) there is no backfill, so the phone covers only notes changed since embedding was enabled; (2) the cosine scan reads every vector per query, so it must leave the main actor.

**Design.**
- `SemanticNoteSearch: NoteSearchProviding` beside `KeywordNoteSearch`. `VaultIndexService.semanticHits(_:limit:) async`: embed the query, run `semanticMatches` in `Task.detached` (`IndexDatabase` is `Sendable`), drop scores under 0.45, drop locked notes, cap at `limit`.
- `SearchView(provider:related:relatedCoverage:…)`: keyword results first; then a section **Related** with the semantic hits that are not already listed. Keyword search never waits for the related query.
- Toggle **Include related notes** (`@AppStorage("search.includeRelated")`, default on), with a footer from `semanticCoverage()`: "Finds notes by meaning, on this device. Covers N of M notes."; when N is 0: "… No notes are indexed for meaning yet; they are added as notes change."
- Left for Track S: backfill, a cached or approximate index, fused ranking, the Mac.

**Acceptance.** `NoteSearchTests`; device: a topical query shows Related below keyword hits within about a second, the toggle hides it, typing stays smooth on the full vault; grep shows no rescan call in `App/Search/`.

**Why.** Roadmap finding "semantic search exists but has no UI" (corrected in §0: it is merged invisibly into the Notes sidebar). A labelled section makes the feature visible and honest about why a note with none of the words is listed.

---

## §15 Re-baseline after Track A (`efb9477`)

Done 2026-12-15 on branch `ui/b00-rebaseline`, from `ui/program` @ `efb9477` (Track A = A1 DesignKit, A2 `DueDateText` + `TaskRow`, A3 accessibility + lock screen, A4 delete + undo, A5/A5b Dynamic Type, A6 Mac keyboard; `git log --oneline 990f0f0..efb9477`, PROGRESS rows 249–255). The pending A7 polish PR (#16, `ui/a7-polish`, PROGRESS row 256) was read as a diff and treated as landing: it moves the Space/Return key handlers inside `TodoView.taskList`, narrows one `.onChange` to a count-only publish, changes one `@Environment` line and the zoom step in `NotesView` (one line fewer after ~`:1887`), makes the App Lock toggle ask for authentication before turning off and changes the font stepper range in `SettingsView` (lines below `editorPane` shift; `generalPane` does not), and edits DesignKit `DSPalette`/`DSColor`/`UndoToast` and EditorKit `MarkdownTheme`/`MarkdownEditor` (one line in each coordinator, no shift)/`EditorFontPreferences`. Nothing in A7 changes a signature or a behaviour a Track B spec relies on.

Method: every file:line, symbol, signature and "current behaviour" sentence in 00–05 was checked against the code. Design decisions and scope were not changed. No Swift was touched.

### §15.1 Corrections (old → new, why)

| spec | was | is | why |
|---|---|---|---|
| 00 | baseline `main` @ `990f0f0`; "no branch starts until Track A is merged"; branches start from and merge into `main` | baseline `ui/program` @ `efb9477`; branches start from `ui/program` and PR **into `ui/program`**; `main` gets the program after Robert's verification | Track A is merged into the integration branch, which is how Track A itself worked |
| 00 | "next free row at `990f0f0` is 248… renumber at merge" | fixed rows: B05 257, B02 258, B03-pkg 259, B01 260, B03-app 261, B04 262 (wave table) | rows 248–256 are taken; fixed rows stop parallel branches colliding |
| 00 | builder loop: "branch from `main` → … → CI" with no way to read a failure | six numbered steps: draft PR first (**CI runs only on pull requests** and pushes to `main`), failures read through check-run annotations (`gh api repos/rchaight/notetaker/check-runs/<jobId>/annotations`), a `cancelled` / "job was not acquired" macOS job is retriggered with an empty commit | the Actions log host is blocked from the build box; runner-capacity cancellations happened repeatedly during Track A (six retrigger commits) |
| 00 | Track A table listed components by family | lists the real names: `DS.Spacing/Radius/HitTarget/Typography/Colors`, `DS.Hue`/`DS.Palette.priority`, `IconButton`, `IconLabel`, `RowButton`, `ChipView`, `UndoCenter`, `TaskRow.Style`/`.Actions`, `DueDateText` | builders should not have to open DesignKit to learn what exists |
| 00 | no lock-screen constraint | new hard constraint "Lock screen", a risk line and a phone checklist item | A3 made the lock screen **replace** `shellContent`; every new tab and sheet must compose with that |
| 00 | mutation list named `deleteTask` as a plain mutation; `rescan` at `:893` | `deleteTask` returns `DeletedTask?` and is reached only through `TodoView.deleteTasks` (no Phase 3 surface deletes); `rescan` ~`:919` | A4 |
| 00 | Mac regression list | adds A6's Task menu, A4's delete + Undo, A3's window closing | they must survive Phase 3's edits to `AppShell`/`TodoView` |
| 01 | `AppShell` described as before A3: iOS `TabView` at `:288-310` in `body`, `restoredTab` `:67-75`, `perform` `:212-218`, tab properties `:333-380`, `show` `:248-258`, Meetings-linker `:166` | `body` = `ZStack { if locked { lockScreen } else { shellContent } }` + outer chain; iOS `TabView` is the `#else` branch of `shellContent` (~`:308-330`); `restoredTab` ~`:73-81`, `selectedTabKey` ~`:67`, `perform` ~`:215-252`, tab properties ~`:353-402`, `show` ~`:268-278`, Meetings-linker ~`:186`, service-start `.task` ~`:170-182`, `lock()`/`unlock()` ~`:533-545` | A3's restructure, A4/A6 arguments |
| 01 | "do not touch the macOS `shellContent` … the lock screen" | `shellContent` is shared by both platforms; the spec edits its `#else` branch and names every piece of lock code that must not change (`lockScreen`, `lock()`, `unlock()`, `launchLockChecked`, `.task(id: appLockEnabled)`, the `scenePhase` handler) | `shellContent` used to be macOS-only |
| 01 | nothing about locking | new bullet "Composition with the lock screen" + acceptance 0: tabs stay inside `shellContent`; `browseDestination`/`todayResetSignal` are `AppShell` state; sheets stay inside tabs; launch tab is read at state creation, so a locked launch unlocks onto it | the task of this re-baseline; no lock code changes |
| 01 | "on iOS all tabs stay mounted, so the delay is harmless" | iOS builds a tab on first selection; `show`'s 120 ms delay matters there too | wrong before, and 04 depends on it |
| 01 | `todoTab` unmentioned | keeps passing `undoCenter` (A4) and `commands` (A6) | new arguments |
| 01 | Quick Add: `quickAddSheet` `:561-591`, `submitQuickAdd` `:593-605`, state `:17-19`, fixed `.height(200)` detent at `:590` | ~`:703-733`, ~`:735-747`, ~`:25-27`; **A5 already replaced the detent** with `[.medium, .large]` (the grep in acceptance 5 is already clean and must stay so) | A5 |
| 01 | macOS Quick Add body "as it stands on `main` (A5 may have touched its sizing)" | the body as on `ui/program`, quoted | A5 did |
| 01 | (new) | `showingQuickAdd` stays `@State` in `TodoView`; A4/A6/A7 code in `TodoView` is listed as untouchable | A6's `commandTargets` reads `showingQuickAdd` |
| 01 | swipe actions in `TodoView` (`:770-790`) calling `service.reschedule(task, due: Self.tomorrowISO())` and `service.deleteTask`; haptic on "swipe Tomorrow and context Snooze to Tomorrow" | swipes, context menu and VoiceOver actions live in `TaskRow`; `TodoView.row` passes one `reschedule:` closure; the `.impact` haptic goes in that closure, so the Tomorrow swipe, Reschedule › Today / Tomorrow / No Date and VoiceOver's "Due Tomorrow" all tick; "Snooze to Tomorrow" no longer exists | A2. The closure cannot tell which control called it, and `TaskRow` may not be edited; a tap on any successful reschedule is the closest behaviour to the approved one |
| 01 | "If Track A2 moved the completion animation into `TaskRow` …" | it did not: `completeWithFade` is still in `TodoView` (~`:760-770`) and gets the `.success` haptic | A2 |
| 01 | Reduce Motion gates `completeWithFade` | also gates A6's new batch path `completeTasks(_:)` (no haptic there) | A6 added a second `withAnimation` for the same strike-and-fade |
| 01 | task detail: lines `:148/:163/:183/:417`, footer `:322-353`, `saveLine` `:363-405`, call sites `:156/:70/:146/:530/:186`; "skip any of these Track A3 already did" | ~`:149/:164/:184/:403-416`, ~`:312-345`, ~`:353-395`, ~`:189/:74/:148/:525/:187`; A3 titled none of the four controls, so 01 does all four | A3 labelled only the circle |
| 01, 06 §5 | circle label "Complete task" / "Reopen task" | keep A3's "Complete" / "Reopen"; add only the 44 pt frame | A3 already labelled it, with the words `TaskRow` uses; a second `.accessibilityLabel` would fight the first |
| 01 | calendar header `:66-93`, picker width at `:80`; "Track A3 also edits `header`" | ~`:69-100`, ~`:86`; A3's edits are stated (`IconLabel` arrows, labelled picker, `DS.Colors.surfaceHeader`) and move unchanged under `#if os(macOS)`; `IconButton` is `.secondary` unless `tint:` is passed | A3, A1 |
| 01 | browse-back sites `ProjectsView:24-25`, `MeetingsView:97-98`, `TagsView:51-52` | ~`:25-26`, ~`:99-100`, ~`:52-53` | A1–A3 shifts |
| 01 | Settings `generalPane` `:311-335` | ~`:311-340`, with A6's macOS-only "Shortcuts" section; A7's App Lock change noted | A6, A7 |
| 02 | every `NotesView` line number (iOS header `:1123-1136`, `noteActionBar` `:1173-1257`, `formatBar` `:1259-1280`, `formattingControls` `:1282-1384`, glyph frames, `linkButton` `:1425-1438`, sheet `:1437`, importer `:1370-1384`, `detail` `:952-967`, `editorPane` `:1572-1658`, `MarkdownEditor(` `:1609-1634`, nav title `:1653-1656`, sidebar `:413`, strip `:421-468`, `sidebarMoreMenu` `:474-540`, `refreshVault` `:2484` …) | re-read: ~`:1139-1152`, ~`:1190-1280`, ~`:1282-1303`, ~`:1305-1411`, frames ~`:1316/:1319/:1391/:1421/:1458`, ~`:1453-1467`, ~`:1466`, ~`:1396-1410`, ~`:955-970`, ~`:1605-1691`, ~`:1642-1667`, ~`:1686-1689`, ~`:415`, ~`:423-474`, ~`:480-543`, ~`:2528` | A1/A3/A5/A6 added lines throughout the file |
| 02 | "`MarkdownEditor.swift` numbers are pre-Track A (A5 edits EditorKit font code)" | `MarkdownEditor.swift` and `MarkdownEditing.swift` were not touched by Track A; all their numbers stand (A5 is in `EditorFontPreferences`, `EditorTextScaling`, `MarkdownTheme`) | checked |
| 02 | `.background(Color.headerBackground)` in the iPad row | `.background(DS.Colors.surfaceHeader)` | A1 removed `Color.headerBackground`; it would not compile |
| 02 | `.wrap("**", "**")` etc. in the bar-item table | `.wrap(prefix: "**", suffix: "**")` etc. | the case is `wrap(prefix:suffix:)`; wrong since the first version, would not compile |
| 02 | `ShellCommands.swift:234-252`; EditorKit `Package.swift:13`; `TableEditing.swift:303` | ~`:254-272`; ~`:9-14` (EditorKit now also depends on DesignKit); "the switches in `TableEditing.swift`" | A6 added commands; A1 |
| 02 | "Track A3 changes `formatButton`'s body … keep A3's labels and change only the frame" | A3 did it (labels, values, `.isSelected` on `formatButton`, both menus, `linkButton`); replace only `.frame(width: 26, height: 22)`; do not convert to `IconButton` | resolved note |
| 02 | Mac header untouched (no mention of A6) | `toolRow`'s `.background { italicAlias }` (⇧⌘I alias) and the `"Italic (⌘I)"` help string must stay; acceptance 10 greps for it | A6 |
| 02 | acceptance 7 "or nothing if A5 removed it" | A5 did not remove `minWidth: 380`; it is this spec's | resolved note |
| 02 | accessory bar and Dynamic Type unrelated | one sentence: A5's scaling reaches the editor through `theme:`; the bar is chrome and stays capped | so nobody wires the bar to `EditorTextScaling` |
| 03 | `TodoView.priorityColor` is private at `:836` | gone from `TodoView` (`DS.Palette.priority`) | A1/A2 |
| 03 | `CalendarView` `:240-252`, `:47-57`, `:255-266`, `:48-52`; "`CalendarView.row` as it stands after Track A5" | ~`:256-268`, ~`:50-60`, ~`:271-282`, ~`:51-55`; the row is described as built (A5 stacked layout, `DS.Colors.currentFill`), **and it still uses `.onTapGesture`** (A3 kept it), which Today must not copy | A3, A5 |
| 03 | `TodoView` `:642-661`, `:145-160`; `VaultIndexService.toggle` `:1377`; `AppShell.swift:144-162` | ~`:784-803`, ~`:178-193`; ~`:1403`; ~`:170-182` | A2/A4/A6 shifts |
| 03 | `TaskRow` described from its spec | described from the file: full parameter list, default `style` `.compact`, `Actions` with six closures (five optional), title-only open button, what a nil action hides, what `.compact` lacks (swipes) | the call in §B was checked and compiles as written: `TaskRow(task:style:labels:noteName:isCompleting:actions:)` in declaration order, `Actions(toggle:open:openInNote:reschedule:)` |
| 03 | "`delete` … would need A4's `UndoCenter` plumbed in" | A4's delete also needs the batch confirm and a `.undoToast` host; Today has neither and passes no `delete` (acceptance 7 greps for it) | A4 as built |
| 03 | `todayResetSignal` placement unspecified | `@State` on `AppShell`; `todayTab` lives in `shellContent` | lock composition |
| 04 | widget `:7-25`, `prefix(4)` `:74`, families `:105`, "All clear" `:87`; `project.yml` `:47-68`, `:104-132`, `UILaunchScreen` `:111` | ~`:8-26`, ~`:75`, ~`:106`, ~`:88`; ~`:48-72`, ~`:109-137`, ~`:116` | A1 (+1 line in the widget, +5 in `project.yml`) |
| 04 | "A1 gives `NotetakerWidgets` a `dependencies:` list … recolours the circle (`:78`)" | done: `- package: DesignKit`, `- package: TaskEngine` (~`:54-56`); circle is `DS.Palette.priority($0).fill` (~`:77-79`); the widget imports DesignKit | A1 |
| 04 | `VaultIndexService.toggle` `:1377-1403`; `AppShell` service task `:144-162` / `:150-162`; `TodoView` `:29`, `:610-616`, `:12`, `:142-144`, `:612`; `NotetakerApp.swift:68-80` | ~`:1403-1429`; ~`:170-182`; ~`:39`, ~`:752-758`, ~`:16`, ~`:175-177`, ~`:754`; ~`:72-84` | A2/A4/A6 shifts |
| 04 | "`AppShell.todoTab` passes it (alongside whatever A4 and A6 added)" | A4 added `undoCenter:`, A6 added `commands:`; `openTaskRequest` is declared after `commands`, before the trailing `openNote` | resolved note |
| 04 | §E modifiers shown without a host | `onOpenURL`, `handlesExternalEvents` and the `indexService.state` handler go on `body`'s outer chain, never inside `shellContent` | a URL must arrive while the lock screen is showing |
| 04 | §E: "The lock screen is untouched: routing changes state held in `AppShell` while it is locked … the user unlocks and lands there" | a link that arrives while locked is parked and routed after unlock (C1 below); acceptance 5 extended to the detail sheet and Quick Add | with A3, signals raised while locked reach no view |
| 04 | `HeadlessVaultWriter` "is Track C's to fix" | a fix is open as PR #8 (row 248), not in `ui/program`; 04 stays independent of it and keeps both files untouched | status |
| 05 | `searchNoteIds` `:1354-1361`, `semanticSearchNoteIds` `:1343-1350`, floor at `:1349`; `AppShell.swift:134`; `NotesView` `:80`, `:2427-2429`, `:915`, `:300-305`, `:2714-2728` | ~`:1380-1387`, ~`:1369-1376`, ~`:1375`; ~`:154`; ~`:82`, ~`:2470-2472`, ~`:918`, ~`:302-307`, ~`:2760-2774` | A4's 26 lines in `VaultIndexService`; A3/A6 in the others |
| 05 | "A4 … adds a restore function above these lines" | done (`restoreDeletedTask`, `DeletedTask`); listed as must-not-touch | A4 |
| 06 §1 | "start from `main`"; "numbers predate Track A"; "the builder checks first"; `git diff --stat main` | `ui/program`; re-read; resolved; `git diff --stat origin/ui/program` | as above |

Checked and unchanged (no correction needed): all of `Packages/IndexKit`, `Packages/CalendarKit`, `Packages/AIKit`, `Packages/AppIntentsKit`, `Packages/VaultKit`, `App/Services/CalendarService.swift`, `App/Notes/NotesModel.swift`, `App/Info.plist`, `Shared/`, the entitlements files, `MarkdownKit/TaskLineToggler.swift`, `TaskEngine/Recurrence.swift` and `SmartBuckets.swift`, `EditorKit/MarkdownEditor.swift`, `MarkdownEditing.swift`, `Autocomplete.swift`, `EditorMode.swift`; in `VaultIndexService.swift` everything above `deleteTask` (`start` `:102-108`, `tasksVersion` `:40`/`:232`, `publishWidgetSnapshot` `:240-279`, `openTasks` `:459`, `taskLabels` `:464`, `quickAdd` `:535`, `scheduleEmbedding` `:579-592`, `reschedule` `:597`).

### §15.2 "Skip if Track A already did this" / "Track A will …" notes, resolved

| note (spec) | outcome | spec now says |
|---|---|---|
| task-detail control titles: "skip any Track A3 already did" (01) | A3 did none of the four (Priority, Kind, Milestone, the two date pickers) | 01 does all four |
| task-detail complete circle label (01) | A3 added "Reopen" / "Complete" | keep A3's label; 01 adds the 44 pt frame only |
| "If Track A2 moved the completion animation into `TaskRow` …" (01) | not moved; `completeWithFade` is in `TodoView`; A6 added `completeTasks` | haptic in `completeWithFade`; Reduce Motion gates both |
| "Track A5 may already have touched [Quick Add's] sizing" (01) | A5 replaced `.height(200)` with `[.medium, .large]` | stated; the iOS body keeps those detents |
| "Track A3 also edits `header`" (01, calendar) | done: `IconLabel` arrows, labelled picker, `DS.Colors.surfaceHeader` | A3's header moves unchanged under `#if os(macOS)` |
| "`TaskRow.swift`: Track A owns it" (01, 03) | built; API verified against 03 §B | read-only; gaps reported (§15.4) |
| "Track A3 changes `formatButton`'s body … keeps its signature" (02) | done | change only the glyph frame |
| "A3 relabels icon helpers in `NotesView`" (02) | done: `actionIcon` = `IconButton(density: .dense)`, menu labels = `IconLabel` | described in Verified findings |
| "A5 deliberately leaves `minWidth: 380` to this spec … or nothing if A5 removed it" (02) | A5 left it | 02 gates it to macOS |
| "A3 leaves the Notes sidebar icon strip to 02" (06 §1, §10) | left, dense | 02 removes it on iOS |
| "A5 edits EditorKit font code and fixed sizes" (02) | done outside `MarkdownEditor.swift` | numbers stand; A5's files are must-not-touch for 02 |
| "A2 replaces `TodoView`'s row code, A5 changes `CalendarView.row`'s layout" (03) | both done | described as built |
| "A1 gives `NotetakerWidgets` a `dependencies:` list and recolours the circle" (04) | done | 04 appends two packages and keeps A1's colour |
| "A4 edits `VaultIndexService.deleteTask`" (04, 05) | done (+26 lines, receipt + restore) | numbers updated; must-not-touch |
| "A4 and A6 each add an argument to `AppShell.todoTab`" (04) | done: `undoCenter:`, `commands:` | named |
| "after Track A3 the lock screen replaces the content rather than covering it" (04) | done — and it breaks the sentence that followed it | C1 |
| "A5 replaces Quick Add's 200 pt detent and 01 then moves that sheet" (06 §1) | done | 01 keeps the sheet resizable |

### §15.3 Conflicts for the orchestrator

Three places where an approved design meets A3's invariant ("while locked, nothing of the vault is in the view tree, the accessibility tree, the responder chain or under a sheet"). None is resolved by a citation fix. Each has a recommended resolution; C1's is written into spec 04 so the builder has something exact, and is marked there as awaiting confirmation.

**C1 — a deep link that arrives while the app is locked (04 §E, acceptance 5).**
The approved text routes the link while locked and relies on the user unlocking onto the result. Since A3 that works only for a bare tab switch. For `notetaker://task/<id>` and `notetaker://capture`, `route` raises a signal (`openTaskRequest`, `quickAddSignal`) to a `TodoView` that does not exist while locked; the `TodoView` built at unlock ignores the value it is created with (the same reason `show(_:thenSignal:)` waits 120 ms), so the detail sheet and Quick Add would never open. `.note` would also open a note in `NotesModel` behind the lock.
*Recommended (in 04 §E):* `route` parks the link in `pendingDeepLink` whenever `locked` is true; `unlock()` gains one call, `deliverPendingDeepLinkAfterMount()`, which routes the parked link 120 ms after `locked = false` from an unstructured `Task` (`unlock()` can run inside `lockScreen`'s own `.task`, which is cancelled when the lock screen leaves the tree; a structured sleep there would return at once). `onOpenURL` sits on `body`'s outer chain so it fires while locked. This is the only Track B edit to A3's lock code: two lines in `unlock()` plus one private function; `lock()`, `lockScreen` and the launch-lock task are untouched. Cost: nothing is visible until Face ID succeeds, which is the point of the lock.
*Alternative:* route tab-only links (`today`, `tasks`) immediately and park the rest. Rejected as two code paths for no visible difference.
*Needs:* the orchestrator's yes before B04 builds §E (wave 4, so there is time), and the A3 critic's eye on the `unlock()` change.
*Decided 2026-12-15 (orchestrator):* accepted as written in 04 §E. The 120 ms matches `show(_:thenSignal:)`'s existing delay for the same reason (a tab ignores the signal value it is first built with), so there is one pattern, not two. B04's critic reviews the `unlock()` change against A3's invariant.

**C2 — "warm resume keeps the tab and navigation" vs. a resume that locks (06 §3; 01 task detail; 03 `dayOffset`).**
With App Lock on and the grace period passed, the shell is rebuilt on unlock. `selectedTab` and `browseDestination` survive (state on `AppShell`); a pushed list, an open sheet, Today's day offset, the Search query, a half-typed Quick Add and **unsaved task-detail edits** do not. 01's discard guard (`interactiveDismissDisabled(isDirty)`, "Discard changes?") cannot stop a lock from tearing the sheet down, and should not.
*Recommended:* accept; the lock wins. It is what A3 already does to the Settings sheet and to today's task-detail sheet; 06 §3, 01 and 03 now say so, and the overview's phone checklist has a line for it. No code.
*Alternative, if Robert minds losing edits:* persist a draft of the task-detail form across a lock — a new feature, not Track B.
*Decided 2026-12-15 (orchestrator):* accepted; the lock wins. Reported to Robert with the Track B start.

**C3 — widget check-off while the app is locked (04 §C3, §E, acceptance 3).**
04 completes a task from the widget "with the app locked" through `TaskCompletion.inAppHandler` → `VaultIndexService.toggle`. The handler is registered in the service-start `.task` on the outer chain, so it works while locked; no vault content is shown, but a vault write happens without an unlock, from a Home Screen widget that already shows the task's text regardless of App Lock (that part predates Track B).
*Recommended:* keep as approved. A3's invariant is about what is displayed and reachable inside the app; the widget is outside it, and the write is the same single, drift-guarded line edit. Flagged because "App Lock on" could reasonably be read as "no changes without unlocking".
*Alternative:* when `locked`, the handler returns false and the intent falls through to the headless path — the same write by another route, so it adds nothing; or the widget hides task text while App Lock is on, which is a Track C3 decision.
*Decided 2026-12-15 (orchestrator):* keep as approved; reported to Robert with the Track B start, since "App Lock on" could reasonably be read the other way.

### §15.4 Track A components: gaps and notes

Phase 3 branches may not edit `Packages/DesignKit` or `App/Todo/Components/`. Checked against what specs 01–05 call: **no blocking gap.** Every DesignKit and `TaskRow` symbol the specs use exists with the signature the specs show. Notes for the orchestrator and builders:

1. **`TaskRow` `.compact` always shows the trailing due label** (no switch like `.list`'s `showsMeta`). In Today's Tomorrow group every row therefore ends in "Tomorrow". Cosmetic; accepted in 03. If Robert wants it gone, that is a one-parameter change to `TaskRow` (Track A's file) routed by the orchestrator, not a 03 edit.
2. **`TaskRow` has one `reschedule` closure for every reschedule control**, so the caller cannot give "Tomorrow" a different haptic from "No Date" (see §15.1, 01 haptics). Accepted.
3. **`TaskRow` does not own the completion fade**; each caller keeps `completingIds` and the 400 ms delay (`TodoView.completeWithFade`, and now `TodayView.complete`). Two copies of about eight lines. A shared helper would belong in `App/Todo/Components/`; not requested here.
4. **`IconButton` is `.plain` and `.secondary` by default.** For header arrows that should read as controls, pass `tint: .accentColor` (01 calendar header; 03's Today header may do the same).
5. **`Color(hex:)` is still `private` to `CalendarView.swift`**, and DesignKit has only `DS.RGB(hex: UInt32)` (no `"#RRGGBB"` string parser). 03's optional one-word visibility change in `CalendarView.swift` stands; a shared parser in DesignKit would be the tidier home but is Track A's to add.
6. **`CalendarView.row` still uses `.onTapGesture`** (A3 kept the gesture and added a button trait). `TodayView`'s event row must use `RowButton` (06 §2) and must not copy the gesture.
7. **`UndoCenter`'s toast is hosted only by `TodoView`'s detail column.** No Phase 3 surface deletes, so none needs a host. A later "Delete on Today" would need `.undoToast(undoCenter)` on `TodayView` and A4's batch confirm.
8. **The widget cannot use `TaskRow`** (app target, `TaskRecord`); it uses `DS` colours, as §0 already says. `DueDateText` is linked into the widget but 04 has no date to format (the snapshot carries today's bucket only).

### §15.5 What a builder must know that is easy to miss

- Find sites by **symbol**. `~:n` numbers are from `efb9477`; A7 and earlier Phase 3 waves move some.
- **CI only runs on a pull request.** Open the draft PR into `ui/program` before expecting a run.
- **A `cancelled` macOS job with "not acquired" is runner capacity**: empty commit, push, wait.
- **Read failures through annotations**, not logs.
- **Lock code is A3's.** Only 04 touches it, only in `unlock()`, only after C1 is confirmed.
- **`showingQuickAdd` stays in `TodoView`** (A6); `undoCenter:` and `commands:` stay on `todoTab` (A4, A6).
- **`EditorCommand.wrap` has labels** (`prefix:`, `suffix:`).
- SwiftFormat fails on an orphaned private declaration: deleting `noteActionBar` (02) or `quickAddSheet` (01) must take their now-unused helpers and `@State` with them.

---

## Decisions for Robert (defaults are in the specs)

1. Widget check-off: if the gate fails, add the iCloud entitlement to the widget extension, or leave check-off out? (§13)
2. Mode control on the phone: nav-bar button (default), or keep a picker row? (§8)
3. "Include related notes" default on? (§14)
4. Browse: accept the in-place swap with the edge strip, or commission spec 07? Decide after the gate. (§4)
5. No Delete on Today's rows (default) — complete, reschedule and open only. (§11)
6. `HeadlessVaultWriter` is nil on iOS (§0): fix in Track C1, or sooner as a `FIX:`? (Status at the re-baseline: a `FIX:` exists as open PR #8, `ui/a0-fix-headless-vault-root`, PROGRESS row 248; not merged into `ui/program`.)
7. Deep links while locked, staged edits lost on lock, widget check-off while locked: §15.3 C1–C3.
