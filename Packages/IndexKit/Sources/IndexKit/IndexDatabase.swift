import Foundation
import GRDB

/// The derived, disposable index. THE invariant: everything in here is
/// rebuildable by re-scanning the vault — losing this file is never data
/// loss. On any schema-version mismatch we simply drop everything and let
/// the caller trigger a full rescan.
public final class IndexDatabase: Sendable {
    /// Bump when the schema changes; mismatch wipes and rebuilds.
    public static let schemaVersion = 15

    public let queue: DatabaseQueue

    /// - Parameter path: file path, or nil for in-memory (tests).
    /// - Returns: `wiped` true when a stale schema was dropped — the caller
    ///   must rescan the vault.
    public static func open(path: String?) throws -> (database: IndexDatabase, wiped: Bool) {
        let queue: DatabaseQueue = try path.map { try DatabaseQueue(path: $0) } ?? DatabaseQueue()

        let storedVersion = try queue.read { db in
            try Int.fetchOne(db, sql: "PRAGMA user_version") ?? 0
        }
        var wiped = false
        if storedVersion != 0, storedVersion != schemaVersion {
            try queue.write { db in
                for table in try String.fetchAll(
                    db, sql: "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'"
                ) {
                    try db.execute(sql: "DROP TABLE IF EXISTS \(table.quotedDatabaseIdentifier)")
                }
                try db.execute(sql: "PRAGMA user_version = 0")
            }
            wiped = true
        }

        try migrator.migrate(queue)
        try queue.write { db in
            try db.execute(sql: "PRAGMA user_version = \(schemaVersion)")
        }
        return (IndexDatabase(queue: queue), wiped)
    }

    /// Read-only open for OUT-OF-PROCESS readers (the bundled MCP server).
    /// Deliberately NOT `open(path:)`: that one migrates and wipes on a
    /// version mismatch, which a second process must never do to the app's
    /// index. This one opens read-only, waits at most a second on a busy
    /// database, and throws rather than touching anything it doesn't
    /// recognise — callers fall back to scanning the vault files.
    public static func openReadOnly(path: String) throws -> IndexDatabase {
        var configuration = Configuration()
        configuration.readonly = true
        configuration.busyMode = .timeout(1.0)
        let queue = try DatabaseQueue(path: path, configuration: configuration)
        let storedVersion = try queue.read { db in
            try Int.fetchOne(db, sql: "PRAGMA user_version") ?? 0
        }
        guard storedVersion == schemaVersion else {
            throw ReadOnlyOpenError.schemaVersionMismatch(found: storedVersion, expected: schemaVersion)
        }
        return IndexDatabase(queue: queue)
    }

    public enum ReadOnlyOpenError: Error, CustomStringConvertible {
        case schemaVersionMismatch(found: Int, expected: Int)

        public var description: String {
            switch self {
            case let .schemaVersionMismatch(found, expected):
                "index schema version \(found) does not match \(expected) — open Notetaker to rebuild it"
            }
        }
    }

