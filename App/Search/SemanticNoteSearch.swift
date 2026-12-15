import Foundation
import IndexKit

/// Meaning-ranked results from the embeddings the index already stores.
struct SemanticNoteSearch: NoteSearchProviding {
    let service: VaultIndexService

    func search(_ query: String, limit: Int) async -> [NoteSearchHit] {
        await service.semanticHits(query, limit: limit)
    }
}
