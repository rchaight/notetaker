# 02 — D1: word count and autocomplete candidates off the per-keystroke body path

> **Base: `main`** (`origin/main` @ `4e19355`; every file:line below was read there). Branch `fix/editor-keystroke-body`, PR into `main`, commit prefix `Editor:`, PROGRESS row **266**.
> Owner defect D1, the SwiftUI half. Wave M1; disjoint from every other Phase 1 spec.

## Scope

Typing writes `model.noteText`, which re-evaluates `NotesView.body`. Today that evaluation counts every word in the note, builds three autocomplete arrays (one of them from a database read) and redraws the stats chip that floats over the text. Move all four off that path. No visible change except that the word count updates a moment after typing stops.

## Verified findings (`origin/main` @ `4e19355`)

- The editor binding writes the model on every keystroke: `set: { model.noteText = $0; model.textChanged() }` (`App/Notes/NotesView.swift:1645`); `NotesModel` is `@Observable` (`NotesModel.swift:26`), so `body` re-runs.
- `wordCount` splits the whole note (`NotesView.swift:2785-2787`); `statsChip` (`:2862-2868`) calls it; the chip is an overlay on the editor (`Text(statsChip)…dsFloatingGlass()`, `:1670-1678`).
- The `MarkdownEditor(…)` call (`:1642`) passes `tagCandidates: allTags.map(\.tag)` (`:1653`), `linkCandidates: model.notes.map(noteTitle)` (`:1654`; `noteTitle` builds a `URL` per note, and the vault has about 1,900) and `mentionCandidates: indexService.allAssignees()` (`:1655`; a database read, `VaultIndexService.swift:1222-1224`).
- `allTags` is already refreshed in `.task(id: indexService.tasksVersion)` (`NotesView.swift:765`). `VaultItem` is `Equatable` (`Packages/VaultKit/Sources/VaultKit/VaultItem.swift:4`).
- The editor reads the candidate arrays only when a completion token is open (`MarkdownEditor.swift:619-626`, `:637-642`), so slightly stale arrays cost nothing.

## Design

### Stats chip: new `App/Notes/EditorStatsChip.swift`

```swift
struct EditorStatsChip: View {
    let noteID: String?
    let text: String

    @State private var label = ""

    var body: some View {
        Text(label)
            // the existing chip modifiers move here unchanged
            .task(id: Key(noteID: noteID, length: text.utf16.count)) {
                // First show for a note: no delay. After that: wait, then count.
                …
            }
    }
}
```

- `Key` is `noteID` plus the UTF-16 length: cheap to compute each evaluation, and it changes on every insertion, deletion and note switch. `.task(id:)` cancels the previous task when the key changes, which is the debounce.
- The task sleeps 300 ms (skip the sleep when `label` is empty or `noteID` changed since the last count), then counts words off the main actor (`Task.detached` or a `nonisolated` static function taking the `String`) and sets `label` to the same text `statsChip` produces today: `"0 words"` or `"\(words) words · \(minutes) min read"` at 220 wpm with a one-minute floor.
- An edit that keeps the length the same (toggling `[ ]` to `[x]`) does not change the word count; no refresh is needed.
- `NotesView` replaces `Text(statsChip)` and its modifiers with `EditorStatsChip(noteID: model.selectedID, text: model.noteText)` and deletes `wordCount` and `statsChip`. If anything else reads `wordCount`, give it the same static counter, called on demand, never from `body`.

### Candidates: three `@State` arrays in `NotesView`

- `@State private var tagCandidates: [String] = []`, set where `allTags` is assigned (`:765` block): `tagCandidates = allTags.map(\.tag)`.
- `@State private var mentionCandidates: [String] = []`, set in the same block: `mentionCandidates = indexService.allAssignees()`.
- `@State private var linkCandidates: [String] = []`, refreshed by `.onChange(of: model.notes, initial: true) { linkCandidates = model.notes.map(noteTitle) }` on the same view that carries the `.task`.
- The `MarkdownEditor(…)` call passes the three state arrays.

## Acceptance criteria

1. `grep -n 'split(whereSeparator' App/Notes/NotesView.swift` returns nothing; the only word-splitting code is in `EditorStatsChip.swift`, outside any `body`.
2. `grep -n 'allAssignees()' App/Notes/NotesView.swift` shows one line, inside the `.task(id: indexService.tasksVersion)` block. `grep -n 'notes.map(noteTitle)' App/Notes/NotesView.swift` shows one line, inside the `.onChange(of: model.notes…)` closure. `grep -n 'allTags.map' App/Notes/NotesView.swift` shows no line inside the `MarkdownEditor(` call.
3. `grep -n 'statsChip\|var wordCount' App/Notes/NotesView.swift` returns nothing.
4. The chip text for a given note is the same string as before (`"0 words"`, or words and minutes at 220 wpm, minimum one minute).
5. `git diff origin/main --stat` lists only `App/Notes/NotesView.swift`, `App/Notes/EditorStatsChip.swift` and `PROGRESS.md`. CI green (`build-and-test` builds macOS and the iOS Simulator; `format`).

## Files expected to change

`App/Notes/NotesView.swift`, `App/Notes/EditorStatsChip.swift` (new; `App/` is a directory source, no `project.yml` edit), `PROGRESS.md` (row 266).

**Must NOT touch:** any package (EditorKit's `tagCandidates:` / `linkCandidates:` / `mentionCandidates:` API stays as it is), `NotesModel.swift`, `VaultIndexService.swift`, the `MarkdownEditor(…)` arguments other than the three candidate lines, the mode picker and `setMode`.

## Non-goals

- The `textView.string != text` comparison in `updateNSView` (`MarkdownEditor.swift:267`): it is one string compare and guards the outside-swap path.
- Splitting `NotesView.body` into smaller views, or stopping `body` from re-evaluating on a keystroke.
- A selection word count.
- The restyle itself (spec 01).

## Tests

No package logic. CI build plus the greps in acceptance 1–3 and 5.

## DEVICE-ONLY checks (Robert)

1. Open a long note: the chip shows the count at once. Type: the count follows about a third of a second after you stop, and the chip does not blink while you type.
2. Switch notes: the count is the new note's, with no stale number.
3. Type `#`, `[[` and `@` in a note: tag, note-title and person completions still appear. Create a note or add a tag elsewhere, come back: the new one is offered.

## Builder model

sonnet.
