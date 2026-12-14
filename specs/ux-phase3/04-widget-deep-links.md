# 04 — Deep links (one route table) + widget links + widget check-off

> **Re-verified 2026-12-14 at `990f0f0`.** `Widgets/`, `Shared/`, `project.yml`, `TodoView.swift`, `NotetakerApp.swift` and `Packages/AppIntentsKit` did not change since `c7aa738`. Two numbers were wrong and are fixed: the widget lists `prefix(4)` at `TodayTasksWidget.swift:74` (not `:76`), and the app's `info.properties` block is `project.yml:104-132` (not `:88-120`). **Numbers are pre-Track A**: A1 gives `NotetakerWidgets` a `dependencies:` list (`DesignKit`, `TaskEngine`) and recolours the widget's circle (`:78`); A4 edits `VaultIndexService.deleteTask`; A4 and A6 each add an argument to `AppShell.todoTab`.
> **Amended 2026-12-14** by `06-amendments.md` §1, §2, §3 (a deep link beats the launch tab), §12 (route table for widgets and notifications; path-style URLs; `capture`), §13 (interactive check-off is a goal; Lock Screen families move to Track C3).
> **Found while re-baselining:** (1) the builder cannot run `xcodegen`, so `App/Info.plist` is edited by hand to what xcodegen will generate, and Robert confirms with `xcodegen generate && git diff --exit-code App/Info.plist`; (2) on macOS a URL sent to a `WindowGroup` app opens a **new window** unless a view claims the event, so §E adds `handlesExternalEvents`; (3) `HeadlessVaultWriter.vaultRoot()` returns nil on iOS (`UbiquityContainer.wellKnownDocumentsURL` is macOS-only, `UbiquityContainer.swift:13-27`), so it cannot back the widget's check-off; this spec resolves the root with `UbiquityContainer.documentsURL()` instead. (The same nil means Siri's "Add Task" cannot reach the vault on iPhone today; that is Track C's to fix and is reported to Robert, not changed here.)

## Goal

One `notetaker://` route table that the widget uses now and notifications use later. Tapping the Today's Tasks widget opens Today (phone) or To-Do (Mac); tapping a task's text opens that task's detail, or its note if the line moved. Tapping a task's circle in the widget **completes it in the file** without opening the app (iPhone). Links survive a cold launch.

## Verified findings

- No URL scheme and no `onOpenURL` anywhere (`grep -rn "onOpenURL\|CFBundleURLTypes\|widgetURL\|handlesExternalEvents" App Widgets Shared project.yml` is empty). `App/Info.plist` is **generated** by xcodegen from `project.yml`'s `info.properties` (`project.yml:104-132`) and is tracked in git, so both files change together. xcodegen writes the plist's keys in alphabetical order.
- Widget (`Widgets/TodayTasksWidget.swift`): `TaskSnapshot` with `Item` = `id`, `text`, `priority` (`:7-25`); `id` is `TaskRecord.id` = `"<noteId>#<line>"` (`IndexKit/Records.swift:55`); `TaskRecord.rawLine` (`:59`) is the exact source line. Families `.systemSmall, .systemMedium` (`:105`); the view lists up to 4 items (`:74`); "All clear ✨" (`:87`). The snapshot is written by `VaultIndexService.publishWidgetSnapshot` (`VaultIndexService.swift:240-279`) on every settle through a second, private copy of the Codable shape plus an unused `payload` dictionary (`:247-264`); it holds today's bucket only, first 6 items.
- The widget target compiles `Widgets/` + `Shared/` (`project.yml:47-68`); `Shared/AppGroup.swift` is the only shared file. Its entitlements hold the app group only (`Widgets/NotetakerWidgets-iOS.entitlements`); the app's also hold the iCloud container (`App/Notetaker-iOS.entitlements`).
- `AppIntentsKit` is an empty stub "reserved for shared pure helpers" (`Packages/AppIntentsKit/Sources/AppIntentsKit/AppIntentsKit.swift`) with a test target and no dependencies (`Package.swift`). The app's intents (`App/Intents/NotetakerIntents.swift`: `AddTaskIntent`, `CreateNoteIntent`, `NotetakerShortcuts`) live in the app target and write through `HeadlessVaultWriter`.
- The one completion primitive: `VaultIndexService.toggle` (`:1377-1403`) = coordinated read → `TaskLineToggler.locate(contents:anchorLine:expectedRawLine:)` (MarkdownKit, `TaskLineToggler.swift:13`; finds the anchored line or its relocated exact match, nil when drifted) → `RecurrenceEngine.completeTaskLine(_:today:calendar:)` (TaskEngine, `Recurrence.swift:151`) → `TaskLineToggler.replacingLine` (`:30`) → coordinated write → reindex. `VaultFileStore` (`VaultKit/VaultFileStore.swift:6`, `Sendable`, `readString(at:)` `:26`, `writeString(_:to:)` `:33`) owns the file I/O. `UbiquityContainer.documentsURL()` (`UbiquityContainer.swift:32`) resolves the vault root on both platforms, off the caller's executor.
- Cold start: `AppShell` starts `indexService` in a `.task` (`AppShell.swift:144-162`) and `state` flips to `.ready` after the first scan (`VaultIndexService.swift:107-108`). `openTasks()` can be empty or stale until then, so resolving a task id at `onOpenURL` time can fail on a cold launch.
- `TodoView` opens detail by setting `detailTaskId` (`TodoView.swift:29`, `openDetail` `:610-616`), private; it already accepts a ribbon-style `quickAddSignal` (`:12`, handler `:142-144`) that `AppShell` bumps, which is the pattern to copy. macOS opens a window: `openWindow(id: "task-detail", value:)` (`:612`, scene in `NotetakerApp.swift:68-80`).
- The widget is built for macOS too (`supportedDestinations: [iOS, macOS]`), so `widgetURL` taps also arrive on the Mac. The Mac widget extension is sandboxed without vault access.
- Deployment floor is iOS 26.0: `Button(intent:)` in widgets (iOS 17), `LiveActivityIntent` (iOS 17), `Link` in widgets (iOS 14), `widgetAccentable` (iOS 16) all need no `if #available`.

