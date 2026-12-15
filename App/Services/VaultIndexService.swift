import AIKit
import ConversionKit
import Foundation
import IndexKit
import MarkdownKit
import Observation
import SecurityKit
import TaskEngine
import VaultKit
import WidgetKit

/// The app-level pipeline: vault files → live derived index → outbound
/// checkbox writes. One instance shared by the To-Do tab (and later search,
/// projects, widgets). The vault is truth; this service only mirrors it.
///
/// Observation design: metadata-query / file-presenter events are TRIGGERS
/// only — every reindex re-enumerates the filesystem, which is authoritative.
/// (Metadata snapshots can be empty or partial — e.g. local vaults, or
/// mid-gathering — and must never drive pruning directly.)
@MainActor
@Observable
final class VaultIndexService {
    /// Posted after every indexing pass; the remote replica service debounces on it.
    static let didSettleNotification = Notification.Name("com.rchaight.notetaker.vaultIndexDidSettle")

    enum State: Equatable {
        case starting
        case ready
        case failed(String)
    }

    /// @AppStorage key gating `_index.md` generation (spec 03 owns the
    /// Settings toggle; this constant is the shared contract). Default true
    /// when the key is absent — see `indexFilesEnabled()`.
    static let indexFilesKey = "claudeIndexFiles"

    var state: State = .starting
    var isLocalFallback = false
    /// Bumped whenever indexed tasks may have changed — views refetch on it.
    var tasksVersion = 0

    private(set) var root: URL?
    let store = VaultFileStore()
    private var database: IndexDatabase?
    private var indexer: NoteIndexer?
    private var observer: MetadataQueryObserver?
    private var presenter: VaultPresenter?
    #if os(macOS)
        private var watcher: DirectoryWatcher?
    #endif
    private var observationTasks: [Task<Void, Never>] = []
    private var knownMTimes: [String: Date] = [:]
    /// Notes whose file is `locked: true`, seen by the last scan that read them. Derived like
    /// `knownMTimes` (rebuilt by the first scan after launch, which reads every file). Rename's
    /// preview lists them as "not checked": the index holds no links for a locked note, so
    /// whether one links to the renamed note can't be known without decrypting it, which the
    /// rename never does.
    private var lockedNoteIds: Set<String> = []
    /// `type: meeting-notes` files (Audio Transcribe) → their frontmatter `date`, seen by the last
    /// scan that read them. Derived exactly like `lockedNoteIds`; `MeetingNotesLinker` reads it so
    /// a pass never has to open every note to find the few recent meetings.
    @ObservationIgnored private(set) var meetingNoteDays: [String: String] = [:]
    /// The same for `type: meeting-brief` files (Audio Transcribe's pre-meeting briefs).
    @ObservationIgnored private(set) var meetingBriefDays: [String: String] = [:]
    private var started = false
    private let embeddings = AppleEmbeddingProvider()
    private var embeddingTasks: [String: Task<Void, Never>] = [:]
    /// Debounced `_index.md` regeneration, rescheduled on every settle.
    private var indexFilesTask: Task<Void, Never>?

    func start() async {
        // Multiple views call start(); only the first proceeds (the state
        // guard alone isn't enough — it doesn't flip until after awaits).
        guard !started else { return }
        started = true
        do {
            let resolved: URL
            if let custom = VaultRegistry.activeCustomRoot() {
                // Custom folder vault: local observers, per-vault index.
                resolved = custom
                isLocalFallback = true
            } else {
                do {
                    resolved = try await UbiquityContainer.documentsURL()
                } catch {
                    let local = try FileManager.default
                        .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                        .appendingPathComponent("LocalVault", isDirectory: true)
                    try FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
                    isLocalFallback = true
                    resolved = local
                }
            }
            root = resolved

            let indexDir = try FileManager.default
                .url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("Index", isDirectory: true)
            try FileManager.default.createDirectory(at: indexDir, withIntermediateDirectories: true)
            let indexName = VaultRegistry.activeId == VaultRegistry.iCloudId
                ? "index.sqlite" : "index-\(VaultRegistry.activeId).sqlite"
            let (db, _) = try IndexDatabase.open(path: indexDir.appendingPathComponent(indexName).path)
            database = db
            indexer = NoteIndexer(database: db)

            await seedClaudeMdIfNeeded(root: resolved)
            await reindexFromDisk()
            state = .ready
            startObservers(root: resolved)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop() {
        observer?.stop()
        presenter?.stop()
        #if os(macOS)
            watcher?.stop()
        #endif
        for task in observationTasks {
            task.cancel()
        }
        indexFilesTask?.cancel()
    }

    private func startObservers(root: URL) {
        if isLocalFallback {
            let presenter = VaultPresenter(root: root)
            self.presenter = presenter
            observationTasks.append(Task { [weak self] in
                for await _ in presenter.changes {
                    await self?.reindexFromDisk()
                }
            })
            #if os(macOS)
                let watcher = DirectoryWatcher(root: root)
                self.watcher = watcher
                observationTasks.append(Task { [weak self] in
                    for await _ in watcher.events {
                        await self?.reindexFromDisk()
                    }
                })
            #endif
        } else {
            let observer = MetadataQueryObserver(root: root)
            self.observer = observer
            observationTasks.append(Task { [weak self] in
                for await _ in observer.snapshots() {
                    await self?.reindexFromDisk()
                }
            })
        }
    }

    /// Files the user (or the share sheet, or another device) dropped into
    /// Imports/Inbox — anything non-markdown there gets converted on scan.
    private var inboxFailures: Set<String> = []

    /// Authoritative incremental sync from the real filesystem: mtime-moved
    /// files get re-read (the indexer's hash check catches touch-without-
    /// change), iCloud placeholders count as present and start downloading,
    /// vanished notes are pruned. Inbox drops get converted.
    private func reindexFromDisk() async {
        guard let indexer, let database, let root else { return }
        var changed = false
        var present = Set<String>()

        for item in VaultEnumerator.snapshot(of: root) where !item.isDirectory {
            let path = item.relativePath
            if path.hasPrefix("Imports/Inbox/"), !path.lowercased().hasSuffix(".md"),
               !path.hasSuffix(".icloud"), !inboxFailures.contains(path) {
                // The import-inbox: convert the drop, then consume it. On
                // failure leave it (a Mac with the Docling server picks it
                // up on a later scan — this IS the iOS→Mac relay).
                switch await importFile(item.url) {
                case .success:
                    try? await store.delete(at: item.url)
                    changed = true
                case .failure:
                    inboxFailures.insert(path) // retry next launch
                }
                continue
            }
            if path.lowercased().hasSuffix(".md") {
                present.insert(path)
                if let modified = item.modificationDate, knownMTimes[path] == modified {
                    continue
                }
                guard let contents = try? await store.readString(at: item.url) else { continue }
                let frontmatter = MarkdownDocument(source: contents).frontmatter
                if frontmatter?.values["locked"] == "true" {
                    lockedNoteIds.insert(path)
                } else {
                    lockedNoteIds.remove(path)
                }
                let meetingType = frontmatter?.string("type")
                let meetingDay = frontmatter?.string("date")
                meetingNoteDays[path] = meetingType == "meeting-notes" ? meetingDay : nil
                meetingBriefDays[path] = meetingType == "meeting-brief" ? meetingDay : nil
                let didChange = (try? indexer.index(
                    noteId: path, contents: contents, modifiedAt: item.modificationDate
                )) ?? false
                if let modified = item.modificationDate {
                    knownMTimes[path] = modified
                }
                if didChange {
                    scheduleEmbedding(noteId: path, contents: contents)
                }
                changed = changed || didChange
            } else if let placeholder = Self.placeholderNoteId(path) {
                // Not-yet-downloaded ".Note.md.icloud": keep any indexed rows
                // and nudge the download along.
                present.insert(placeholder)
                try? store.startDownloading(item.url)
            }
        }

        if let indexed = try? database.indexedNoteIds() {
            for id in indexed where !present.contains(id) {
                try? indexer.remove(noteId: id)
                knownMTimes[id] = nil
                changed = true
            }
        }
        lockedNoteIds.formIntersection(present)
        meetingNoteDays = meetingNoteDays.filter { present.contains($0.key) }
        meetingBriefDays = meetingBriefDays.filter { present.contains($0.key) }
        // Always bump: views key their queries on this counter, and the
        // FIRST scan after launch must refresh them even when no file
        // changed (favorites/pins read the db before it opened otherwise).
        tasksVersion += 1
        publishWidgetSnapshot()
        NotificationCenter.default.post(name: Self.didSettleNotification, object: nil)
        scheduleIndexFileRegeneration()
    }

    /// Today-tasks snapshot for the widget, via the app-group container.
    /// Fails silently when the group isn't provisioned (ad-hoc dev builds).
    private func publishWidgetSnapshot() {
        guard let container = AppGroup.containerURL else { return }
        let open = (try? database?.openTasks()) ?? []
        let buckets = Dictionary(grouping: open) {
            SmartBuckets.bucket(dueDate: $0.dueDate, startDate: $0.startDate)
        }
        let today = buckets[.today] ?? []
        let payload: [String: Any] = [
            "updated": ISO8601DateFormatter().string(from: Date()),
            "todayCount": today.count,
            "overdueCount": (buckets[.overdue] ?? []).count,
            "items": today.prefix(6).map {
                ["id": $0.id, "text": $0.text, "priority": $0.priority as Any]
            },
        ]
        // Encodable via JSONSerialization keeps the widget's Codable shape
        // without sharing a module.
        struct Item: Codable { let id: String; let text: String; let priority: Int? }
        struct Snapshot: Codable {
            let updated: Date
            let todayCount: Int
            let overdueCount: Int
            let items: [Item]
        }
        _ = payload
        let snapshot = Snapshot(
            updated: Date(),
            todayCount: today.count,
            overdueCount: (buckets[.overdue] ?? []).count,
            items: today.prefix(6).map {
                Item(id: $0.id, text: $0.text, priority: $0.priority)
            }
        )
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: container.appendingPathComponent("today-tasks.json"))
            #if canImport(WidgetKit)
                WidgetCenter.shared.reloadTimelines(ofKind: "TodayTasks")
            #endif
        }
    }

