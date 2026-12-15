import Foundation
import GRDB

/// One ranked search result. `snippet` is a short body excerpt around the match when the
/// provider has one (FTS5 snippet for keyword hits, the matching chunk's opening for semantic hits).
public struct NoteSearchHit: Identifiable, Equatable, Sendable {
    public let noteId: String
    public let snippet: String?
    /// Higher is better; only comparable within one provider's result list.
    public let score: Double
    public var id: String {
        noteId
    }

    public init(noteId: String, snippet: String?, score: Double) {
        self.noteId = noteId
        self.snippet = snippet
        self.score = score
    }

    /// Whitespace runs (including newlines) collapsed to single spaces, trimmed, cut to `limit`
    /// characters with a trailing "…" when cut. Empty input gives nil.
    public static func excerpt(_ text: String, limit: Int = 140) -> String? {
        let collapsed = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        guard collapsed.count > limit else { return collapsed }
        return String(collapsed.prefix(limit)) + "…"
    }
}

/// The seam the Search tab reads through.
public protocol NoteSearchProviding: Sendable {
    func search(_ query: String, limit: Int) async -> [NoteSearchHit]
}

/// FTS5 query sanitizing, shared by `searchNoteIds` and `searchHits`.
public enum FTSQuery {
    /// Trim `.whitespaces`, split on " " (empty pieces dropped), each term becomes
    /// `"<term without double quotes>"*`, joined by " ". Empty/whitespace input gives nil.
    public static func sanitized(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.split(separator: " ")
            .map { "\"\($0.replacingOccurrences(of: "\"", with: ""))\"*" }
            .joined(separator: " ")
    }
}

public extension IndexDatabase {
    /// BM25-ranked hits with an FTS5 body snippet. `score` is `-bm25` (higher is better).
    func searchHits(matching query: String, limit: Int = 50) throws -> [NoteSearchHit] {
        try queue.read { db in
            let rows = try Row.fetchAll(
                db,
                sql: """
                SELECT noteId, snippet(noteFTS, 2, '', '', '…', 12) AS snip, bm25(noteFTS) AS rank
                FROM noteFTS WHERE noteFTS MATCH ?
                ORDER BY rank LIMIT ?
                """,
                arguments: [query, limit]
            )
            return rows.compactMap { row -> NoteSearchHit? in
                guard let noteId: String = row["noteId"] else { return nil }
                let snip: String? = row["snip"]
                let rank: Double = row["rank"] ?? 0
                return NoteSearchHit(
                    noteId: noteId,
                    snippet: snip.flatMap { NoteSearchHit.excerpt($0) },
                    score: -rank
                )
            }
        }
    }

    /// How many distinct notes have at least one stored embedding chunk.
    func embeddedNoteCount() throws -> Int {
        try queue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(DISTINCT noteId) FROM noteChunk") ?? 0
        }
    }
}