## Design

### A. URL scheme

`project.yml` → `Notetaker` target → `info.properties` (after `UILaunchScreen`, `:111`):
```yaml
CFBundleURLTypes:
  - CFBundleURLName: com.rchaight.notetaker
    CFBundleURLSchemes: [notetaker]
```
`App/Info.plist`, by hand, between the `CFBundleShortVersionString` and `CFBundleVersion` entries (tabs, as the file uses):
```xml
	<key>CFBundleURLTypes</key>
	<array>
		<dict>
			<key>CFBundleURLName</key>
			<string>com.rchaight.notetaker</string>
			<key>CFBundleURLSchemes</key>
			<array>
				<string>notetaker</string>
			</array>
		</dict>
	</array>
```

### B. Route table — `DeepLink` (new `Packages/AppIntentsKit/Sources/AppIntentsKit/DeepLink.swift`, Foundation only) — amended, 06 §12

| URL | case | opens |
|---|---|---|
| `notetaker://today` | `.today` | Today tab (iOS) / To-Do tab (Mac) |
| `notetaker://tasks` | `.tasks` | Tasks / To-Do tab |
| `notetaker://task/<id>` | `.task(id:)` | that task's detail; falls back to its note at that line, then to Today |
| `notetaker://note/<path>[?line=<n>]` | `.note(id:line:)` | the note on the Notes tab, at the line when given |
| `notetaker://capture` | `.capture` | the Quick Add sheet |