    /// True unless the user explicitly turned generation off (Settings,
    /// spec 03) — the key defaults to true, but a raw `UserDefaults` read
    /// (unlike `@AppStorage`) sees `false` for an absent key, so an absent
    /// key must be treated as true here.
    static func indexFilesEnabled() -> Bool {
        (UserDefaults.standard.object(forKey: indexFilesKey) as? Bool) ?? true
    }

    /// Reschedules the debounced `_index.md` regeneration pass — called
    /// after every `reindexFromDisk()` settle. ~2s debounce: a burst of
    /// file changes (import, tag rename across many notes) collapses into
    /// one regeneration instead of one per file.
    private func scheduleIndexFileRegeneration() {
        indexFilesTask?.cancel()
        indexFilesTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await self?.regenerateIndexFiles()
        }
    }

    /// Rebuilds every folder's `_index.md` from the current index + a fresh
    /// read of each note's body (for the summary line and lock detection —
    /// neither is stored in the derived index). Compare-before-write is the
    /// loop breaker: a write here touches the folder, which re-triggers
    /// `reindexFromDisk()`, but `_index.md` itself never enters the index
    /// (VaultFileStore.isIndexFile), so that pass changes nothing and
    /// regenerates byte-identical content — no write, no further trigger.
    private func regenerateIndexFiles() async {
        guard Self.indexFilesEnabled(), let root, let database else { return }
        guard let allNotes = try? database.allNoteRecords() else { return }
        let openTaskCounts = (try? database.openTaskCountsByNoteId()) ?? [:]
        let tagsByNote = (try? database.tagsByNoteId()) ?? [:]

        var notesByFolder: [String: [NoteRecord]] = [:]
        for note in allNotes {
            notesByFolder[note.folder, default: []].append(note)
        }

        // Every folder that must have an _index.md: folders holding notes
        // directly, plus their ancestors (so navigation never dead-ends on
        // an intermediate folder that only has subfolders).
        var folders: Set<String> = []
        for folder in notesByFolder.keys {
            folders.insert(folder)
            var path = ""
            for component in folder.split(separator: "/") {
                path = path.isEmpty ? String(component) : path + "/" + component
                folders.insert(path)
            }
        }

        // Direct child folder NAMES, keyed by parent path.
        var subfoldersByFolder: [String: [String]] = [:]
        for folder in folders where !folder.isEmpty {
            let components = folder.split(separator: "/")
            let name = String(components.last!)
            let parent = components.dropLast().joined(separator: "/")
            subfoldersByFolder[parent, default: []].append(name)
        }

        for folder in folders {
            var entries: [IndexFileRenderer.NoteEntry] = []
            for note in notesByFolder[folder] ?? [] {
                let url = root.appendingPathComponent(note.id)
                let contents = await (try? store.readString(at: url)) ?? ""
                let document = MarkdownDocument(source: contents)
                let locked = document.frontmatter?.values["locked"] == "true"
                entries.append(IndexFileRenderer.NoteEntry(
                    noteId: note.id,
                    title: note.title,
                    modifiedAt: note.modifiedAt,
                    openTaskCount: openTaskCounts[note.id] ?? 0,
                    tags: tagsByNote[note.id] ?? [],
                    isLocked: locked,
                    summary: locked ? nil : IndexFileRenderer.extractSummary(fromBody: document.body)
                ))
            }
            let rendered = IndexFileRenderer.render(
                folderPath: folder, notes: entries, subfolders: subfoldersByFolder[folder] ?? []
            )
            await writeIndexFileIfChanged(rendered, folder: folder, root: root)
        }

        await deleteStaleIndexFiles(keeping: folders, root: root)
    }

    /// `root.appendingPathComponent("_index.md")` for the vault root
    /// (folder == ""), or `<folder>/_index.md` otherwise.
    private func indexFileURL(forFolder folder: String, root: URL) -> URL {
        let folderURL = folder.isEmpty ? root : root.appendingPathComponent(folder, isDirectory: true)
        return folderURL.appendingPathComponent(VaultFileStore.indexFileName)
    }

    private func writeIndexFileIfChanged(_ rendered: String, folder: String, root: URL) async {
        let url = indexFileURL(forFolder: folder, root: root)
        let existing = try? await store.readString(at: url)
        guard existing != rendered else { return }
        try? await store.writeString(rendered, to: url)
    }

    /// Deletes `_index.md` in any directory that no longer belongs in
    /// `liveFolders` — a folder whose notes all moved or were deleted.
    /// Walks real directories (not the note-filtered enumerator) since it
    /// must be able to find the very files that enumeration hides.
    private func deleteStaleIndexFiles(keeping liveFolders: Set<String>, root: URL) async {
        let directories = VaultEnumerator.snapshot(of: root).filter(\.isDirectory).map(\.relativePath)
        for folder in Set(directories).union([""]) where !liveFolders.contains(folder) {
            let url = indexFileURL(forFolder: folder, root: root)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            try? await store.delete(at: url)
        }
    }

    /// Seeds a starter `CLAUDE.md` at the vault root, once. Never
    /// overwrites an existing file — including an undownloaded iCloud
    /// placeholder, which `VaultNaming.isTaken` also catches.
    private func seedClaudeMdIfNeeded(root: URL) async {
        let url = root.appendingPathComponent("CLAUDE.md")
        guard !VaultNaming.isTaken(url) else { return }
        try? await store.writeString(Self.claudeMdSeed, to: url)
    }

    private static let claudeMdSeed = """
    # Notetaker vault

    This is a Notetaker vault: markdown notes with inline todos, stored as
    plain `.md` files. The files ARE the data — the app derives a search
    index from them, but the files are always the source of truth.

    Read `_index.md` in a folder before opening its notes; the root
    `_index.md` maps the whole vault.

    ## Task syntax

    Inline todos use one grammar everywhere:

    ```
    - [ ] text >due !p1 #tag @person ?kind &every … ^id blockedby:^id ✅date
    ```

    | token | meaning |
    |---|---|
    | `>date` | due date |
    | `!p1`…`!p4` | priority, 1 highest |
    | `#tag` | label |
    | `@person` | assignee / audience |
    | `?kind` | `discuss`, `waiting`, `next`, `someday`, or `followup` |
    | `&every …` / `&after …` | recurrence rule |
    | `^id`, `blockedby:^id` | block id + dependency reference |
    | `✅yyyy-mm-dd` | completed day |

    ## Conventions

    - Daily notes: `Daily/yyyy-MM-dd.md`.
    - Meeting notes: `Meetings/<Name>.md`.
    - `Inbox.md` at the root — quick-add lands here.
    - Projects are notes with `project: true` in frontmatter.

    ## Working with this vault

    Prefer the `notetaker` MCP tools (search, tasks) when available; fall
    back to reading files directly when they aren't. Never edit `_index.md`
    — it's auto-generated and any changes are overwritten. Locked notes are
    marked 🔒 in `_index.md` listings; they are private — do not attempt to
    read them.
    """

    /// ".Note.md.icloud" (possibly nested in folders) → "Note.md".
    static func placeholderNoteId(_ relativePath: String) -> String? {
        guard relativePath.hasSuffix(".icloud") else { return nil }
        var components = relativePath.split(separator: "/").map(String.init)
        guard var name = components.popLast(), name.hasPrefix(".") else { return nil }
        name = String(name.dropFirst().dropLast(".icloud".count))
        guard name.lowercased().hasSuffix(".md") else { return nil }
        return (components + [name]).joined(separator: "/")
    }

    func openTasks() -> [TaskRecord] {
        guard let database else { return [] }
        return (try? database.openTasks()) ?? []
    }

    func taskLabels() -> [String: [String]] {
        guard let database else { return [:] }
        return (try? database.labelsByTaskId()) ?? [:]
    }

    func subtaskProgress() -> [String: (done: Int, total: Int)] {
        guard let database else { return [:] }
        return (try? database.subtaskProgress()) ?? [:]
    }

    struct ImportError: Error {
        let message: String
    }

    /// Imports an external document: route to the best tier (on-device
    /// native → local File-Parser engine → docling-serve) → write to
    /// Imports/<name>.md with provenance frontmatter → index.
    func importFile(_ url: URL) async -> Result<String, ImportError> {
        guard let root, let indexer else { return .failure(ImportError(message: "vault not ready")) }
        let serverURL = UserDefaults.standard.string(forKey: "doclingServeURL")
            .flatMap(ServerURL.normalize)
        let router = ConversionRouter(doclingServeURL: serverURL)
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        let result: ConversionResult
        do {
            result = try await router.convert(url)
        } catch let ConversionError.failed(message) {
            return .failure(ImportError(message: message))
        } catch let ConversionError.unsupportedType(ext) {
            return .failure(ImportError(message: "no converter for .\(ext)"))
        } catch {
            return .failure(ImportError(message: "conversion failed: \(error)"))
        }

        let importsDir = root.appendingPathComponent("Imports", isDirectory: true)
        var candidate = "Imports/\(result.suggestedName).md"
        var counter = 2
        while FileManager.default.fileExists(atPath: root.appendingPathComponent(candidate).path) {
            candidate = "Imports/\(result.suggestedName) \(counter).md"
            counter += 1
        }
        _ = importsDir // directory created by coordinated write below

        let stamp = ISO8601DateFormatter().string(from: Date())
        let contents = """
        ---
        imported-from: \(url.lastPathComponent)
        converted-by: \(result.provenance)
        imported: \(stamp)
        ---

        """ + result.markdown

        do {
            let destination = root.appendingPathComponent(candidate)
            try await store.writeString(contents, to: destination)
            try indexer.index(noteId: candidate, contents: contents, modifiedAt: nil)
            tasksVersion += 1
            return .success(candidate)
        } catch {
            return .failure(ImportError(message: "write failed: \(error.localizedDescription)"))
        }
    }

    /// Quick Add: one parsed line appended to Inbox.md at the vault root.
    @discardableResult
    func quickAdd(_ input: String) async -> Bool {
        guard let root, let indexer else { return false }
        guard let line = await Self.quickAddLine(for: input) else { return false }
        let inbox = root.appendingPathComponent("Inbox.md")
        let existing = await (try? store.readString(at: inbox)) ?? "# Inbox\n"
        let updated = (existing.hasSuffix("\n") ? existing : existing + "\n")
            + line + "\n"
        do {
            try await store.writeString(updated, to: inbox)
            try indexer.index(noteId: "Inbox.md", contents: updated, modifiedAt: nil)
            knownMTimes["Inbox.md"] = nil
            tasksVersion += 1
            onNoteMutated?("Inbox.md")
            return true
        } catch {
            return false
        }
    }

    /// Natural-language parse for Quick Add: on-device Apple Intelligence
    /// first (guided generation understands "report every monday 10am"),
    /// falling back to the deterministic token parser. Inputs that already
    /// carry ANY grammar token (`> ~ ! & ^ blockedby: @ ? ✅`) skip the model —
    /// the token parser is exact, free, and keeps every token; the model's
    /// output can only express text/due/priority/labels, so it only ever sees
    /// token-free input and cannot drop anything.
    static func quickAddLine(for input: String) async -> String? {
        if !QuickAddParser.hasExplicitTokens(input) {
            var providers: [any AIProvider] = []
            #if canImport(FoundationModels)
                providers.append(FoundationModelsProvider())
            #endif
            let router = AIRouter(providers: providers)
            if let task = try? await router.parseTask(input) {
                let line = task.markdownLine
                if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                    return line
                }
            }
        }
        return QuickAddParser.parse(input)?.markdownLine
    }

    /// Off the hot path: chunk + embed a changed note and store vectors.
    private func scheduleEmbedding(noteId: String, contents: String) {
        embeddingTasks[noteId]?.cancel()
        embeddingTasks[noteId] = Task { [weak self] in
            guard let self, await embeddings.isAvailable(), let database else { return }
            let document = MarkdownDocument(source: contents)
            // Same rule as NoteIndexer: a locked note's content is ciphertext, never embed it.
            guard document.frontmatter?.values["locked"] != "true" else { return }
            let body = document.body
            let chunks = EmbeddingChunker.chunks(from: body)
            guard !chunks.isEmpty, !Task.isCancelled else { return }
            guard let vectors = try? await embeddings.embed(chunks), !Task.isCancelled else { return }
            try? database.replaceChunks(
                noteId: noteId,
                chunks: Array(zip(chunks, vectors).map { ($0, $1) })
            )
        }
    }

    /// Reschedule: rewrite the source line's >due (and optionally ~start)
    /// tokens — same locate→rewrite→coordinated-write→reindex shape as
    /// toggle, with the same drift protection.
    func reschedule(
        _ task: TaskRecord, due: String?, start: String?? = nil
    ) async {
        guard let root, let indexer else { return }
        await beforeNoteMutation?(task.noteId)
        let url = root.appendingPathComponent(task.noteId)
        guard let contents = try? await store.readString(at: url),
              let line = TaskLineToggler.locate(
                  contents: contents, anchorLine: task.line, expectedRawLine: task.rawLine
              )
        else {
            try? await indexer.index(
                noteId: task.noteId,
                contents: (try? store.readString(at: url)) ?? "",
                modifiedAt: nil
            )
            tasksVersion += 1
            return
        }
        var rewritten = TaskLineRewriter.settingDueDate(task.rawLine, to: due)
        if case let .some(newStart) = start {
            rewritten = TaskLineRewriter.settingStartDate(rewritten, to: newStart)
        }
        guard rewritten != task.rawLine else { return }
        let updated = TaskLineToggler.replacingLine(contents, at: line, with: rewritten)
        try? await store.writeString(updated, to: url)
        try? indexer.index(noteId: task.noteId, contents: updated, modifiedAt: nil)
        knownMTimes[task.noteId] = nil
        tasksVersion += 1
        onNoteMutated?(task.noteId)
    }

    /// Generic single-line rewrite with the full outbound-write discipline. Returns false when
    /// nothing could be written (the line drifted since `task` was read, or the write failed);
    /// true when the line was rewritten or the transform left it unchanged.
    @discardableResult
    func rewriteTaskLine(_ task: TaskRecord, transform: (String) -> String) async -> Bool {
        guard let root, let indexer else { return false }
        await beforeNoteMutation?(task.noteId)
        let url = root.appendingPathComponent(task.noteId)
        guard let contents = try? await store.readString(at: url),
              let line = TaskLineToggler.locate(
                  contents: contents, anchorLine: task.line, expectedRawLine: task.rawLine
              )
        else { return false }
        let rewritten = transform(task.rawLine)
        guard rewritten != task.rawLine else { return true }
        let updated = TaskLineToggler.replacingLine(contents, at: line, with: rewritten)
        do {
            try await store.writeString(updated, to: url)
        } catch {
            return false
        }
        try? indexer.index(noteId: task.noteId, contents: updated, modifiedAt: nil)
        knownMTimes[task.noteId] = nil
        tasksVersion += 1
        onNoteMutated?(task.noteId)
        return true
    }

    func setPriority(_ task: TaskRecord, priority: Int?) async {
        await rewriteTaskLine(task) { TaskLineRewriter.settingPriority($0, to: priority) }
    }

    func addLabel(_ task: TaskRecord, label: String) async {
        await rewriteTaskLine(task) { TaskLineRewriter.addingLabel($0, label: label) }
    }

    /// Deletes the task's source line and the lines nested under it. Drift-protected like
    /// every outbound write: wrong anchor → reindex instead of destroying an unrelated line.
    /// Returns a receipt for `restoreDeletedTask`, or nil when nothing was removed.
    @discardableResult
    func deleteTask(_ task: TaskRecord) async -> DeletedTask? {
        guard let root, let indexer else { return nil }
        await beforeNoteMutation?(task.noteId)
        let url = root.appendingPathComponent(task.noteId)
        guard let contents = try? await store.readString(at: url) else { return nil }
        guard let line = TaskLineToggler.locate(
            contents: contents, anchorLine: task.line, expectedRawLine: task.rawLine
        ), let result = TaskLineRemoval.removing(contents, at: line) else {
            try? indexer.index(noteId: task.noteId, contents: contents, modifiedAt: nil)
            tasksVersion += 1
            return nil
        }
        do {
            try await store.writeString(result.contents, to: url)
        } catch {
            return nil
        }
        try? indexer.index(noteId: task.noteId, contents: result.contents, modifiedAt: nil)
        knownMTimes[task.noteId] = nil
        tasksVersion += 1
        onNoteMutated?(task.noteId)
        return DeletedTask(noteId: task.noteId, title: task.text, removed: result.removed)
    }

    /// Undo for `deleteTask`: writes the removed lines back into the note (same discipline as
    /// every outbound write). The file is read fresh, so edits made since the delete are kept.
    func restoreDeletedTask(_ deleted: DeletedTask) async -> TaskRestoreResult {
        guard let root, let indexer else { return .failed }
        await beforeNoteMutation?(deleted.noteId)
        let url = root.appendingPathComponent(deleted.noteId)
        guard let contents = try? await store.readString(at: url),
              !ExportPolicy.looksLocked(contents) else { return .failed }
        let result = TaskLineRemoval.restoring(contents, removed: deleted.removed)
        do {
            try await store.writeString(result.contents, to: url)
        } catch {
            return .failed
        }
        try? indexer.index(noteId: deleted.noteId, contents: result.contents, modifiedAt: nil)
        knownMTimes[deleted.noteId] = nil
        tasksVersion += 1
        onNoteMutated?(deleted.noteId)
        return .restored(result.placement)
    }

    /// "Blocked by": gives `target` a ^block-id when needed and appends
    /// blockedby:^id to `dependent`. Both lines live in the same note; one
    /// read→rewrite→write pass keeps it atomic.
    /// Returns the dependent's new raw line when the note was written (so a caller holding the
    /// dependent can find it again), nil when nothing was written.
    @discardableResult
    func addDependency(dependent: TaskRecord, target: TaskRecord) async -> String? {
        guard let root, let indexer, dependent.noteId == target.noteId,
              dependent.id != target.id else { return nil }
        await beforeNoteMutation?(dependent.noteId)
        let url = root.appendingPathComponent(dependent.noteId)
        guard var contents = try? await store.readString(at: url),
              let targetLine = TaskLineToggler.locate(
                  contents: contents, anchorLine: target.line, expectedRawLine: target.rawLine
              )
        else { return nil }
        let (newTargetLine, blockId) = TaskLineRewriter.ensuringBlockId(target.rawLine)
        if newTargetLine != target.rawLine {
            contents = TaskLineToggler.replacingLine(contents, at: targetLine, with: newTargetLine)
        }
        guard let dependentLine = TaskLineToggler.locate(
            contents: contents, anchorLine: dependent.line, expectedRawLine: dependent.rawLine
        ) else { return nil }
        let newDependentLine = TaskLineRewriter.addingDependency(dependent.rawLine, on: blockId)
        guard newDependentLine != dependent.rawLine || newTargetLine != target.rawLine
        else { return nil }
        contents = TaskLineToggler.replacingLine(contents, at: dependentLine, with: newDependentLine)
        try? await store.writeString(contents, to: url)
        try? indexer.index(noteId: dependent.noteId, contents: contents, modifiedAt: nil)
        knownMTimes[dependent.noteId] = nil
        tasksVersion += 1
        onNoteMutated?(dependent.noteId)
        return newDependentLine
    }

    /// Creates a project note (frontmatter-marked) at the vault root and
    /// returns its noteId.
    func createProject(named name: String) async -> String? {
        guard let root, let indexer else { return nil }
        let base = name.trimmingCharacters(in: .whitespaces)
        let title = base.isEmpty ? "New Project" : base
        let fileName = VaultNaming.uniqueFileName(base: title, ext: "md", in: root)
        let contents = """
        ---
        project: true
        status: active
        ---
        # \(title)

        - [ ] first task

        """
        let url = root.appendingPathComponent(fileName)
        do {
            try await store.writeString(contents, to: url)
            try indexer.index(noteId: fileName, contents: contents, modifiedAt: nil)
            knownMTimes[fileName] = nil
            tasksVersion += 1
            onNoteMutated?(fileName)
            return fileName
        } catch {
            return nil
        }
    }

    /// Whether a note currently carries the project flag.
    func isProject(_ noteId: String) -> Bool {
        projects().contains { $0.id == noteId }
    }

    /// Guarantees the task line carries a durable ^id (the CloudKit link
    /// key) and returns it. Existing ids are reused; assignment is lazy —
    /// only tasks with extended data ever gain one.
    func ensureStableId(_ task: TaskRecord) async -> String? {
        if let existing = task.blockId {
            return existing
        }
        // Slug from the text plus entropy: ids must survive text edits AND
        // never collide within the note.
        let suffix = String(UUID().uuidString.prefix(4)).lowercased()
        let (_, id) = TaskLineRewriter.ensuringBlockId(
            task.rawLine, preferred: "t-" + suffix
        )
        guard await rewriteTaskLine(task, transform: { line in
            TaskLineRewriter.ensuringBlockId(line, preferred: "t-" + suffix).line
        }) else { return nil }
        return id
    }

    /// Moves a task's line into another note (assign to project). The raw
    /// line moves verbatim — tokens, ^id, and therefore CloudKit extras all
    /// follow. Drift-protected on the source side.
    func moveTask(_ task: TaskRecord, toNote destinationId: String) async -> Bool {
        guard let root, let indexer, task.noteId != destinationId else { return false }
        await beforeNoteMutation?(task.noteId)
        let sourceURL = root.appendingPathComponent(task.noteId)
        let destinationURL = root.appendingPathComponent(destinationId)
        guard let source = try? await store.readString(at: sourceURL),
              let line = TaskLineToggler.locate(
                  contents: source, anchorLine: task.line, expectedRawLine: task.rawLine
              ),
              let destination = try? await store.readString(at: destinationURL)
        else { return false }
        // Destination first: if it fails, the task is still in its source.
        let movedLine = task.rawLine.hasSuffix("\r")
            ? String(task.rawLine.dropLast()) : task.rawLine
        let appended = (destination.hasSuffix("\n") ? destination : destination + "\n")
            + movedLine + "\n"
        do {
            try await store.writeString(appended, to: destinationURL)
            let trimmed = TaskLineToggler.removingLine(source, at: line)
            try await store.writeString(trimmed, to: sourceURL)
            try indexer.index(noteId: destinationId, contents: appended, modifiedAt: nil)
            try indexer.index(noteId: task.noteId, contents: trimmed, modifiedAt: nil)
            knownMTimes[task.noteId] = nil
            knownMTimes[destinationId] = nil
            tasksVersion += 1
            onNoteMutated?(task.noteId)
            onNoteMutated?(destinationId)
            return true
        } catch {
            return false
        }
    }

    /// Appends a task line to a note (project detail's add-task field).
    /// Input goes through the ONE quick-add grammar.
    func addTask(to noteId: String, input: String) async -> Bool {
        guard let root, let indexer,
              let line = await Self.quickAddLine(for: input) else { return false }
        await beforeNoteMutation?(noteId)
        let url = root.appendingPathComponent(noteId)
        guard let contents = try? await store.readString(at: url) else { return false }
        let updated = (contents.hasSuffix("\n") ? contents : contents + "\n") + line + "\n"
        do {
            try await store.writeString(updated, to: url)
            try indexer.index(noteId: noteId, contents: updated, modifiedAt: nil)
            knownMTimes[noteId] = nil
            tasksVersion += 1
            onNoteMutated?(noteId)
            return true
        } catch {
            return false
        }
    }

    /// Checkbox children of a task (nested `- [ ]` lines — the index
    /// already links them via parentId).
    func subtasks(of task: TaskRecord) -> [TaskRecord] {
        tasks(inNote: task.noteId).filter { $0.parentId == task.id }
    }

    /// Plain `- ` bullets nested under the task's line: file-owned notes
    /// that display with the task's description (user convention).
    func nestedBullets(for task: TaskRecord) async -> [String] {
        guard let root else { return [] }
        let url = root.appendingPathComponent(task.noteId)
        guard let contents = try? await store.readString(at: url),
              let index = TaskLineToggler.locate(
                  contents: contents, anchorLine: task.line, expectedRawLine: task.rawLine
              ) else { return [] }
        let lines = splitLines(contents)
        let parentIndent = task.rawLine.prefix { $0 == " " || $0 == "\t" }.count
        var bullets: [String] = []
        var cursor = index + 1
        while cursor < lines.count {
            let line = strippingCarriageReturn(lines[cursor])
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                cursor += 1
                continue
            }
            let indent = line.prefix { $0 == " " || $0 == "\t" }.count
            guard indent > parentIndent else { break }
            if trimmed.hasPrefix("- "), !trimmed.hasPrefix("- [") {
                bullets.append(String(trimmed.dropFirst(2)))
            }
            cursor += 1
        }
        return bullets
    }

    /// Appends a subtask line at the end of the parent's nested block.
    func addSubtask(to task: TaskRecord, text: String) async {
        guard let root, let indexer,
              !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        await beforeNoteMutation?(task.noteId)
        let url = root.appendingPathComponent(task.noteId)
        guard let contents = try? await store.readString(at: url),
              let index = TaskLineToggler.locate(
                  contents: contents, anchorLine: task.line, expectedRawLine: task.rawLine
              ) else { return }
        var lines = splitLines(contents)
        let parentIndent = String(task.rawLine.prefix { $0 == " " || $0 == "\t" })
        var insertAt = index + 1
        while insertAt < lines.count {
            let stripped = strippingCarriageReturn(lines[insertAt])
            let trimmed = stripped.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                break
            }
            let indent = stripped.prefix { $0 == " " || $0 == "\t" }.count
            if indent <= parentIndent.count {
                break
            }
            insertAt += 1
        }
        lines.insert(parentIndent + "  - [ ] " + text, at: insertAt)
        let updated = lines.joined(separator: "\n")
        try? await store.writeString(updated, to: url)
        try? indexer.index(noteId: task.noteId, contents: updated, modifiedAt: nil)
        knownMTimes[task.noteId] = nil
        tasksVersion += 1
        onNoteMutated?(task.noteId)
    }

    /// Manual full rescan (Vault tab toolbar).
    func rescan() async {
        await reindexFromDisk()
    }

    var vaultRootURL: URL? {
        root
    }

    func projects() -> [NoteRecord] {
        (try? database?.projects()) ?? []
    }

    func noteTaskProgress() -> [String: (done: Int, total: Int)] {
        (try? database?.noteTaskProgress()) ?? [:]
    }

    func tasks(inNote noteId: String) -> [TaskRecord] {
        (try? database?.tasks(inNote: noteId)) ?? []
    }

    func areaAssignments() -> [String: [String]] {
        (try? database?.areaAssignments()) ?? [:]
    }

    func favoriteNoteIds() -> [String] {
        (try? database?.favoriteNoteIds()) ?? []
    }

    func completedTasks() -> [TaskRecord] {
        (try? database?.completedTasks()) ?? []
    }

    func pinnedNoteIds() -> [String] {
        (try? database?.pinnedNoteIds()) ?? []
    }

    func bookmarkedNoteIds() -> [String] {
        (try? database?.bookmarkedNoteIds()) ?? []
    }

    /// Reads one frontmatter value from the note file.
    func frontmatterValue(_ noteId: String, key: String) async -> String? {
        guard let root else { return nil }
        let url = root.appendingPathComponent(noteId)
        guard let contents = try? await store.readString(at: url) else { return nil }
        return MarkdownDocument(source: contents).frontmatter?.values[key]
    }

    /// Writes one frontmatter string value (nil removes the key).
    func setFrontmatterValue(_ noteId: String, key: String, value: String?) async {
        guard let root, let indexer else { return }
        await beforeNoteMutation?(noteId)
        let url = root.appendingPathComponent(noteId)
        guard let contents = try? await store.readString(at: url) else { return }
        let document = MarkdownDocument(source: contents)
        let frontmatter = (document.frontmatter ?? Frontmatter(values: [:]))
            .updating(key: key, value: value)
        let updated = MarkdownDocument(frontmatter: frontmatter, body: document.body).render()
        guard updated != contents else { return }
        try? await store.writeString(updated, to: url)
        try? indexer.index(noteId: noteId, contents: updated, modifiedAt: nil)
        knownMTimes[noteId] = nil
        tasksVersion += 1
        onNoteMutated?(noteId)
    }

    /// Flags live in the note's frontmatter (files are truth; they sync).
    func setNoteFlag(_ noteId: String, key: String, value: Bool) async {
        guard let root, let indexer else { return }
        await beforeNoteMutation?(noteId)
        let url = root.appendingPathComponent(noteId)
        guard let contents = try? await store.readString(at: url) else { return }
        let document = MarkdownDocument(source: contents)
        let frontmatter = (document.frontmatter ?? Frontmatter(values: [:]))
            .updating(key: key, value: value ? "true" : nil)
        let updated = MarkdownDocument(frontmatter: frontmatter, body: document.body).render()
        guard updated != contents else { return }
        try? await store.writeString(updated, to: url)
        try? indexer.index(noteId: noteId, contents: updated, modifiedAt: nil)
        knownMTimes[noteId] = nil
        tasksVersion += 1
        onNoteMutated?(noteId)
    }

    /// Renames #from → #to in every note carrying the EXACT tag (nested
    /// children like #from/x are untouched — the boundary guard excludes
    /// them). Merge = rename onto an existing tag.
    func renameTag(from: String, to: String) async {
        guard let root, let indexer, let database, from != to, !to.isEmpty else { return }
        let pattern = "(?<=^|\\s)#" + NSRegularExpression.escapedPattern(for: from) + "(?![\\w/-])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        _ = database
        let ids = notesTouchingTag(from)
        let replacement = "#" + NSRegularExpression.escapedTemplate(for: to)
        for id in ids {
            await beforeNoteMutation?(id)
            let url = root.appendingPathComponent(id)
            guard let contents = try? await store.readString(at: url) else { continue }
            let range = NSRange(location: 0, length: (contents as NSString).length)
            let updated = regex.stringByReplacingMatches(
                in: contents, range: range, withTemplate: replacement
            )
            guard updated != contents else { continue }
            try? await store.writeString(updated, to: url)
            try? indexer.index(noteId: id, contents: updated, modifiedAt: nil)
            knownMTimes[id] = nil
            onNoteMutated?(id)
        }
        tasksVersion += 1
    }

    /// Strips #tag (exact) from every note carrying it.
    func deleteTag(_ tag: String) async {
        guard let root, let indexer, let database else { return }
        let pattern = " ?#" + NSRegularExpression.escapedPattern(for: tag) + "(?![\\w/-])"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return }
        _ = database
        let ids = notesTouchingTag(tag)
        for id in ids {
            await beforeNoteMutation?(id)
            let url = root.appendingPathComponent(id)
            guard let contents = try? await store.readString(at: url) else { continue }
            let range = NSRange(location: 0, length: (contents as NSString).length)
            let updated = regex.stringByReplacingMatches(in: contents, range: range, withTemplate: "")
            guard updated != contents else { continue }
            try? await store.writeString(updated, to: url)
            try? indexer.index(noteId: id, contents: updated, modifiedAt: nil)
            knownMTimes[id] = nil
            onNoteMutated?(id)
        }
        tasksVersion += 1
    }

    // MARK: - Rename: inbound [[wikilink]] rewrite (spec ux-phase2/05)

    /// Dry run of `rewriteInboundLinks`: reads each candidate, never writes. `renamedId` is the
    /// note's id BEFORE the rename and `notes` the listing it resolves against (also before), so
    /// a link to a different note that happens to share the title is not counted.
    /// Locked notes are listed as skipped whether or not they link here: their links are not
    /// indexed and their bodies are never decrypted to look.
    func previewInboundLinks(
        toTitle old: String, renamedTo new: String, renamedId: String,
        among notes: [(id: String, title: String)], skipping: Set<String>
    ) async -> [LinkRewriteRow] {
        guard let root else { return [] }
        var rows: [LinkRewriteRow] = []
        let candidates = inboundCandidates(toTitle: old, skipping: skipping, only: nil)
        for id in candidates {
            let url = root.appendingPathComponent(id)
            guard let contents = try? await store.readString(at: url) else { continue }
            rows.append(inspectCandidate(
                id: id, url: url, contents: contents, old: old, new: new, renamedId: renamedId, notes: notes
            ).row)
        }
        let listed = Set(rows.map(\.id))
        for id in lockedNoteIds.sorted() where !listed.contains(id) && !skipping.contains(id)
            && !VaultPath.isInsideHiddenFolder(id) {
            rows.append(LinkRewriteRow(id: id, title: Self.title(ofNoteId: id), count: 0, skipped: .locked))
        }
        return rows
    }

    /// Rewrites `[[old…]]` → `[[new…]]` in every other note that links to the renamed note, one
    /// coordinated write per note (spec 05). Index-nominated, file-decided: the index only names
    /// candidates; each file is re-read and rewritten from what it says now. Locked and
    /// conflicted notes are skipped; a note that fails is listed in `failed` and the pass goes on
    /// with the next one. `only` restricts the pass to those ids (Try Again).
    func rewriteInboundLinks(
        oldTitle old: String, newTitle new: String, renamedId: String,
        among notes: [(id: String, title: String)], skipping: Set<String>, only: Set<String>? = nil
    ) async -> LinkRewriteReport {
        var report = LinkRewriteReport(updated: [], skipped: [], failed: [])
        // Catch the index up first, so a link saved moments ago is a candidate too.
        await reindexFromDisk()
        guard let root, let indexer else { return report }
        for id in inboundCandidates(toTitle: old, skipping: skipping, only: only) {
            await beforeNoteMutation?(id)
            let url = root.appendingPathComponent(id)
            do {
                let contents = try await store.readString(at: url)
                let inspected = inspectCandidate(
                    id: id, url: url, contents: contents, old: old, new: new, renamedId: renamedId, notes: notes
                )
                guard inspected.row.skipped == nil, let updated = inspected.updated else {
                    report.skipped.append(inspected.row)
                    continue
                }
                try await store.writeString(updated, to: url)
                try? indexer.index(noteId: id, contents: updated, modifiedAt: nil)
                knownMTimes[id] = nil
                onNoteMutated?(id)
                report.updated.append(inspected.row)
            } catch {
                report.failed.append(LinkRewriteFailure(
                    id: id, title: Self.title(ofNoteId: id), reason: error.localizedDescription
                ))
            }
        }
        tasksVersion += 1
        return report
    }

    /// Index-nominated candidates: notes with an outlink to `old`, never a hidden-folder note
    /// (`.trash/` is never indexed; the check is belt and braces).
    private func inboundCandidates(toTitle old: String, skipping: Set<String>, only: Set<String>?) -> [String] {
        backlinks(toTitle: old)
            .filter { !skipping.contains($0) && !VaultPath.isInsideHiddenFolder($0) }
            .filter { only?.contains($0) ?? true }
            .sorted()
    }

    /// One candidate's verdict and, when it is to be written, its new text.
    private func inspectCandidate(
        id: String, url: URL, contents: String, old: String, new: String, renamedId: String,
        notes: [(id: String, title: String)]
    ) -> (row: LinkRewriteRow, updated: String?) {
        let title = Self.title(ofNoteId: id)
        // Locked: the body is ciphertext. Never parsed as prose, never written.
        if MarkdownDocument(source: contents).frontmatter?.values["locked"] == "true" {
            return (LinkRewriteRow(id: id, title: title, count: 0, skipped: .locked), nil)
        }
        if !VaultConflictCenter().unresolvedVersions(for: url).isEmpty {
            return (LinkRewriteRow(id: id, title: title, count: 0, skipped: .conflicted), nil)
        }
        let result = WikilinkRenameRewrite.rewrite(
            contents, sourceId: id, renamingTitle: old, to: new, renamedId: renamedId, among: notes
        )
        guard result.count > 0 else {
            // A stale index row, or links that already read `new`: nothing to write.
            return (LinkRewriteRow(id: id, title: title, count: 0, skipped: .noLinksFound), nil)
        }
        return (LinkRewriteRow(id: id, title: title, count: result.count, skipped: nil), result.text)
    }

    nonisolated static func title(ofNoteId id: String) -> String {
        URL(fileURLWithPath: id).deletingPathExtension().lastPathComponent
    }

    /// Merge suggestions: heuristics always; Ollama's semantic layer when
    /// configured (validated — never trusted to name real tags). Hard
    /// timeouts: a slow homelab must never hang the wand (user-reported
    /// endless "thinking").
    func suggestTagMerges() async -> [TagMerge] {
        let tags = allTagCounts()
        guard !tags.isEmpty else { return [] }
        if let provider = await reachableOllama(),
           let merges = await Self.withTimeout(30, {
               try await provider.suggestTagMerges(tags: tags)
           }) {
            return merges
        }
        return TagCuration.heuristicMerges(tags: tags)
    }

    /// The configured Ollama provider iff it answers within 5s.
    private func reachableOllama() async -> OllamaProvider? {
        guard let urlString = KeychainStore.read(account: "ollamaURL"),
              let url = ServerURL.normalize(urlString) else { return nil }
        let model = UserDefaults.standard.string(forKey: "ollamaModel") ?? "qwen3"
        let provider = OllamaProvider(baseURL: url, model: model.isEmpty ? "qwen3" : model)
        let available = await Self.withTimeout(5) { await provider.isAvailable() } ?? false
        return available ? provider : nil
    }

    static func withTimeout<T: Sendable>(
        _ seconds: Double, _ operation: @escaping @Sendable () async throws -> T
    ) async -> T? {
        await withTaskGroup(of: T?.self) { group in
            group.addTask { try? await operation() }
            group.addTask {
                try? await Task.sleep(for: .seconds(seconds))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }

    /// Appends a dated 1:1 entry to People/<Name>.md — meeting history
    /// lives in the vault (searchable, synced), never only in CloudKit.
    func appendMeetingLog(person: String, covered: [String]) async {
        guard let root, let indexer else { return }
        let folder = root.appendingPathComponent("Meetings", isDirectory: true)
        try? await store.createFolder(at: folder)
        let noteId = "Meetings/\(person).md"
        let url = root.appendingPathComponent("Meetings").appendingPathComponent(person + ".md")
        let existing = await (try? store.readString(at: url)) ?? "# \(person)\n"
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        var entry = "\n## Meeting — \(formatter.string(from: Date()))\n\n"
        for item in covered {
            entry += "- \(item)\n"
        }
        let updated = (existing.hasSuffix("\n") ? existing : existing + "\n") + entry
        try? await store.writeString(updated, to: url)
        try? indexer.index(noteId: noteId, contents: updated, modifiedAt: nil)
        knownMTimes[noteId] = nil
        tasksVersion += 1
        onNoteMutated?(noteId)
    }

    func allAssignees() -> [String] {
        (try? database?.allAssignees()) ?? []
    }

    func openSubtasksByParent() -> [String: [TaskRecord]] {
        Dictionary(grouping: (try? database?.openSubtasks()) ?? []) { $0.parentId ?? "" }
    }

    /// Daily-note planning sections. Plain bullets ON PURPOSE — checkbox
    /// lines here would index as duplicate tasks.
    func dailySections() -> (week: String, continuous: String, horizon: String) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let today = formatter.string(from: Date())
        let weekEnd = formatter.string(
            from: Calendar.current.date(byAdding: .day, value: 7, to: Date()) ?? Date()
        )
        let open = openTasks()

        func bullet(_ task: TaskRecord, suffix: String = "") -> String {
            let note = URL(fileURLWithPath: task.noteId)
                .deletingPathExtension().lastPathComponent
            return "- \(task.text)\(suffix) · \(note)"
        }

        let week = open
            .filter { task in
                guard let due = task.dueDate else { return false }
                return due <= weekEnd && task.kind != "someday"
            }
            .sorted { ($0.dueDate ?? "") < ($1.dueDate ?? "") }
            .map { task in
                let due = task.dueDate ?? ""
                let marker = due < today ? " (overdue \(due))" : " (due \(due))"
                return bullet(task, suffix: marker)
            }
            .joined(separator: "\n")

        let continuous = open
            .filter { $0.recurrence != nil }
            .map { bullet($0, suffix: " (\($0.recurrence ?? ""))") }
            .joined(separator: "\n")

        let somedayLines = open
            .filter { $0.kind == "someday" }
            .map { bullet($0) }
        let plannedProjects = projects()
            .filter { ($0.projectStatus ?? "") == "planned" }
            .map { "- 📁 \($0.title)" }
        let horizon = (plannedProjects + somedayLines).joined(separator: "\n")

        return (week, continuous, horizon)
    }

    /// Adds a discussion item for an audience. Home note = their meeting
    /// note (Meetings/<Name>.md), created on first use — so ad-hoc agenda
    /// items don't need an open note to live in.
    func addDiscussItem(person: String, text: String) async -> Bool {
        guard let root, let indexer,
              !text.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        let folder = root.appendingPathComponent("Meetings", isDirectory: true)
        try? await store.createFolder(at: folder)
        let noteId = "Meetings/\(person).md"
        let url = folder.appendingPathComponent(person + ".md")
        let existing = await (try? store.readString(at: url)) ?? "# \(person)\n"
        let line = "- [ ] \(text.trimmingCharacters(in: .whitespaces)) @\(person) ?discuss"
        let updated = (existing.hasSuffix("\n") ? existing : existing + "\n") + line + "\n"
        do {
            try await store.writeString(updated, to: url)
            try indexer.index(noteId: noteId, contents: updated, modifiedAt: nil)
            knownMTimes[noteId] = nil
            tasksVersion += 1
            onNoteMutated?(noteId)
            return true
        } catch {
            return false
        }
    }

    func peopleTasks() -> [TaskRecord] {
        (try? database?.peopleTasks()) ?? []
    }

    func tasksWithLabel(_ label: String) -> [TaskRecord] {
        (try? database?.tasks(withLabel: label)) ?? []
    }

    /// Grouping suggestions: Ollama's semantic families when configured,
    /// prefix heuristics otherwise. Same timeout posture as merges.
    func suggestTagGroups() async -> [TagGroup] {
        let tags = allTagCounts()
        guard !tags.isEmpty else { return [] }
        if let provider = await reachableOllama(),
           let groups = await Self.withTimeout(30, {
               try await provider.suggestTagGroups(tags: tags)
           }) {
            return groups
        }
        return TagCuration.heuristicGroups(tags: tags)
    }

    /// The FULL tag universe: note topics ∪ task labels, counts summed —
    /// the Tags page manages both (task-line tags were invisible there,
    /// user-reported via #Amber1).
    func allTagCounts() -> [(tag: String, count: Int)] {
        var merged: [String: Int] = [:]
        for (tag, count) in noteTags() {
            merged[tag, default: 0] += count
        }
        for (label, count) in (try? database?.taskLabelCounts()) ?? [] {
            merged[label, default: 0] += count
        }
        return merged.map { ($0.key, $0.value) }.sorted { $0.0 < $1.0 }
    }

    /// Notes carrying the tag as a topic OR on a task line — the set every
    /// tag mutation must cover.
    func notesTouchingTag(_ tag: String) -> [String] {
        let topical = (try? database?.noteIds(withTag: tag)) ?? []
        let labelled = (try? database?.noteIds(withTaskLabel: tag)) ?? []
        return Array(Set(topical + labelled)).sorted()
    }

    func noteTags() -> [(tag: String, count: Int)] {
        (try? database?.tagsWithCounts()) ?? []
    }

    func tagNoteIds(_ tag: String) -> [String] {
        (try? database?.noteIds(withTag: tag)) ?? []
    }

    func allOutLinks() -> [(from: String, toTitle: String)] {
        (try? database?.allOutLinks()) ?? []
    }

    func backlinks(toTitle title: String) -> [String] {
        guard let database else { return [] }
        return (try? database.backlinks(toTitle: title)) ?? []
    }

    func unlinkedMentions(ofTitle title: String, excluding noteId: String) -> [String] {
        guard let database else { return [] }
        return (try? database.unlinkedMentions(ofTitle: title, excluding: noteId)) ?? []
    }

    /// Meaning-based note lookup; empty when embeddings are unavailable.
    func semanticSearchNoteIds(_ query: String) async -> [String] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard let database, trimmed.count > 2, await embeddings.isAvailable(),
              let vector = try? await embeddings.embed([trimmed]).first
        else { return [] }
        let results = (try? database.semanticSearch(query: vector, limit: 8)) ?? []
        return results.filter { $0.score > 0.45 }.map(\.noteId)
    }

    /// BM25-ranked note ids for a user-typed query. Terms are quoted and
    /// prefix-matched so FTS5 operator characters can't break the query.
    func searchNoteIds(_ query: String) -> [String] {
        guard let database, let sanitized = FTSQuery.sanitized(query) else { return [] }
        return (try? database.searchNoteIds(matching: sanitized)) ?? []
    }

    /// BM25-ranked hits with body snippets for the Search tab (same sanitizing as `searchNoteIds`).
    func searchHits(_ query: String, limit: Int = 50) -> [NoteSearchHit] {
        guard let database, let sanitized = FTSQuery.sanitized(query) else { return [] }
        return (try? database.searchHits(matching: sanitized, limit: limit)) ?? []
    }

    /// Meaning-ranked hits for the Search tab, from the stored chunk vectors. Empty when the on-device
    /// model is unavailable or the query is under 3 characters. The cosine scan runs off the main actor.
    func semanticHits(_ query: String, limit: Int = 8) async -> [NoteSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard let database, trimmed.count > 2, await embeddings.isAvailable(),
              let vector = try? await embeddings.embed([trimmed]).first
        else { return [] }
        let locked = lockedNoteIds
        let matches = await Task.detached(priority: .userInitiated) {
            (try? database.semanticMatches(query: vector, limit: limit * 2)) ?? []
        }.value
        return matches
            .filter { $0.score > 0.45 && !locked.contains($0.noteId) }
            .prefix(limit)
            .map { NoteSearchHit(noteId: $0.noteId, snippet: NoteSearchHit.excerpt($0.text), score: Double($0.score)) }
    }

    /// How many indexed notes have vectors. Cheap; (0, 0) before the database opens.
    func semanticCoverage() -> (embedded: Int, total: Int) {
        guard let database else { return (0, 0) }
        return ((try? database.embeddedNoteCount()) ?? 0, (try? database.indexedNoteIds().count) ?? 0)
    }

    /// Master-list toggle: coordinated read → flip the source line (with
    /// drift protection) → coordinated write → re-index that note. When the
    /// line drifted, we re-index instead of writing — the row corrects
    /// itself and the user taps again.
    /// Fired after this service rewrites a note file (to-do toggle, quick
    /// add) so an open editor can refresh — files are truth, and the note
    /// on screen must show them.
    var onNoteMutated: ((String) -> Void)?
    /// Awaited BEFORE this service rewrites a note file: the editor flushes
    /// pending keystrokes so the read below sees them — otherwise the
    /// debounced autosave fires moments later and silently reverts the
    /// mutation (user-reported as "Make Project does nothing").
    var beforeNoteMutation: ((String) async -> Void)?

    func toggle(_ task: TaskRecord) async {
        guard let root, let indexer else { return }
        await beforeNoteMutation?(task.noteId)
        let url = root.appendingPathComponent(task.noteId)
        guard let contents = try? await store.readString(at: url) else { return }

        // One completion primitive for every surface (the editor calls the
        // same one): non-recurring stamps/strips ✅, recurring advances the
        // date and stays open. Locate refuses a drifted line.
        let updated: String? = if let line = TaskLineToggler.locate(
            contents: contents, anchorLine: task.line, expectedRawLine: task.rawLine
        ), let completedLine = RecurrenceEngine.completeTaskLine(task.rawLine) {
            TaskLineToggler.replacingLine(contents, at: line, with: completedLine)
        } else {
            nil
        }

        if let updated {
            try? await store.writeString(updated, to: url)
            try? indexer.index(noteId: task.noteId, contents: updated, modifiedAt: nil)
            onNoteMutated?(task.noteId)
        } else {
            try? indexer.index(noteId: task.noteId, contents: contents, modifiedAt: nil)
        }
        knownMTimes[task.noteId] = nil
        tasksVersion += 1
    }

    enum AutomaticEditOutcome: Equatable {
        case written
        /// `transform` had nothing to change; nothing was written.
        case unchanged
        /// Not now (the note is in the editor's hands, conflicted, or the write failed); try later.
        case deferred
        /// Never by this path: a locked note's file is ciphertext.
        case skipped
    }

    /// A rewrite the app makes ON ITS OWN (no user action), e.g. `MeetingNotesLinker`, of a note
    /// the editor does NOT hold — same read → transform → coordinated write → reindex →
    /// `onNoteMutated` discipline as the To-Do writes above. `editorIsClear` is asked before the
    /// read and again right before the write (both on the main actor, so no keystroke lands in
    /// between): while it says no — the note is open, or a save of it is in flight — nothing is
    /// written, because a write here could otherwise race the editor's own autosave and drop
    /// typing. `transform` returning nil means "no change".
    func applyAutomaticEdit(
        to noteId: String, editorIsClear: () -> Bool, transform: (String) -> String?
    ) async -> AutomaticEditOutcome {
        guard let root, let indexer, editorIsClear() else { return .deferred }
        await beforeNoteMutation?(noteId)
        let url = root.appendingPathComponent(noteId)
        guard let contents = try? await store.readString(at: url) else { return .deferred }
        if ExportPolicy.looksLocked(contents) {
            return .skipped
        }
        if !VaultConflictCenter().unresolvedVersions(for: url).isEmpty {
            return .deferred
        }
        guard let updated = transform(contents), updated != contents else { return .unchanged }
        guard editorIsClear() else { return .deferred }
        do {
            try await store.writeString(updated, to: url)
        } catch {
            return .deferred
        }
        try? indexer.index(noteId: noteId, contents: updated, modifiedAt: nil)
        knownMTimes[noteId] = nil
        tasksVersion += 1
        onNoteMutated?(noteId)
        return .written
    }
}

