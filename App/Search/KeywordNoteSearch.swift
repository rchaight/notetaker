import Foundation
import IndexKit

/// FTS5 keyword results from the derived index.
struct KeywordNoteSearch: NoteSearchProviding {
    let service: VaultIndexService

    func search(_ query: String, limit: Int) async -> [NoteSearchHit] {
        await MainActor.run { service.searchHits(query, limit: limit) }
    }
}
