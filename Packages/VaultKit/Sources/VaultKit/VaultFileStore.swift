import Foundation

/// Coordinated file I/O for vault documents. Every operation goes through
/// NSFileCoordinator so it is safe against the iCloud daemon, Finder, and
/// other processes touching the same files.
public struct VaultFileStore: Sendable {
    /// App-owned, per-folder table-of-contents file name (see
    /// `VaultIndexService` in the App target). Never surfaced as a note:
    /// both live enumeration sources — `VaultEnumerator.snapshot(of:)` and
    /// `MetadataQueryObserver` — filter it via `isIndexFile` at their single
    /// production point, so every downstream consumer (indexer, notes list,
    /// recents, search, task extraction) skips it automatically. The vault
    /// root's `CLAUDE.md` is NOT filtered — it stays a normal indexed note.
    public static let indexFileName = "_index.md"

    /// True when `relativePath` names the app's own auto-generated index
    /// file, regardless of which folder it lives in.
    public static func isIndexFile(_ relativePath: String) -> Bool {
        relativePath.split(separator: "/").last.map(String.init) == indexFileName
    }

    public init() {}

    /// Coordinated read; blocks (off-executor) until a placeholder finishes
    /// downloading, per NSFileCoordinator semantics.
    public func readString(at url: URL) async throws -> String {
        try await coordinatedRead(at: url) { actualURL in
            try String(contentsOf: actualURL, encoding: .utf8)
        }
    }

    /// The file's contents, or `starter` when there is no such file yet: the read half of every
    /// "append to this note, creating it on first use". Throws when the file exists (or is an
    /// undownloaded iCloud placeholder) but can't be read. Treating that as "new" would replace
    /// the whole note with the starter text, on every synced device.
    public func readString(at url: URL, orStartWith starter: String) async throws -> String {
        do {
            return try await readString(at: url)
        } catch {
            if VaultNaming.isTaken(url) {
                throw error
            }
            return starter
        }
    }

    /// Coordinated atomic write, creating intermediate folders as needed.
    public func writeString(_ contents: String, to url: URL) async throws {
        try await coordinatedWrite(at: url, options: .forReplacing) { actualURL in
            try FileManager.default.createDirectory(
                at: actualURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try contents.write(to: actualURL, atomically: true, encoding: .utf8)
        }
    }

    public func delete(at url: URL) async throws {
        try await coordinatedWrite(at: url, options: .forDeleting) { actualURL in
            try FileManager.default.removeItem(at: actualURL)
        }
    }

    /// Coordinated move. BOTH URLs are coordinated (source `.forMoving`, destination
    /// `.forReplacing`), so the iCloud daemon and other presenters see the new location being
    /// written, not only the old one vanishing. Creates the destination folder first. An
    /// existing destination is never overwritten — `moveItem` throws and both files are left
    /// as they were; callers that want a fresh name pick one with `VaultNaming` first.
    public func move(from source: URL, to destination: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            let coordinator = NSFileCoordinator(filePresenter: nil)
            var coordinationError: NSError?
            var result: Result<Void, Error> = .success(())
            coordinator.coordinate(
                writingItemAt: source, options: .forMoving,
                writingItemAt: destination, options: .forReplacing,
                error: &coordinationError
            ) { actualSource, actualDestination in
                result = Result {
                    try FileManager.default.createDirectory(
                        at: actualDestination.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try FileManager.default.moveItem(at: actualSource, to: actualDestination)
                }
            }
            if let coordinationError {
                throw coordinationError
            }
            return try result.get()
        }.value
    }

    public func copy(from source: URL, to destination: URL) async throws {
        try await coordinatedWrite(at: destination, options: .forReplacing) { actualDestination in
            try FileManager.default.createDirectory(
                at: actualDestination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            if FileManager.default.fileExists(atPath: actualDestination.path) {
                try FileManager.default.removeItem(at: actualDestination)
            }
            try FileManager.default.copyItem(at: source, to: actualDestination)
        }
    }

    /// Coordinated folder creation (rename/move/delete of folders reuse
    /// `move`/`delete` — NSFileCoordinator and FileManager handle directories).
    public func createFolder(at url: URL) async throws {
        try await coordinatedWrite(at: url, options: []) { actualURL in
            try FileManager.default.createDirectory(at: actualURL, withIntermediateDirectories: true)
        }
    }

    /// Kicks off download of an iCloud placeholder and returns immediately;
    /// progress surfaces through MetadataQueryObserver snapshots.
    public func startDownloading(_ url: URL) throws {
        try FileManager.default.startDownloadingUbiquitousItem(at: url)
    }

    // MARK: - Coordination plumbing

    private func coordinatedRead<T: Sendable>(
        at url: URL,
        options: NSFileCoordinator.ReadingOptions = [],
        accessor: @escaping @Sendable (URL) throws -> T
    ) async throws -> T {
        try await Task.detached(priority: .userInitiated) {
            let coordinator = NSFileCoordinator(filePresenter: nil)
            var coordinationError: NSError?
            var result: Result<T, Error> = .failure(CocoaError(.fileReadUnknown))
            coordinator.coordinate(readingItemAt: url, options: options, error: &coordinationError) { actualURL in
                result = Result { try accessor(actualURL) }
            }
            if let coordinationError {
                throw coordinationError
            }
            return try result.get()
        }.value
    }

    private func coordinatedWrite(
        at url: URL,
        options: NSFileCoordinator.WritingOptions,
        accessor: @escaping @Sendable (URL) throws -> Void
    ) async throws {
        try await Task.detached(priority: .userInitiated) {
            let coordinator = NSFileCoordinator(filePresenter: nil)
            var coordinationError: NSError?
            var result: Result<Void, Error> = .success(())
            coordinator.coordinate(writingItemAt: url, options: options, error: &coordinationError) { actualURL in
                result = Result { try accessor(actualURL) }
            }
            if let coordinationError {
                throw coordinationError
            }
            return try result.get()
        }.value
    }
}