// MARK: - Rename link rewrite (spec ux-phase2/05)

/// One note in Rename's preview or report.
struct LinkRewriteRow: Identifiable, Equatable {
    /// The note id (vault-relative path).
    let id: String
    let title: String
    /// Links that are (or would be) rewritten in this note.
    let count: Int
    /// Why the note is left alone; nil when it is (to be) rewritten.
    let skipped: LinkRewriteSkipReason?
}

enum LinkRewriteSkipReason: Equatable {
    /// Locked note: ciphertext, never read as prose, never written.
    case locked
    /// Unresolved iCloud conflict: which version would be rewritten is ambiguous.
    case conflicted
    /// The index named it, but the file has no link left to change.
    case noLinksFound
}

struct LinkRewriteFailure: Identifiable, Equatable {
    let id: String
    let title: String
    let reason: String
}

struct LinkRewriteReport: Equatable {
    var updated: [LinkRewriteRow]
    var skipped: [LinkRewriteRow]
    var failed: [LinkRewriteFailure]
}

/// What `deleteTask` removed; hand it to `restoreDeletedTask` to undo. In memory only —
/// the note file is the truth before and after.
struct DeletedTask: Equatable, Sendable {
    let noteId: String
    let title: String
    let removed: RemovedLines
}

enum TaskRestoreResult: Equatable, Sendable {
    case restored(TaskLineRemoval.Placement)
    /// The note is gone, locked, or could not be written. Nothing was changed.
    case failed
}