    private init(queue: DatabaseQueue) {
        self.queue = queue
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: NoteRecord.databaseTableName) { t in
                t.primaryKey("id", .text)
                t.column("title", .text).notNull()
                t.column("folder", .text).notNull().indexed()
                t.column("modifiedAt", .datetime)
                t.column("contentHash", .text).notNull()
                t.column("pinned", .boolean).notNull().defaults(to: false)
                t.column("bookmarked", .boolean).notNull().defaults(to: false)
                t.column("favorite", .boolean).notNull().defaults(to: false)
                t.column("area", .text).indexed()
                t.column("isProject", .boolean).notNull().defaults(to: false)
                t.column("projectStatus", .text)
                t.column("projectStart", .text)
                t.column("projectDue", .text)
            }
            try db.create(table: TaskRecord.databaseTableName) { t in
                t.primaryKey("id", .text)
                t.column("noteId", .text).notNull().indexed()
                    .references(NoteRecord.databaseTableName, onDelete: .cascade)
                t.column("line", .integer).notNull()
                t.column("text", .text).notNull()
                t.column("rawLine", .text).notNull()
                t.column("checked", .boolean).notNull().indexed()
                t.column("dueDate", .text).indexed()
                t.column("startDate", .text)
                t.column("priority", .integer)
                t.column("recurrence", .text)
                t.column("parentId", .text).indexed()
                t.column("blockId", .text)
                t.column("dependsOn", .text)
                t.column("completedDay", .text).indexed()
                t.column("assignee", .text)
                t.column("kind", .text).indexed()
            }
            try db.create(table: TaskLabelRecord.databaseTableName) { t in
                t.column("taskId", .text).notNull().indexed()
                    .references(TaskRecord.databaseTableName, onDelete: .cascade)
                t.column("label", .text).notNull().indexed()
                t.primaryKey(["taskId", "label"])
            }
            try db.create(table: NoteTagRecord.databaseTableName) { t in
                t.column("noteId", .text).notNull().indexed()
                    .references(NoteRecord.databaseTableName, onDelete: .cascade)
                t.column("tag", .text).notNull().indexed()
                t.primaryKey(["noteId", "tag"])
            }
            try db.create(table: OutLinkRecord.databaseTableName) { t in
                t.column("noteId", .text).notNull().indexed()
                    .references(NoteRecord.databaseTableName, onDelete: .cascade)
                t.column("targetTitle", .text).notNull().indexed()
                t.primaryKey(["noteId", "targetTitle"])
            }
            try db.create(table: "noteChunk") { t in
                t.column("noteId", .text).notNull().indexed()
                    .references(NoteRecord.databaseTableName, onDelete: .cascade)
                t.column("chunkIndex", .integer).notNull()
                t.column("text", .text).notNull()
                t.column("embedding", .blob).notNull()
                t.primaryKey(["noteId", "chunkIndex"])
            }
            // Full text over note title + body; body lives only here (the
            // file is the source, this is just the search index).
            try db.create(virtualTable: "noteFTS", using: FTS5()) { t in
                t.column("noteId").notIndexed()
                t.column("title")
                t.column("body")
            }
        }
        return migrator
    }
}

public extension IndexDatabase {
    /// Replace a note's full-text row (delete + insert keyed by noteId).
    func updateFullText(noteId: String, title: String, body: String) throws {
        try queue.write { db in
            try Self.writeFullText(db, noteId: noteId, title: title, body: body)
        }
    }

    /// The FTS row for one note, inside the caller's transaction. NoteIndexer
    /// writes it in the same transaction as the note's content hash: a
    /// separate write could leave a newly locked note's old plaintext body
    /// searchable (and quoted in Search snippets) under the new hash, which
    /// is never re-indexed.
    static func writeFullText(_ db: Database, noteId: String, title: String, body: String) throws {
        try db.execute(sql: "DELETE FROM noteFTS WHERE noteId = ?", arguments: [noteId])
        try db.execute(
            sql: "INSERT INTO noteFTS (noteId, title, body) VALUES (?, ?, ?)",
            arguments: [noteId, title, body]
        )
    }

    /// BM25-ranked note ids matching an FTS5 query string.
    func searchNoteIds(matching query: String, limit: Int = 50) throws -> [String] {
        try queue.read { db in
            try String.fetchAll(
                db,
                sql: """
                SELECT noteId FROM noteFTS WHERE noteFTS MATCH ?
                ORDER BY bm25(noteFTS) LIMIT ?
                """,
                arguments: [query, limit]
            )
        }
    }

    /// All unchecked TOP-LEVEL tasks, ordered for the master list: priority
    /// first (nulls last), then due date (nulls last), then note/line order.
    /// Subtasks surface as their parent's progress, not as separate rows.
    func openTasks() throws -> [TaskRecord] {
        try queue.read { db in
            try TaskRecord
                .filter(Column("checked") == false)
                .filter(Column("parentId") == nil)
                .order(
                    Column("priority").ascNullsLast,
                    Column("dueDate").ascNullsLast,
                    Column("noteId"),
                    Column("line")
                )
                .fetchAll(db)
        }
    }

