# 06 — Amendments to UX Phase 3 (Track B of the UI program)

> Written 2026-12-14 against `main` @ `990f0f0`. Source: `specs/ui-program/00-roadmap.md` ("Track B — UX Phase 3, revised") and Robert's four decisions there. Evidence ids (S3, N1, E2, T3, D1, C1, W1 …) are the finding numbers in the UI audit; "market" refers to the market reviews summarised in the roadmap's "What the reviews established" table.

**How to read this.** Specs 01–05 already contain the amended design, marked "amended, 06 §n" where it changed. This file is the change record: what each amendment is, which spec carries it, the design in brief (the spec has the full code), how it is accepted, and why. Where this file and a spec disagree, **the spec wins** and the disagreement is a bug in this file. Builders read their own spec, then §1 and §2 here; the other sections are for review.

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

**Design.** Phase 3 branches start from `main` after A1–A6 are merged, and use:

| need | use (Track A) | not |
|---|---|---|
| spacing, type, colours | `DS.Spacing.{xxs…xxl}`, `DS.Typography.*`, `DS.Colors.*` (e.g. `surfaceHeader`, `currentFill`) | literals, `Color.accentColor.opacity(0.18)` |
| an icon-only button | `IconButton("Title", systemImage: "…") { }` (44 pt target on iOS, labelled) | `Button { } label: { Image(systemName:) }` |
| a tappable row | `RowButton(isSelected:action:label:)` or a `Button` in a `List` | `onTapGesture` |
| a chip | `ChipView(_:hue:systemImage:)` | a local capsule |
| a task row (03) | `TaskRow(task:style: .list, labels:noteName:isCompleting:actions:)` with `TaskRow.Actions(toggle:open:openInNote:reschedule:)` | a private row view |
| a date in words (03, 04) | `DueDateText.label/spoken/dayHeading`, `SmartBuckets.isoDay(offsetFromToday:today:calendar:)` | `TodoView.tomorrowISO()`, raw ISO |

Rules: Phase 3 branches do not edit `Packages/DesignKit` or `App/Todo/Components/TaskRow.swift`; a missing capability is reported, not patched in. Line numbers in specs 01–05 predate Track A, so sites are found by symbol. Where a spec says "skip if Track A already did this" (task-detail labels in 01, `formatButton` labels in 02), the builder checks first. Known hand-offs from Track A to this track: A3 leaves the Notes sidebar icon strip to 02; A5 leaves `editorPane`'s `minWidth: 380` to 02; A5 replaces Quick Add's 200 pt detent and 01 then moves that sheet (keep A5's behaviour: the sheet must be resizable).

The widget is the exception to `TaskRow`: its rows are plain SwiftUI using `DS` colours and `DueDateText` (see §0).

**Acceptance.** In each new Phase 3 file: no private task-row view, no `Color.accentColor.opacity(` literal, no hand-built icon button; `git diff --stat main -- Packages/DesignKit App/Todo/Components` is empty on every Phase 3 branch.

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
- State restore: none across a cold start (the launch tab always wins); a warm resume keeps the tab and navigation that were showing; `browseDestination` and Today's `dayOffset` are not persisted. Search cannot be a launch tab.
- Cold-start deep link: **the link wins.** `route(_:)` assigns `selectedTab` after `restoredTab()` ran; a link that arrives before the index is ready is parked, so the launch tab shows for that moment and then the link's destination replaces it (04 §E).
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
- Complete circle 44 pt, labelled "Complete task" / "Reopen task"; the priority control may use the full row on iOS.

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

Unknown hosts are ignored; unknown query items are ignored (room for later parameters); paths are percent-encoded through `URLComponents`. A link arriving before the index is ready is parked in `pendingDeepLink` and routed once, at `.ready`. On the Mac, `handlesExternalEvents` keeps a URL from opening a second window. The URL type is added in `project.yml` **and** by hand in `App/Info.plist` (builders cannot run xcodegen; Robert confirms with `xcodegen generate && git diff --exit-code App/Info.plist`).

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

## Decisions for Robert (defaults are in the specs)

1. Widget check-off: if the gate fails, add the iCloud entitlement to the widget extension, or leave check-off out? (§13)
2. Mode control on the phone: nav-bar button (default), or keep a picker row? (§8)
3. "Include related notes" default on? (§14)
4. Browse: accept the in-place swap with the edge strip, or commission spec 07? Decide after the gate. (§4)
5. No Delete on Today's rows (default) — complete, reschedule and open only. (§11)
6. `HeadlessVaultWriter` is nil on iOS (§0): fix in Track C1, or sooner as a `FIX:`?
