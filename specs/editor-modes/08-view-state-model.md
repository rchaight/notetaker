# 08 — Merge groundwork: `EditorViewState` (two axes), migration, caret box

> **Base: `ui/program`** (file:line read at `c3e948d`; re-read after `main` is merged in). Branch `ui/e08-view-state`, PR into `ui/program`, commit prefix `UI E08:`, PROGRESS row **272**.
> Phase 2 (owner decision 1, 2026-12-15). Wave U2: after spec 04 (both edit the iOS half of `MarkdownEditor.swift`). Nothing the user sees changes in this spec; spec 09 switches the app over.

## Scope

EditorKit pieces the one-screen editor needs, with tests, and nothing in `App/`:

1. `EditorViewState`: the two axes that replace the three-way `EditorMode` (Show Markdown; Preview), their storage keys, and the migration from the stored `editorMode` raw value.
2. `EditorCaretBox`: a way for the app to ask the editor where the caret is, on both platforms, without a SwiftUI state write per caret move. This is what lets the phone keep its place when Preview opens.

## Verified findings (`ui/program` @ `c3e948d`)

- `EditorMode` is `source | live | reading` (`EditorMode.swift:10-11`), stored as a raw string under `@AppStorage("editorMode")`, default `.live` (`NotesView.swift:38`, `SettingsView.swift:42`).
- Fonts are stored per mode: `EditorFontPreferences.keys(for:)` (`EditorFontPreferences.swift:46-52`). The migration pattern and its testable store protocol (`EditorFontStore`, `get` / `set`) are in the same file (`migrateLegacyKeys`, `:174-190`); `NotetakerApp.swift:32` runs it at launch.
- The app finds the caret line for the editor → Reading switch by walking the window for the text view, macOS only; on iOS `editorCaretLine()` returns nil (`NotesView.swift:1932-1942`), so Reading opens at the top.
- EditorKit publishes formatting state through `onSelectionContext`, only when it changes, and not the caret offset (`MarkdownEditor.swift:51-53`).

## Design

### `EditorMode.swift`

```swift
/// What the editing screen shows. Two independent switches replace the three-way mode:
/// the same text view shows markers hidden off the caret (default) or raw markdown, and
/// Preview swaps in the rendered read-only view.
public struct EditorViewState: Equatable, Sendable {
    public var showMarkup: Bool      // "Show Markdown", ⌘/
    public var previewing: Bool      // "Preview", ⌘E

    public init(showMarkup: Bool = false, previewing: Bool = false)
    /// source → (true, false); live → (false, false); reading → (false, true)
    public init(legacy mode: EditorMode)

    public static let showMarkupKey = "editor.showMarkup"
    public static let previewingKey = "editor.previewing"
    static let legacyModeKey = "editorMode"

    /// Runs once: when neither new key exists and `editorMode` holds a valid raw value, writes
    /// the two new keys from it. Never deletes or rewrites `editorMode`. A missing or unknown
    /// legacy value writes nothing (the defaults, false / false, are the old default, Live).
    public static func migrateIfNeeded(store: EditorFontStore)

    public var isEditing: Bool { !previewing }
    /// `livePreview:` for `MarkdownEditor`.
    public var hidesMarkers: Bool { !showMarkup }
    /// Which stored font row applies: Preview → .reading, Show Markdown → .source, else .live.
    public var fontMode: EditorMode
}
```

- `EditorMode` stays: it names the three font rows and decodes the legacy value. Its `next`, `symbol`, `title` and `shortTitle` stay until spec 09 stops using them; do not delete them here (the app would not compile).
- Both axes are remembered globally, like the single mode was. Per-note memory remains a non-goal.

### `EditorCaretBox` — `MarkdownEditor.swift`

```swift
/// A plain reference box the editor keeps current. Not observable: reading it never
/// invalidates a view, and writing it costs nothing per caret move.
public final class EditorCaretBox: @unchecked Sendable {
    public var utf16Offset: Int?
    public init() {}
}
```

- `MarkdownEditor` gains `caret: EditorCaretBox? = nil` (last init parameter, both platforms). The coordinator stores it and sets `utf16Offset` to the selection's location at the end of `restyle`, in `textViewDidChangeSelection`, and after an applied command. Main-actor use only.
- No other behaviour changes; with `caret == nil` the editor is byte-for-byte as before.

## Acceptance criteria

1. `EditorViewStateTests.swift`: `init(legacy:)` maps the three modes as specified; `fontMode` returns `.reading` whenever `previewing`, else `.source` when `showMarkup`, else `.live`; `isEditing` and `hidesMarkers` as defined.
2. Migration, with an in-memory `EditorFontStore`: `editorMode = "source"` → `editor.showMarkup == true`, `editor.previewing == false`; `"reading"` → false / true; `"live"` → false / false; absent → nothing written; `"garbage"` → nothing written; a second run after the user flipped a new key does not overwrite it; `editorMode` is still present and unchanged after every case.
3. Caret box (macOS coordinator test, pattern `RevealScopeTests.swift:378-390`): after `setSelectedRange` + the selection notification, `box.utf16Offset` equals the selection location; after `restyle` likewise; with no box passed nothing crashes.
4. `git diff origin/ui/program --stat` lists only `EditorMode.swift`, `MarkdownEditor.swift`, the new test file and `PROGRESS.md`; nothing under `App/`. The app still builds on both platforms (CI `build-and-test`). All EditorKit tests green.

## Files expected to change

`Packages/EditorKit/Sources/EditorKit/EditorMode.swift`, `Packages/EditorKit/Sources/EditorKit/MarkdownEditor.swift` (init, stored property, three one-line writes per coordinator), `Packages/EditorKit/Tests/EditorKitTests/EditorViewStateTests.swift` (new), `PROGRESS.md` (row 272).

**Must NOT touch:** `App/` (spec 09), `EditorFontPreferences.swift` (its keys and migration stay as they are), `MarkdownHighlighter.swift`, ReadingKit.

## Non-goals

Any UI; removing `EditorMode`; merging the Source and Live font rows; per-note state; replacing the macOS window walk (spec 09 may, once the box exists).

## Tests

`EditorViewStateTests` (acceptance 1–3) in CI.

## DEVICE-ONLY checks

None: nothing visible changes. Spec 09's checklist covers the migration on a real install.

## Builder model

sonnet.
