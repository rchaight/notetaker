import Foundation
import GRDB
@testable import IndexKit
import Testing

struct NoteSearchTests {
    private func make() throws -> (IndexDatabase, NoteIndexer) {
        let (db, _) = try IndexDatabase.open(path: nil)
        return (db, NoteIndexer(database: db))
    }

    @Test func sanitizedQuotesAndPrefixesEachTerm() {
        #expect(FTSQuery.sanitized("foo \"bar") == "\"foo\"* \"bar\"*")
    }

    @Test func sanitizedCollapsesRepeatedSpaces() {
        #expect(FTSQuery.sanitized("a  b") == "\"a\"* \"b\"*")
    }

    @Test func sanitizedEmptyIsNil() {
        #expect(FTSQuery.sanitized("") == nil)
        #expect(FTSQuery.sanitized("   ") == nil)
    }

    @Test func searchHitsReturnSnippetContainingTerm() throws {
        let (db, indexer) = try make()
        try indexer.index(noteId: "a.md", contents: "# Alpha\n\nThe quokka lives on an island.\n", modifiedAt: nil)
        try indexer.index(noteId: "b.md", contents: "# Beta\n\nNothing relevant here.\n", modifiedAt: nil)
        let hits = try db.searchHits(matching: #""quokka"*"#)
        #expect(hits.count == 1)
        #expect(hits.first?.noteId == "a.md")
        #expect(hits.first?.snippet?.contains("quokka") == true)
        #expect((hits.first?.score ?? 0) > 0)
    }

    @Test func searchHitsOrderMatchesSearchNoteIds() throws {
        let (db, indexer) = try make()
        try indexer.index(
            noteId: "one.md",
            contents: "# One\n\nzebra and a lot of other filler words here to dilute it.\n",
            modifiedAt: nil
        )
        try indexer.index(noteId: "three.md", contents: "# Three\n\nzebra zebra zebra\n", modifiedAt: nil)
        try indexer.index(noteId: "two.md", contents: "# Two\n\nzebra zebra and some more words\n", modifiedAt: nil)
        let q = try #require(FTSQuery.sanitized("zebra"))
        let ids = try db.searchNoteIds(matching: q)
        let hits = try db.searchHits(matching: q)
        #expect(ids.count == 3)
        #expect(hits.map(\.noteId) == ids)
    }

    @Test func searchHitsOperatorCharactersDoNotThrow() throws {
        let (db, indexer) = try make()
        try indexer.index(noteId: "a.md", contents: "# A\n\nsome text\n", modifiedAt: nil)
        let q = try #require(FTSQuery.sanitized("a OR (b"))
        #expect(throws: Never.self) { try db.searchHits(matching: q) }
    }

    @Test func embeddedNoteCountCountsDistinctNotes() throws {
        let (db, _) = try make()
        try db.queue.write { database in
            try NoteRecord(id: "a.md", title: "a", folder: "", modifiedAt: nil, contentHash: "h").insert(database)
            try NoteRecord(id: "b.md", title: "b", folder: "", modifiedAt: nil, contentHash: "h").insert(database)
        }
        try db.replaceChunks(noteId: "a.md", chunks: [("one", [1, 0]), ("two", [0, 1])])
        try db.replaceChunks(noteId: "b.md", chunks: [("three", [1, 1])])
        #expect(try db.embeddedNoteCount() == 2)
        try db.queue.write { database in
            _ = try NoteRecord.deleteOne(database, key: "a.md")
        }
        #expect(try db.embeddedNoteCount() == 1)
    }

    @Test func excerptCollapsesWhitespaceAndTruncates() {
        #expect(NoteSearchHit.excerpt("a\n\n  b") == "a b")
        let long = String(repeating: "x", count: 200)
        #expect(NoteSearchHit.excerpt(long) == String(repeating: "x", count: 140) + "…")
        #expect(NoteSearchHit.excerpt("  \n") == nil)
    }
}

struct LockedChunkTests {
    private func make() throws -> (IndexDatabase, NoteIndexer) {
        let (db, _) = try IndexDatabase.open(path: nil)
        return (db, NoteIndexer(database: db))
    }

    private let query: [Float] = [1, 0]

    @Test func lockingANoteDeletesItsChunksAndExcludesIt() throws {
        let (db, indexer) = try make()
        try indexer.index(noteId: "n.md", contents: "# N\n\nsecret plaintext\n", modifiedAt: nil)
        try db.replaceChunks(noteId: "n.md", chunks: [("secret plaintext", [1, 0])])
        #expect(try db.semanticMatches(query: query).map(\.noteId) == ["n.md"])

        try indexer.index(noteId: "n.md", contents: "---\nlocked: true\n---\nciphertext\n", modifiedAt: nil)
        #expect(try db.embeddedNoteCount() == 0)
        #expect(try db.semanticMatches(query: query).isEmpty)
        #expect(try db.semanticSearch(query: query).isEmpty)
    }

    @Test func legacyChunksOfALockedNoteAreExcluded() throws {
        let (db, indexer) = try make()
        try indexer.index(noteId: "n.md", contents: "---\nlocked: true\n---\nciphertext\n", modifiedAt: nil)
        // Simulates a database from before the fix: chunks written after the note was locked.
        try db.replaceChunks(noteId: "n.md", chunks: [("stale plaintext", [1, 0])])
        #expect(try db.embeddedNoteCount() == 1)
        #expect(try db.semanticMatches(query: query).isEmpty)
        #expect(try db.semanticSearch(query: query).isEmpty)
    }

    /// The FTS body is written in the same transaction as the hash: after a
    /// lock, the old plaintext is not searchable and the title still is.
    @Test func lockingANoteBlanksItsKeywordBody() throws {
        let (db, indexer) = try make()
        try indexer.index(noteId: "n.md", contents: "# N\n\nsecret plaintext\n", modifiedAt: nil)
        #expect(try db.searchNoteIds(matching: "plaintext") == ["n.md"])

        try indexer.index(noteId: "n.md", contents: "---\nlocked: true\n---\nciphertext\n", modifiedAt: nil)
        #expect(try db.searchNoteIds(matching: "plaintext").isEmpty)
        #expect(try db.searchNoteIds(matching: "ciphertext").isEmpty)
        #expect(try db.searchNoteIds(matching: "n") == ["n.md"])
    }

    @Test func removingANoteClearsItsKeywordRow() throws {
        let (db, indexer) = try make()
        try indexer.index(noteId: "gone.md", contents: "# Gone\n\nfarewell text\n", modifiedAt: nil)
        try indexer.remove(noteId: "gone.md")
        #expect(try db.searchNoteIds(matching: "farewell").isEmpty)
        #expect(try db.searchNoteIds(matching: "gone").isEmpty)
    }

    @Test func unlockedNoteIsStillReturned() throws {
        let (db, indexer) = try make()
        try indexer.index(noteId: "ok.md", contents: "# Ok\n\nvisible text\n", modifiedAt: nil)
        try db.replaceChunks(noteId: "ok.md", chunks: [("visible text", [1, 0])])
        #expect(try db.semanticMatches(query: query).map(\.noteId) == ["ok.md"])
        #expect(try db.semanticSearch(query: query).map(\.noteId) == ["ok.md"])
    }
}