    /// parent taskId → (done, total) across its direct subtasks.
    func subtaskProgress() throws -> [String: (done: Int, total: Int)] {
        try queue.read { db in
            let rows = try Row.fetchAll(db, sql: """
            SELECT parentId, SUM(checked) AS done, COUNT(*) AS total
            FROM task WHERE parentId IS NOT NULL GROUP BY parentId
            """)
            var progress: [String: (done: Int, total: Int)] = [:]
            for row in rows {
                if let parent: String = row["parentId"] {
                    progress[parent] = (row["done"] ?? 0, row["total"] ?? 0)
                }
            }
            return progress
        }
    }

    /// Notes whose [[wikilinks]] point at this title (linked backlinks).
    func backlinks(toTitle title: String) throws -> [String] {
        try queue.read { db in
            try String.fetchAll(
                db,
                sql: "SELECT DISTINCT noteId FROM outLink WHERE targetTitle = ? COLLATE NOCASE ORDER BY noteId",
                arguments: [title]
            )
        }
    }

    /// Notes mentioning the title as text without linking it — FTS phrase
    /// match minus linked backlinks minus the note itself.
    func unlinkedMentions(ofTitle title: String, excluding noteId: String) throws -> [String] {
        let phrase = "\"" + title.replacingOccurrences(of: "\"", with: "") + "\""
        let mentions = try searchNoteIds(matching: phrase, limit: 25)
        let linked = try Set(backlinks(toTitle: title))
        return mentions.filter { $0 != noteId && !linked.contains($0) }
    }

    /// taskId → its labels, for filter evaluation.
    func labelsByTaskId() throws -> [String: [String]] {
        try queue.read { db in
            let rows = try TaskLabelRecord.fetchAll(db)
            return Dictionary(grouping: rows, by: \.taskId).mapValues { $0.map(\.label) }
        }
    }

    func indexedNoteIds() throws -> [String] {
        try queue.read { db in
            try String.fetchAll(db, sql: "SELECT id FROM note")
        }
    }

    /// Replaces a note's semantic chunks (embeddings as float32 blobs).
    func replaceChunks(noteId: String, chunks: [(text: String, embedding: [Float])]) throws {
        try queue.write { db in
            try db.execute(sql: "DELETE FROM noteChunk WHERE noteId = ?", arguments: [noteId])
            for (index, chunk) in chunks.enumerated() {
                let blob = chunk.embedding.withUnsafeBufferPointer { Data(buffer: $0) }
                try db.execute(
                    sql: "INSERT INTO noteChunk (noteId, chunkIndex, text, embedding) VALUES (?, ?, ?, ?)",
                    arguments: [noteId, index, chunk.text, blob]
                )
            }
        }
    }