```swift
public enum DeepLink: Equatable, Sendable {
    case today
    case tasks
    case task(id: String)             // id = TaskRecord.id, "<noteId>#<line>"
    case note(id: String, line: Int?) // id = vault-relative path, "Projects/Q1 Plan.md"
    case capture
    public static let scheme = "notetaker"
    public var url: URL
    public init?(url: URL)
    /// "<noteId>#<line>" → (noteId, line); nil when there is no "#<int>" suffix.
    public static func splitTaskId(_ id: String) -> (noteId: String, line: Int)?
}
```
- The host is the route; the **whole path after the first `/`** is the payload, so ids keep their own slashes. Build with `URLComponents` (`scheme`, `host`, `path = "/" + id`, `queryItems` for `line`): its `path` setter percent-encodes `#`, `?`, `%` and spaces, and its `path` getter decodes them. `notetaker://task/Projects/Q1%20Plan.md%2312` ⇄ `.task(id: "Projects/Q1 Plan.md#12")`.
- `init?(url:)`: scheme must equal `notetaker` (case-insensitive); unknown host → nil; `task`/`note` with an empty payload → nil; a `line` that is not a non-negative integer is dropped (the note still opens); **unknown query items are ignored**, so Track C can add parameters (`capture?text=…`, a block id on `task`) without breaking older builds.
- Tests (`AppIntentsKitTests/DeepLinkTests.swift`): `roundTripToday`, `roundTripTasks`, `roundTripCapture`, `roundTripTaskIdWithSlashSpaceAndHash` (`"Projects/Q1 Plan.md#12"`, and assert the URL string contains `%23` and no raw `#`), `roundTripTaskIdWithPercentAndQuestionMark` (`"Notes/100% done?.md#3"`), `roundTripNoteWithLine`, `roundTripNoteWithoutLine`, `roundTripNonASCIIPath` (`"Café/Résumé.md"`), `parsesHandWrittenURL` (`notetaker://note/Inbox.md?line=1` → `.note("Inbox.md", 1)`), `ignoresUnknownQueryItems` (`notetaker://capture?text=hi` → `.capture`), `badLineIsDropped` (`?line=abc` → line nil), `rejectsOtherScheme`, `rejectsUnknownHost`, `rejectsEmptyPayload` (`notetaker://task`, `notetaker://task/`), `schemeIsCaseInsensitive`, `splitTaskId` table (`"Inbox.md#3" → ("Inbox.md", 3)`, `"a#b#4" → ("a#b", 4)`, `"Inbox.md" → nil`).

Who uses the table: the widget (this spec); notifications (Track C2) put the same URL in the notification's `userInfo` and open it, landing in §E's `route`; Control Center and Share (C3, C4) use `capture`. No surface invents its own URL.

### C. Completion outside the UI — amended, 06 §13

**C1. Pure core** (new `Packages/AppIntentsKit/Sources/AppIntentsKit/TaskLineCompletion.swift`). `AppIntentsKit/Package.swift` gains `.package(path: "../MarkdownKit")`, `.package(path: "../TaskEngine")` and the target depends on both.

```swift
import MarkdownKit
import TaskEngine

public enum TaskLineCompletion {
    /// `contents` with the task at `anchorLine` completed — the same three calls `VaultIndexService.toggle`
    /// makes (locate with drift protection → RecurrenceEngine.completeTaskLine → replacingLine).
    /// nil when the line drifted beyond an exact relocated match, or has no checkbox.
    public static func completing(
        in contents: String, anchorLine: Int, expectedRawLine: String,
        today: Date = Date(), calendar: Calendar = .current
    ) -> String?
}
```
Tests (`TaskLineCompletionTests.swift`, fixed Chicago calendar, `today` = 2026-12-14): `stampsPlainTask` (`- [ ] call Amber >2026-12-14` → `- [x] call Amber >2026-12-14 ✅2026-12-14`, other lines byte-identical), `recurringAdvancesAndStaysOpen` (`- [ ] water plants >2026-12-14 &every week` → still `[ ]`, no `✅`, and its `>date` is later than 2026-12-14), `relocatedLineStillCompletes` (a line inserted above; anchor now wrong, raw line exact), `driftedLineReturnsNil` (text edited), `nonCheckboxReturnsNil`, `matchesRecurrenceEngineOutput` (the completed line equals `RecurrenceEngine.completeTaskLine(raw, today:calendar:)`).

**C2. Shared snapshot** (new `Shared/TaskSnapshot.swift`; the struct moves out of `Widgets/TodayTasksWidget.swift:7-25`):

```swift
struct TaskSnapshot: Codable {
    struct Item: Codable, Identifiable {
        var id: String
        var text: String
        var priority: Int?
        var rawLine: String?          // nil in snapshots written by older builds → row has no check button
    }
    var updated: Date
    var todayCount: Int
    var overdueCount: Int
    var items: [Item]
    static let fileName = "today-tasks.json"
    static func load() -> TaskSnapshot?
    func save()                                   // atomic write into AppGroup.containerURL; no-op without a container
    func removing(id: String) -> TaskSnapshot?    // item dropped, todayCount - 1 (floor 0); nil when the id is absent
}
```
`VaultIndexService.publishWidgetSnapshot` (`:240-279`) builds this type (`rawLine: $0.rawLine`), calls `save()`, then the existing `WidgetCenter` reload; its private `Item`/`Snapshot` structs and the unused `payload` go. Same JSON keys and default `JSONEncoder` date encoding as today, plus `rawLine`. The snapshot stays derived: rebuilt on every settle.

