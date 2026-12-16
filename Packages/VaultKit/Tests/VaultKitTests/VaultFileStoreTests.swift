import Foundation
import Testing
@testable import VaultKit

struct VaultFileStoreTests {
    private func makeTempRoot() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("VaultKitTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func writeReadRoundTrip() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VaultFileStore()
        let note = root.appendingPathComponent("Inbox/note.md")

        try await store.writeString("# Hello\n\n- [ ] task", to: note)
        let contents = try await store.readString(at: note)
        #expect(contents == "# Hello\n\n- [ ] task")
    }

    @Test func startsWithTheStarterOnlyWhenThereIsNoFile() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VaultFileStore()
        let inbox = root.appendingPathComponent("Inbox.md")

        #expect(try await store.readString(at: inbox, orStartWith: "# Inbox\n") == "# Inbox\n")
        #expect(!FileManager.default.fileExists(atPath: inbox.path))
        try await store.writeString("# Inbox\n- [ ] old\n", to: inbox)
        #expect(try await store.readString(at: inbox, orStartWith: "# Inbox\n") == "# Inbox\n- [ ] old\n")
    }

    /// An existing note that can't be read must never look like a new one: the caller would
    /// write the starter text over it.
    @Test func unreadableFileThrowsInsteadOfStartingOver() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = root.appendingPathComponent("Inbox.md")
        try Data([0x23, 0x20, 0xFF, 0xFE, 0x0A]).write(to: inbox) // not UTF-8

        await #expect(throws: (any Error).self) {
            try await VaultFileStore().readString(at: inbox, orStartWith: "# Inbox\n")
        }
    }

    @Test func undownloadedPlaceholderThrowsInsteadOfStartingOver() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("stub".utf8).write(to: root.appendingPathComponent(".Inbox.md.icloud"))

        await #expect(throws: (any Error).self) {
            try await VaultFileStore().readString(
                at: root.appendingPathComponent("Inbox.md"), orStartWith: "# Inbox\n"
            )
        }
    }

    @Test func writeCreatesIntermediateFolders() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VaultFileStore()
        let nested = root.appendingPathComponent("a/b/c/deep.md")

        try await store.writeString("deep", to: nested)
        #expect(FileManager.default.fileExists(atPath: nested.path))
    }

    @Test func overwriteReplacesContents() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VaultFileStore()
        let note = root.appendingPathComponent("note.md")

        try await store.writeString("v1", to: note)
        try await store.writeString("v2", to: note)
        let contents = try await store.readString(at: note)
        #expect(contents == "v2")
    }

    @Test func deleteRemovesFile() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VaultFileStore()
        let note = root.appendingPathComponent("gone.md")

        try await store.writeString("bye", to: note)
        try await store.delete(at: note)
        #expect(!FileManager.default.fileExists(atPath: note.path))
    }

    @Test func moveRelocatesFile() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VaultFileStore()
        let source = root.appendingPathComponent("old/name.md")
        let destination = root.appendingPathComponent("new/renamed.md")

        try await store.writeString("moving", to: source)
        try await store.move(from: source, to: destination)
        #expect(!FileManager.default.fileExists(atPath: source.path))
        let contents = try await store.readString(at: destination)
        #expect(contents == "moving")
    }

    /// Rename's case-only path (`Plan.md` → `plan.md`) rides on this: on a
    /// case-insensitive volume (the default for APFS, and iCloud Drive) the
    /// two names are the same file. On a case-sensitive host it is an ordinary
    /// move, so the assertions hold either way.
    @Test func moveRenamesCaseOnly() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VaultFileStore()
        let source = root.appendingPathComponent("Note.md")
        let destination = root.appendingPathComponent("note.md")

        try await store.writeString("same file", to: source)
        try await store.move(from: source, to: destination)

        let names = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(names == ["note.md"], "exactly one entry, spelled with the new case")
        let contents = try await store.readString(at: destination)
        #expect(contents == "same file")
    }

    @Test func readMissingFileThrows() async throws {
        let root = try makeTempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VaultFileStore()

        await #expect(throws: Error.self) {
            _ = try await store.readString(at: root.appendingPathComponent("missing.md"))
        }
    }
}

struct DebouncerTests {
    @Test func burstYieldsSingleBatch() async {
        let debouncer = Debouncer<Int>(quiet: .milliseconds(40))
        await debouncer.submit(1)
        await debouncer.submit(2)
        await debouncer.submit(3)

        var iterator = debouncer.batches.makeAsyncIterator()
        let batch = await iterator.next()
        #expect(batch == [1, 2, 3])
        await debouncer.finish()
    }

    @Test func separatedBurstsYieldSeparateBatches() async {
        let debouncer = Debouncer<String>(quiet: .milliseconds(30))
        await debouncer.submit("a")

        var iterator = debouncer.batches.makeAsyncIterator()
        let first = await iterator.next()
        #expect(first == ["a"])

        await debouncer.submit("b")
        await debouncer.submit("c")
        let second = await iterator.next()
        #expect(second == ["b", "c"])
        await debouncer.finish()
    }
}
