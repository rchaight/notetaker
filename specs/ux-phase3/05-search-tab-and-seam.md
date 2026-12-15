# 05 — Search tab: keyword hits + related-by-meaning, behind the `NoteSearchProviding` seam

> **Re-baselined 2026-12-15 on `ui/program` @ `efb9477` (Track A merged).** `Packages/IndexKit` (all of it), `Packages/AIKit` and `NotesModel.swift` were not touched by Track A, so their numbers stand. `VaultIndexService.swift` is unchanged above `deleteTask` (~`:660`); A4 added 26 lines there (`deleteTask` now returns a receipt, plus `restoreDeletedTask`), so everything below moved: `semanticSearchNoteIds` is ~`:1369-1376`, `searchNoteIds` ~`:1380-1387`. `NotesView.swift` and `AppShell.swift` shifted (new numbers below). Neither A7 (PR #16) nor any earlier Phase 3 wave touches `VaultIndexService.swift` or IndexKit, so this spec's numbers are stable. Changes: `06-amendments.md` §15.1.
> Branch `ui/b05-search` from `ui/program`, PR into `ui/program`, PROGRESS row **257** (`00-overview.md`).
> **Amended 2026-12-14** by `06-amendments.md` §1, §2, §14 (a second provider over the embeddings the index already stores, shown as a "Related" section with a toggle).
> **Corrected while re-baselining:** (1) saved searches are **not** a `stringArray`: `@AppStorage("savedNoteSearches")` holds a JSON-encoded `[String]` in one `String` (`NotesView.swift` ~`:82`, decoded in `savedSearches` ~`:2470-2472`), so the original `UserDefaults.standard.stringArray(forKey:)` would always have been empty; (2) `NotesModel.noteTitle(ofPath:)` is defined at `NotesModel.swift:1484` (`NotesView.swift` ~`:918` is a call); (3) the current sanitizer splits on a single space, not on all whitespace, and the refactor must keep that; (4) semantic search is not UI-less: the Notes sidebar already appends `semanticSearchNoteIds` results to its FTS list on both platforms, unlabelled (`NotesView.swift` ~`:302-307`, and `visibleNotes` ~`:2770-2773`).

## Goal

An iPhone Search tab over the existing FTS5 keyword search, with body snippets, plus a labelled "Related" section from the on-device embeddings the index already stores. The view takes results from one small protocol and never calls FTS or the embedding code itself. Track S (hybrid ranking) later swaps the provider; the view and the shell do not change.

## Verified findings

- Keyword: `VaultIndexService.searchNoteIds(_:)` (`App/Services/VaultIndexService.swift` ~`:1380-1387`) trims `.whitespaces`, splits on `" "`, quotes each term with inner quotes stripped and a `*` suffix, joins with spaces, and calls `IndexDatabase.searchNoteIds(matching:limit:)` (`Packages/IndexKit/Sources/IndexKit/IndexDatabase.swift:166-177`: `SELECT noteId FROM noteFTS WHERE noteFTS MATCH ? ORDER BY bm25(noteFTS) LIMIT ?`). The FTS table is `noteFTS(noteId UNINDEXED, title, body)` (`:143-147`), so `body` is column 2 for FTS5's `snippet()`.
- Callers of `searchNoteIds`: the Notes sidebar (`NotesView.swift`, `visibleNotes` ~`:2760-2774`) and the command palette (`AppShell.swift` ~`:154`, the `searchBodies:` argument). Their behaviour must not change.
- **Embeddings are stored in the index on every Apple platform.** `VaultIndexService` holds `private let embeddings = AppleEmbeddingProvider()` (`:66`, no platform gate); each scan calls `scheduleEmbedding(noteId:contents:)` for every note whose index row changed (`:207-209`), which chunks the body (`EmbeddingChunker`, ≤ 800 characters) and writes vectors with `IndexDatabase.replaceChunks` (`:579-592`) into `noteChunk(noteId, chunkIndex, text, embedding BLOB)` (`IndexDatabase.swift:133-140`, float32). `AppleEmbeddingProvider` (`Packages/AIKit/Sources/AIKit/EmbeddingProvider.swift:16-51`) is `NLContextualEmbedding(language: .english)` under `#if canImport(NaturalLanguage)`, so it compiles and runs on iOS; `isAvailable()` returns true when the model assets are on the device and otherwise asks the system to download them.
- Query side: `IndexDatabase.semanticSearch(query:limit:)` (`:264-279`) and `semanticMatches(query:limit:)` (`:284-303`, also returns the matching chunk's text; used by the MCP server) do a brute-force cosine over **all** chunks. `semanticSearchNoteIds` (`VaultIndexService.swift` ~`:1369-1376`) embeds the query, calls `semanticSearch(limit: 8)` on the main actor and keeps scores `> 0.45`. `IndexDatabase` is a `Sendable` final class over a `DatabaseQueue` (`:8-12`), so a scan can run off the main actor.
- Limits of what is stored: a note is embedded only when it is (re)indexed as changed while the model is available; there is no backfill, so coverage on a given device can be partial. Locked notes are tracked in `lockedNoteIds` (`:58`, private); their bodies are ciphertext.
- `NotesModel.recents` (`NotesModel.swift:74`) exists; `notes: [VaultItem]` (`:37`) has `id`/`relativePath` for titles and folders; `NotesModel.noteTitle(ofPath:)` (`:1484`, `nonisolated static`).
- `PaletteRanking` (`IndexKit/PaletteRanking.swift`) is Foundation-only and tested; it is the precedent for pure search types in IndexKit. IndexKit is built on Linux by CI. Tests open an in-memory database with `IndexDatabase.open(path: nil)` (`NoteIndexerTests.swift:8`); chunk tests exist (`IndexDatabaseTests.swift:160-195`).
- No rescan may happen from this surface (PROGRESS 242).

## Design

### A. IndexKit (`NoteSearch.swift`, new; Foundation only)

```swift
/// One ranked search result. `snippet` is a short body excerpt around the match when the
/// provider has one (FTS5 snippet for keyword hits, the matching chunk's opening for semantic hits).
public struct NoteSearchHit: Identifiable, Equatable, Sendable {
    public let noteId: String
    public let snippet: String?
    /// Higher is better; only comparable within one provider's result list.
    public let score: Double
    public var id: String { noteId }
    public init(noteId: String, snippet: String?, score: Double)
    /// Whitespace runs (including newlines) collapsed to single spaces, trimmed, cut to `limit`
    /// characters with a trailing "…" when cut. Empty input → nil.
    public static func excerpt(_ text: String, limit: Int = 140) -> String?
}

/// The seam the Search tab reads through.
public protocol NoteSearchProviding: Sendable {
    func search(_ query: String, limit: Int) async -> [NoteSearchHit]
}

/// FTS5 query sanitizing, moved out of the app so `searchNoteIds` and `searchHits` share it.
public enum FTSQuery {
    /// Exactly what `VaultIndexService.searchNoteIds` does today: trim `.whitespaces`, split on " "
    /// (empty pieces dropped), each term → `"<term without double quotes>"*`, joined by " ".
    /// Empty/whitespace input → nil.
    public static func sanitized(_ raw: String) -> String?
}
```

`IndexDatabase` additions:
- `searchHits(matching query: String, limit: Int = 50) throws -> [NoteSearchHit]`: `SELECT noteId, snippet(noteFTS, 2, '', '', '…', 12) AS snippet, bm25(noteFTS) AS rank FROM noteFTS WHERE noteFTS MATCH ? ORDER BY rank LIMIT ?`; `score = -rank` (bm25 is lower-is-better); an empty snippet → nil. `searchNoteIds` is unchanged.
- `embeddedNoteCount() throws -> Int`: `SELECT COUNT(DISTINCT noteId) FROM noteChunk`.

### B. App

- `VaultIndexService.searchNoteIds` now does `guard let database, let q = FTSQuery.sanitized(query) else { return [] }` — same result as before (acceptance 5). Beside it:

```swift
func searchHits(_ query: String, limit: Int = 50) -> [NoteSearchHit]       // same guard, database.searchHits

/// Meaning-ranked hits for the Search tab, from the stored chunk vectors. Empty when the on-device
/// model is unavailable or the query is under 3 characters. The cosine scan runs off the main actor.
func semanticHits(_ query: String, limit: Int = 8) async -> [NoteSearchHit]

/// How many indexed notes have vectors. Cheap (two COUNT-style reads); (0, 0) before the database opens.
func semanticCoverage() -> (embedded: Int, total: Int)
```
  `semanticHits`: trim; `guard let database, trimmed.count > 2, await embeddings.isAvailable(), let vector = try? await embeddings.embed([trimmed]).first else { return [] }`; `let locked = lockedNoteIds`; `let matches = await Task.detached(priority: .userInitiated) { (try? database.semanticMatches(query: vector, limit: limit * 2)) ?? [] }.value`; return `matches.filter { $0.score > 0.45 && !locked.contains($0.noteId) }.prefix(limit).map { NoteSearchHit(noteId: $0.noteId, snippet: NoteSearchHit.excerpt($0.text), score: Double($0.score)) }`. `0.45` is the floor `semanticSearchNoteIds` already uses (~`:1375`); leave that function and the Notes sidebar alone. `semanticCoverage`: `((try? database.embeddedNoteCount()) ?? 0, (try? database.indexedNoteIds().count) ?? 0)`.
  Nothing here embeds notes, rescans, or changes when vectors are written.
- `App/Search/KeywordNoteSearch.swift` (new): `struct KeywordNoteSearch: NoteSearchProviding { let service: VaultIndexService; func search(_ query: String, limit: Int) async -> [NoteSearchHit] { await MainActor.run { service.searchHits(query, limit: limit) } } }` (`VaultIndexService` is `@MainActor`, hence `Sendable`).
- `App/Search/SemanticNoteSearch.swift` (new): `struct SemanticNoteSearch: NoteSearchProviding { let service: VaultIndexService; func search(_ query: String, limit: Int) async -> [NoteSearchHit] { await service.semanticHits(query, limit: limit) } }`.
- `App/Search/SearchView.swift` (new, whole file `#if os(iOS)`):

```swift
struct SearchView: View {
    let provider: any NoteSearchProviding            // the main list
    var related: (any NoteSearchProviding)? = nil    // optional second list ("Related")
    var relatedCoverage: () -> (embedded: Int, total: Int) = { (0, 0) }
    let notes: [VaultItem]                // for title/folder lookup; passed by AppShell from notesModel.notes
    let recents: [String]                 // notesModel.recents
    var openNote: (String) -> Void
    @State private var query = ""
    @State private var hits: [NoteSearchHit] = []
    @State private var relatedHits: [NoteSearchHit] = []
    @State private var relatedLoading = false
    @AppStorage("search.includeRelated") private var includeRelated = true
    @AppStorage("savedNoteSearches") private var savedSearchesData = "[]"   // JSON [String], same key and shape as NotesView
}
```
  `NavigationStack { List { … }.navigationTitle("Search").searchable(text: $query, prompt: "Search notes") }`.
  `.task(id: "\(query)|\(includeRelated)")`: sleep 250 ms; return if cancelled; `trimmed.isEmpty` → clear both lists and return; `hits = await provider.search(trimmed, limit: 50)`; then, when `includeRelated`, `related != nil`: `relatedLoading = true`; `let more = await related.search(trimmed, limit: 8)`; return if cancelled; `relatedHits = more.filter { r in !hits.contains { $0.noteId == r.noteId } }`; `relatedLoading = false`. Otherwise `relatedHits = []`.
  Rows:
  - Empty query → Section "Saved searches" (decode `savedSearchesData` as `[String]`; row tap sets `query`; hidden when empty) and Section "Recent notes" (`recents` that still exist in `notes`, tap opens).
  - Non-empty → Section (no header) with one row per keyword hit: title (`NotesModel.noteTitle(ofPath:)`), folder caption (path minus the file name, when any), snippet (`.secondary`, `lineLimit(2)`, 4 at accessibility sizes), tap → `openNote(hit.noteId)`; hits whose note is not in `notes` (stale index) are skipped. Then, when `includeRelated && related != nil`: Section "Related" with the same row for each of `relatedHits`, or a `ProgressView()` row while `relatedLoading` and the list is empty; the section is omitted when it has nothing to show. When both sections are empty and nothing is loading → `ContentUnavailableView.search(text: query)`.
  - Always last, when `related != nil`: Section with `Toggle("Include related notes", isOn: $includeRelated)` and a footer from `relatedCoverage()`: `embedded == 0` → "Finds notes by meaning, on this device. No notes are indexed for meaning yet; they are added as notes change." otherwise "Finds notes by meaning, on this device. Covers \(embedded) of \(total) notes."
  Rows are DesignKit `RowButton`s (`RowButton(isSelected:action:label:)`, `Packages/DesignKit/Sources/DesignKit/IconButton.swift`; not `onTapGesture`), each one accessibility element (`.accessibilityElement(children: .combine)` on the label content): "<title>, <folder>, <snippet>". Fonts are `DS.Typography.rowTitle` / `.rowMeta` (both exist; `import DesignKit`).
  The view never imports GRDB or AIKit, never calls `searchNoteIds`, `semanticSearchNoteIds`, `semanticHits` or `rescan`.
- `AppShell.searchTab` (wired by spec 01, as a tab inside `shellContent`'s iOS `TabView`, so A3's lock screen replaces Search like every other tab and the query does not survive a lock):

```swift
SearchView(
    provider: KeywordNoteSearch(service: indexService),
    related: SemanticNoteSearch(service: indexService),
    relatedCoverage: { indexService.semanticCoverage() },
    notes: notesModel.notes, recents: notesModel.recents
) { id in notesModel.openNote(id, jumpToLine: nil); selectedTab = "notes" }
```

### C. What stays for Track S

Keyword and related results are two lists, not one ranking. Track S owns: a fused ranking (RRF), a vector cache so the scan does not read every blob per query, backfilling notes that were indexed while the model was unavailable, and non-English models. It ships as one `NoteSearchProviding` passed as `provider:` with `related: nil`; `SearchView` does not change.

## Acceptance criteria

1. IndexKit `NoteSearchTests.swift` (in-memory `IndexDatabase.open(path: nil)`; nothing on disk): `sanitizedQuotesAndPrefixesEachTerm` (`foo "bar` → `"foo"* "bar"*`), `sanitizedCollapsesRepeatedSpaces` (`a  b` → `"a"* "b"*`), `sanitizedEmptyIsNil`, `searchHitsReturnSnippetContainingTerm` (index two notes; search a word only in one body → one hit, snippet contains the word, `score > 0`), `searchHitsOrderMatchesSearchNoteIds` (three notes with differing term density → identical id order from both calls), `searchHitsOperatorCharactersDoNotThrow` (`a OR (b` through `FTSQuery.sanitized` → no throw), `embeddedNoteCountCountsDistinctNotes` (two chunks for one note, one for another → 2; after deleting a note → 1), `excerptCollapsesWhitespaceAndTruncates` (`"a\n\n  b"` → `"a b"`; 200 characters → 140 + `…`; `"  \n"` → nil). All IndexKit tests pass ×3; `linux-packages` CI green.
2. Phone: Search tab shows the system search field; typing a body-only word lists the note with a snippet within ~300 ms of the last keystroke; tap opens the note on the Notes tab; empty query shows saved searches (the same ones the Notes sidebar saved) and recent notes; a note trashed since the last index does not appear.
3. Phone, related: with "Include related notes" on and a query that names a topic without using a note's words (pick one from your vault), a "Related" section appears under the keyword hits, never repeats a keyword hit, never shows a locked note, and each row has an excerpt; typing stays smooth while it loads; turning the toggle off removes the section and the footer still reports coverage; with zero keyword hits and zero related hits → "No Results for …".
4. `grep -nE 'rescan|searchNoteIds|semanticSearchNoteIds|semanticHits|import GRDB|import AIKit|onTapGesture' App/Search/SearchView.swift` returns nothing; `grep -n 'stringArray' App/Search/*.swift` returns nothing.
5. Mac: Notes sidebar search and the palette's "In note text" section return the same ids in the same order as before (spot-check three queries before/after; `searchNoteIds` is a pure refactor).
6. Accessibility (06 §2): VoiceOver reads each result as one element and the toggle with its footer; at AX3 titles wrap, snippets show up to four lines, nothing is clipped.
7. Swapping the two providers for one hybrid `NoteSearchProviding` in `AppShell.searchTab` is the only change Track S needs on the UI side (documented in the file header of `SearchView.swift`).

## Files expected to change

`Packages/IndexKit/Sources/IndexKit/NoteSearch.swift` (new), `Packages/IndexKit/Sources/IndexKit/IndexDatabase.swift` (two methods), `Packages/IndexKit/Tests/IndexKitTests/NoteSearchTests.swift` (new), `App/Services/VaultIndexService.swift` (sanitizer call + three methods), `App/Search/{KeywordNoteSearch, SemanticNoteSearch, SearchView}.swift` (new).
Must NOT touch: `AppShell.swift` (01 wires the tab), `NotesView.swift`, `CommandPalette.swift`, `PaletteRanking.swift`, `MCPKit`, `RemoteServer`, `Packages/AIKit`, `Packages/DesignKit`, `scheduleEmbedding`, `semanticSearchNoteIds`, `IndexDatabase.semanticSearch`/`semanticMatches`/`replaceChunks`, and in `VaultIndexService.swift` A4's `deleteTask` / `restoreDeletedTask` / `DeletedTask` (add the search methods beside `searchNoteIds`, nowhere else).

## Test plan

Builder: the eight package tests; CI green on the draft PR into `ui/program` (IndexKit on macOS and Linux; the iOS Simulator build compiles `App/Search/*.swift` even though nothing presents `SearchView` until spec 01); the greps in 4. Robert: acceptance 2, 3, 6 with the scratch note `_phase3-scratch.md` containing a unique body word (trash the note afterwards); acceptance 5 on the Mac.

## Non-goals

Fused keyword + semantic ranking, a vector cache, embedding backfill, other languages (all Track S); changing the Notes sidebar's unlabelled semantic merge; search inside the open note (`findSignal` exists); search on the Mac (sidebar + palette already); highlighting the match inside the snippet; search history beyond the existing saved searches; a `NoteSearchProviding` implementation in MCPKit.

## Builder model

sonnet. The one subtle part is `semanticHits`: capture `database`, `vector` and `locked` as locals before `Task.detached`, and do not touch `self` inside it.