**C3. Shared completion + intent** (new `Shared/TaskCompletion.swift`, whole file `#if os(iOS)`):

```swift
import AppIntents
import AppIntentsKit
import Foundation
import os
import VaultKit

/// Completes one task line from outside the task list: the widget's check button now, notification
/// actions in Track C. Works in whichever process runs it, as long as that process can reach the vault.
enum TaskCompletion {
    enum Outcome: String, Equatable, Sendable { case completed, drifted, unavailable }
    /// Set by AppShell while its index service is live in this process. Returns true when it completed
    /// the task through VaultIndexService. Nil in the widget extension and in a UI-less background launch.
    @MainActor static var inAppHandler: (@MainActor (_ taskId: String, _ rawLine: String) async -> Bool)?
    static func complete(taskId: String, rawLine: String) async -> Outcome
}

struct CompleteTaskIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Complete Task"
    static let isDiscoverable = false
    @Parameter(title: "Task") var taskId: String
    @Parameter(title: "Line") var rawLine: String
    init() {}
    init(taskId: String, rawLine: String)
    func perform() async throws -> some IntentResult    // _ = await TaskCompletion.complete(…); return .result()
}
```
`complete(taskId:rawLine:)`:
1. `if let handler = await MainActor.run(body: { inAppHandler }), await handler(taskId, rawLine) { return .completed }` (the app is alive: the service flushes the editor, writes, reindexes and republishes the snapshot).
2. Headless: `guard let (noteId, line) = DeepLink.splitTaskId(taskId)` else `.drifted`; `guard let root = try? await UbiquityContainer.documentsURL()` else `.unavailable`; read `root/noteId` with `VaultFileStore().readString` (failure → `.unavailable`); `TaskLineCompletion.completing(in:anchorLine:expectedRawLine:)` (nil → `.drifted`); `writeString` (failure → `.unavailable`).
3. After a headless write: `TaskSnapshot.load()?.removing(id: taskId)?.save()`, so the widget's reload (WidgetKit reloads the timeline when a widget intent finishes) no longer shows the row. The index catches up on the app's next scan; nothing else is stored.
4. Log one line with `Logger(subsystem: "com.rchaight.notetaker", category: "widget")`: the outcome and `Bundle.main.bundleIdentifier` (no task text). This is how the gate below is diagnosed.

Why `LiveActivityIntent`: a plain `AppIntent` fired by a widget button runs in the **widget extension's** process, which has no iCloud entitlement; an intent that conforms to `LiveActivityIntent` and is compiled into both targets is run by the system in the **app's** process, launched in the background if needed. That routing is inferred from Apple's documentation, not run here, hence the gate. The file is in `Shared/`, so both targets compile it; `project.yml` adds `- package: AppIntentsKit` and `- package: VaultKit` to `NotetakerWidgets`' `dependencies:` (A1 created the list). If CI says `LiveActivityIntent` is not found under `import AppIntents`, add `import ActivityKit`; do not swap in another protocol without asking.