    /// Brute-force cosine over all chunks — plenty for a personal vault.
    /// Returns noteIds ranked by their best-matching chunk.
    func semanticSearch(query: [Float], limit: Int = 10) throws -> [(noteId: String, score: Float)] {
        let rows = try queue.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT noteId, embedding FROM noteChunk WHERE noteId NOT IN (SELECT noteId FROM noteFTS WHERE body = '')"
            )
        }
        var best: [String: Float] = [:]
        for row in rows {
            guard let noteId: String = row["noteId"], let blob: Data = row["embedding"] else { continue }
            let vector: [Float] = blob.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            guard vector.count == query.count else { continue }
            let score = Self.cosine(vector, query)
            if score > (best[noteId] ?? -1) {
                best[noteId] = score
            }
        }
        return best.sorted { $0.value > $1.value }.prefix(limit).map { ($0.key, $0.value) }
    }

    /// Like `semanticSearch`, but also returns the chunk that matched — the
    /// MCP server quotes it as the result snippet, so it must not have to
    /// reach into GRDB itself.
    func semanticMatches(query: [Float], limit: Int = 10) throws -> [(noteId: String, score: Float, text: String)] {
        let rows = try queue.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT noteId, text, embedding FROM noteChunk WHERE noteId NOT IN (SELECT noteId FROM noteFTS WHERE body = '')"
            )
        }
        var best: [String: (score: Float, text: String)] = [:]
        for row in rows {
            guard let noteId: String = row["noteId"],
                  let text: String = row["text"],
                  let blob: Data = row["embedding"] else { continue }
            let vector: [Float] = blob.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            guard vector.count == query.count else { continue }
            let score = Self.cosine(vector, query)
            if score > (best[noteId]?.score ?? -1) {
                best[noteId] = (score, text)
            }
        }
        return best.sorted { $0.value.score > $1.value.score }
            .prefix(limit)
            .map { ($0.key, $0.value.score, $0.value.text) }
    }

    /// Every indexed note, title order — the read-only server's cheap
    /// "what's in this vault" answer.
    func allNotes() throws -> [NoteRecord] {
        try queue.read { db in
            try NoteRecord.order(Column("id")).fetchAll(db)
        }
    }

    /// Every task in the vault, file order. Filtering happens in the caller;
    /// a personal vault's task table is small.
    func allTasks(includingCompleted: Bool) throws -> [TaskRecord] {
        try queue.read { db in
            var request = TaskRecord.order(Column("noteId"), Column("line"))
            if !includingCompleted {
                request = request.filter(Column("checked") == false)
            }
            return try request.fetchAll(db)
        }
    }

    static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        var dot: Float = 0, na: Float = 0, nb: Float = 0
        for index in 0 ..< min(a.count, b.count) {
            dot += a[index] * b[index]
            na += a[index] * a[index]
            nb += b[index] * b[index]
        }
        let denominator = (na.squareRoot() * nb.squareRoot())
        return denominator > 0 ? dot / denominator : 0
    }

    /// Wipes every row (schema intact) — the "delete index, re-scan" path.
    func projects() throws -> [NoteRecord] {
        try queue.read { db in
            try NoteRecord.filter(Column("isProject") == true)
                .order(Column("projectDue").ascNullsLast, Column("title"))
                .fetchAll(db)
        }
    }

    /// Checked/total inline todos per note — drives auto-% complete.
    func noteTaskProgress() throws -> [String: (done: Int, total: Int)] {
        try queue.read { db in
            let rows = try Row.fetchAll(db, sql: """
            SELECT noteId, SUM(checked) AS done, COUNT(*) AS total
            FROM task GROUP BY noteId
            """)
            var progress: [String: (done: Int, total: Int)] = [:]
            for row in rows {
                progress[row["noteId"]] = (row["done"] as Int, row["total"] as Int)
            }
            return progress
        }
    }

    /// Every task (open and done, all nesting levels) in one note, in file
    /// order — the project detail view shows the full picture.
    func tasks(inNote noteId: String) throws -> [TaskRecord] {
        try queue.read { db in
            try TaskRecord.filter(Column("noteId") == noteId)
                .order(Column("line"))
                .fetchAll(db)
        }
    }

    /// area → noteIds, for the sidebar's Areas section.
    func areaAssignments() throws -> [String: [String]] {
        try queue.read { db in
            let rows = try Row.fetchAll(
                db, sql: "SELECT id, area FROM note WHERE area IS NOT NULL ORDER BY title"
            )
            var areas: [String: [String]] = [:]
            for row in rows {
                areas[row["area"] as String, default: []].append(row["id"] as String)
            }
            return areas
        }
    }

    func favoriteNoteIds() throws -> [String] {
        try queue.read { db in
            try String.fetchAll(db, sql: "SELECT id FROM note WHERE favorite ORDER BY title")
        }
    }

    /// Completed tasks with a logged day, newest day first (Logbook).
    func completedTasks(limit: Int = 500) throws -> [TaskRecord] {
        try queue.read { db in
            try TaskRecord
                .filter(Column("checked") == true)
                .filter(Column("completedDay") != nil)
                .order(Column("completedDay").desc, Column("noteId"), Column("line"))
                .limit(limit)
                .fetchAll(db)
        }
    }

    /// Every task label with its task count (the To-Do side of tags).
    func taskLabelCounts() throws -> [(label: String, count: Int)] {
        try queue.read { db in
            try Row.fetchAll(db, sql: """
            SELECT label, COUNT(*) AS uses FROM taskLabel GROUP BY label ORDER BY label
            """).map { ($0["label"] as String, $0["uses"] as Int) }
        }
    }

    /// Notes containing at least one task labeled `label`.
    func noteIds(withTaskLabel label: String) throws -> [String] {
        try queue.read { db in
            try String.fetchAll(db, sql: """
            SELECT DISTINCT task.noteId FROM task
            JOIN taskLabel ON taskLabel.taskId = task.id
            WHERE taskLabel.label = ?
            """, arguments: [label])
        }
    }

    /// Every distinct @audience ever used (autocomplete pool).
    func allAssignees() throws -> [String] {
        try queue.read { db in
            try String.fetchAll(
                db, sql: "SELECT DISTINCT assignee FROM task WHERE assignee IS NOT NULL ORDER BY assignee"
            )
        }
    }

    /// Open nested subtasks, for inline display under their parents.
    func openSubtasks() throws -> [TaskRecord] {
        try queue.read { db in
            try TaskRecord
                .filter(Column("checked") == false)
                .filter(Column("parentId") != nil)
                .order(Column("noteId"), Column("line"))
                .fetchAll(db)
        }
    }

    /// Open tasks that matter to the People module: anything with an
    /// assignee OR a kind token. UI groups by person/kind.
    func peopleTasks() throws -> [TaskRecord] {
        try queue.read { db in
            try TaskRecord
                .filter(Column("checked") == false)
                .filter(
                    Column("assignee") != nil
                        || ["discuss", "waiting", "followup"].contains(Column("kind"))
                )
                .order(Column("assignee"), Column("kind"), Column("noteId"), Column("line"))
                .fetchAll(db)
        }
    }

    /// Tasks carrying `label` (the To-Do side of a tag).
    func tasks(withLabel label: String) throws -> [TaskRecord] {
        try queue.read { db in
            try TaskRecord.fetchAll(db, sql: """
            SELECT task.* FROM task
            JOIN taskLabel ON taskLabel.taskId = task.id
            WHERE taskLabel.label = ?
            ORDER BY task.checked, task.noteId, task.line
            """, arguments: [label])
        }
    }

    /// Every wikilink edge in the vault: (source noteId, target TITLE).
    func allOutLinks() throws -> [(from: String, toTitle: String)] {
        try queue.read { db in
            try Row.fetchAll(db, sql: "SELECT noteId, targetTitle FROM outLink").map {
                ($0["noteId"] as String, $0["targetTitle"] as String)
            }
        }
    }

    func pinnedNoteIds() throws -> [String] {
        try queue.read { db in
            try String.fetchAll(db, sql: "SELECT id FROM note WHERE pinned ORDER BY title")
        }
    }

    func bookmarkedNoteIds() throws -> [String] {
        try queue.read { db in
            try String.fetchAll(db, sql: "SELECT id FROM note WHERE bookmarked ORDER BY title")
        }
    }

    /// Every distinct note tag with how many notes carry it. Nested tags
    /// ("project/alpha") count toward themselves only; the UI aggregates
    /// ancestors from the components.
    func tagsWithCounts() throws -> [(tag: String, count: Int)] {
        try queue.read { db in
            try Row.fetchAll(db, sql: """
            SELECT tag, COUNT(DISTINCT noteId) AS notes
            FROM noteTag GROUP BY tag ORDER BY tag
            """).map { ($0["tag"] as String, $0["notes"] as Int) }
        }
    }

    /// Notes carrying `tag` or any nested tag under it ("project" matches
    /// "project" and "project/alpha").
    func noteIds(withTag tag: String) throws -> [String] {
        try queue.read { db in
            try String.fetchAll(db, sql: """
            SELECT DISTINCT noteId FROM noteTag
            WHERE tag = ?1 OR tag LIKE ?1 || '/%'
            ORDER BY noteId
            """, arguments: [tag])
        }
    }

    func wipeAllRows() throws {
        try queue.write { db in
            try db.execute(sql: "DELETE FROM \(TaskLabelRecord.databaseTableName)")
            try db.execute(sql: "DELETE FROM \(NoteTagRecord.databaseTableName)")
            try db.execute(sql: "DELETE FROM \(OutLinkRecord.databaseTableName)")
            try db.execute(sql: "DELETE FROM \(TaskRecord.databaseTableName)")
            try db.execute(sql: "DELETE FROM \(NoteRecord.databaseTableName)")
            try db.execute(sql: "DELETE FROM noteChunk")
            try db.execute(sql: "DELETE FROM noteFTS")
        }
    }
}