**Device gate (Robert, iPhone, app swiped away):** tap a task's circle in the widget → within a few seconds the row leaves the widget and the note's line reads `[x] … ✅<today>` (check on the Mac). If nothing changes and Console shows `unavailable` from `com.rchaight.notetaker.widgets`, the intent ran in the extension; the fix is entitlements, not code (06 §13, Robert's decision): add `com.apple.developer.icloud-container-identifiers`, `com.apple.developer.icloud-services` (`CloudDocuments`) and `com.apple.developer.ubiquity-container-identifiers` for `iCloud.com.rchaight.notetaker` to `Widgets/NotetakerWidgets-iOS.entitlements`. The builder does not make that change.

### D. Widget (`Widgets/TodayTasksWidget.swift`)

- Delete the local `TaskSnapshot` (now in `Shared/`); `import AppIntentsKit`.
- `TodayTasksWidgetView` root gets `.widgetURL(DeepLink.today.url)`.
- Each row is `HStack(spacing: 6) { check; title }`:
  - `check`: on iOS, when `item.rawLine` is non-nil, `Button(intent: CompleteTaskIntent(taskId: item.id, rawLine: rawLine)) { circle }.buttonStyle(.plain).accessibilityLabel("Complete \(item.text)")`, with the circle in a `frame(minWidth: 28, minHeight: 28).contentShape(Rectangle())` (a widget row cannot be 44 pt tall; this is the documented exception to 06 §2's hit-target rule). Otherwise (macOS, or an old snapshot) the plain circle image, `.accessibilityHidden(true)`. Keep whatever colour A1 gave the circle and add `.widgetAccentable()`.
  - `title`: in `.systemMedium`, `Link(destination: DeepLink.task(id: item.id).url) { Text(item.text)… }`; in `.systemSmall`, the plain `Text` (`Link` is unsupported there; the widget's own tap opens Today). Read the family from `@Environment(\.widgetFamily)`.
- When `snapshot.todayCount > shown`, a last line "+N more" (`.caption2`, `.secondary`). The header `Label("Today", …)` gets `.widgetAccentable()`. "All clear ✨" becomes `Label("All clear", systemImage: "checkmark.circle")`.
- Families stay `.systemSmall, .systemMedium`. Lock Screen accessory families and Control Center controls are Track C3 (they reuse `DeepLink` and `CompleteTaskIntent`).

### E. App routing (`AppShell.swift`)

```swift
@State private var pendingDeepLink: DeepLink?
@State private var openTaskRequest: TaskOpenRequest?      // struct TaskOpenRequest: Equatable { let id: UUID; let taskId: String }
@Environment(\.openWindow) private var openWindow         // macOS task window
…
.onOpenURL { url in guard let link = DeepLink(url: url) else { return }; route(link) }
.handlesExternalEvents(preferring: ["*"], allowing: ["*"])   // the existing window takes the URL; no second vault window on the Mac
.onChange(of: indexService.state) { if indexService.state == .ready, let link = pendingDeepLink { pendingDeepLink = nil; route(link) } }
```
`NotetakerApp.swift`: add `.handlesExternalEvents(matching: [])` to the `WindowGroup("Task", id: "task-detail", …)` scene (`:68-80`) so a URL never spawns an empty Task window. One modifier; nothing else in that file.

`route(_:)`:
- `.today`: iOS `selectedTab = "today"`; macOS `selectedTab = "todo"`.
- `.tasks`: `selectedTab = "todo"` on both.
- `.capture`: if `indexService.state != .ready` → park in `pendingDeepLink`; else `show("todo") { quickAddSignal += 1 }` (the path ⇧⌘N takes).
- `.note(id, line)`: if not ready → park; else if `notesModel.notesById[id] != nil` → `notesModel.openNote(id, jumpToLine: line)`, `selectedTab = "notes"`; else → `.today` (iOS) / `.tasks` (macOS).
- `.task(id)`: if not ready → park. Else if `indexService.openTasks().contains { $0.id == id }`: iOS `show("todo") { openTaskRequest = TaskOpenRequest(id: UUID(), taskId: id) }`; macOS `openWindow(id: "task-detail", value: id)`. Else if `DeepLink.splitTaskId(id)` gives `(noteId, line)` → route as `.note(noteId, line)`. Else → `.today` / `.tasks`.
- **Launch tab (06 §3):** `route` assigns `selectedTab` after `restoredTab()` has chosen the launch tab, so a link always wins for that launch; a parked link shows the launch tab until the index is ready, then routes. No other interaction.
- The lock screen is untouched: routing changes state held in `AppShell` while it is locked (after Track A3 the lock screen replaces the content rather than covering it; `selectedTab`, `pendingDeepLink` and `openTaskRequest` are `AppShell` state and survive); the user unlocks and lands there.
- iOS only, in the existing `.task` that starts the service (`:150-162`), before `await indexService.start()`:

```swift
#if os(iOS)
    TaskCompletion.inAppHandler = { [weak indexService] taskId, rawLine in
        guard let service = indexService, service.state == .ready else { return false }
        let open = service.openTasks()
        // The id is "<noteId>#<line>" and lines shift: never complete by id alone.
        let noteId = DeepLink.splitTaskId(taskId)?.noteId
        guard let record = open.first(where: { $0.id == taskId && $0.rawLine == rawLine })
            ?? open.first(where: { $0.noteId == noteId && $0.rawLine == rawLine }) else { return false }
        await service.toggle(record)
        return true
    }
#endif
```

`TodoView.swift`: new `var openTaskRequest: TaskOpenRequest? = nil` + `.onChange(of: openTaskRequest) { if let r = openTaskRequest { detailTaskId = r.taskId } }` next to the `quickAddSignal` handler. `AppShell.todoTab` passes it (alongside whatever A4 and A6 added). `TaskOpenRequest` lives in `TodoView.swift`.

## Acceptance criteria

1. `AppIntentsKitTests` pass ×3 with the tables in §B and §C1 (CI `build-and-test`).
2. Phone (Release): small widget tap → Today tab; medium widget task-text tap → Tasks tab with that task's detail sheet; after editing the note so the line moves (snapshot now stale), the same tap opens the note at the old line on Notes; after trashing the note, the tap lands on Today. Each case also from a **cold** launch (swipe the app away first), and with the launch tab set to Notes (the link still wins).
3. Phone, check-off (the gate in §C3): circle tap completes the task in the file with the app killed, with the app in the background, and with the app locked; a recurring task advances its date and leaves the widget; after editing that line on the Mac so the snapshot is stale, the tap changes **nothing** (no wrong line is touched) and the row corrects itself on the next sync. The app does not come to the foreground.
4. Mac: `open "notetaker://today"` → To-Do tab; `open "notetaker://task/Inbox.md%231"` with a matching open task → Task window; `open "notetaker://note/Inbox.md?line=1"` → Inbox on Notes at line 1; `open "notetaker://capture"` → Quick Add. **None of these opens a second vault window or an empty Task window.** The desktop widget still renders, its tap focuses the app on To-Do, and its rows have no check button.
5. With app lock on, a widget tap shows the lock screen; after Face ID the right tab is showing.
6. `grep -rn '"notetaker://' App Widgets Shared` returns nothing (every URL is built by `DeepLink`); `grep -n 'struct TaskSnapshot' -r App Widgets Shared` shows `Shared/TaskSnapshot.swift` only; `grep -n 'payload' App/Services/VaultIndexService.swift` no longer shows the dictionary in `publishWidgetSnapshot`.
7. Accessibility (06 §2): VoiceOver on the widget reads "Complete <task>" for each circle and the task text as a link; the header and "+N more" are read; in the tinted/clear Home Screen styles the header and circles take the accent.
8. CI green (the widget extension builds for macOS and the iOS Simulator with its new dependencies). Robert: `xcodegen generate && git diff --exit-code App/Info.plist` is clean; `verify.sh` green; `scripts/install-ios.sh --yes`.

## Files expected to change

`project.yml` (URL types; two widget dependencies), `App/Info.plist` (by hand, the one block), `App/Shell/AppShell.swift`, `App/NotetakerApp.swift` (one modifier), `App/Todo/TodoView.swift`, `App/Services/VaultIndexService.swift` (`publishWidgetSnapshot` only), `Widgets/TodayTasksWidget.swift`, `Shared/TaskSnapshot.swift` (new), `Shared/TaskCompletion.swift` (new), `Packages/AppIntentsKit/Package.swift`, `Packages/AppIntentsKit/Sources/AppIntentsKit/{DeepLink.swift, TaskLineCompletion.swift}` (new), `Packages/AppIntentsKit/Tests/AppIntentsKitTests/{DeepLinkTests.swift, TaskLineCompletionTests.swift}` (new), `CLAUDE.md` (two lines: "Known traps": `App/Info.plist` is generated from `project.yml`; AppIntentsKit's package line: now holds `DeepLink` and `TaskLineCompletion`).
Must NOT touch: `Shared/AppGroup.swift`, `VaultIndexService.toggle` (the service path stays as it is), `HeadlessVaultWriter.swift`, `App/Intents/NotetakerIntents.swift`, `NotesView.swift`, `TodayView.swift`, any entitlements file, `Widgets/Info.plist`.

## Test plan

Builder: the two package test files; CI green; greps in 6. Robert: acceptance 2, 3, 5, 7 on the phone (use Quick-Added tasks in `Inbox.md`, one of them recurring; delete them afterwards), acceptance 4 from Terminal on the Mac, then 8.

## Non-goals

Lock Screen / accessory widget families, Control Center controls, a capture widget (all Track C3); notification scheduling (C2); widget configuration; Spotlight; Handoff changes (`NotesView.swift:381-390` already handles note continuation); a `goToday` `ShellCommand`; Siri phrases for Today; check-off from the Mac desktop widget; fixing `HeadlessVaultWriter` on iOS; undo for a widget check-off (tap the task in the app to reopen it).

## Builder model

sonnet. Follow §E's cold-start parking literally; do not add waits or sleeps. In §C3 keep the two rules that protect the wrong line from being completed: the in-app handler matches on `rawLine`, and the headless path goes through `TaskLineCompletion.completing`.
