import Foundation
import TaskEngine
import VaultKit

/// Vault writes that work WITHOUT the running UI: menu-bar capture, App
/// Intents (Siri/Shortcuts), widgets. Resolves the root the same way the
/// app does; coordinated writes mean the app's observers pick changes up.
enum HeadlessVaultWriter {
    static let store = VaultFileStore()

    /// Custom vault first, then the container's on-disk path (macOS only:
    /// `wellKnownDocumentsURL` is always nil on iOS), then the same blocking
    /// ubiquity lookup `NotesModel.start()` uses, run off the caller's executor.
    /// Without that last step Siri/Shortcuts could not reach the vault on the
    /// phone unless the app UI had already resolved it.
    static func vaultRoot() async -> URL? {
        if let root = VaultRegistry.activeCustomRoot()
            ?? UbiquityContainer.wellKnownDocumentsURL(
                containerIdentifier: "iCloud.com.rchaight.notetaker"
            ) {
            return root
        }
        return try? await UbiquityContainer.documentsURL()
    }

    /// Parses through the ONE task grammar and appends to Inbox.md.
    @discardableResult
    static func addTask(_ input: String) async -> Bool {
        guard let root = await vaultRoot(),
              let line = QuickAddParser.parse(input)?.markdownLine else { return false }
        let inbox = root.appendingPathComponent("Inbox.md")
        // An Inbox that exists but can't be read is left alone: the add fails.
        guard let existing = try? await store.readString(at: inbox, orStartWith: "# Inbox\n")
        else { return false }
        let updated = (existing.hasSuffix("\n") ? existing : existing + "\n") + line + "\n"
        return await (try? store.writeString(updated, to: inbox)) != nil
    }

    /// Creates a note (uniquified) and returns its file name.
    @discardableResult
    static func createNote(titled title: String, body: String = "") async -> String? {
        guard let root = await vaultRoot() else { return nil }
        let clean = NotesModel.sanitizeFileName(
            title.isEmpty ? "Untitled" : title
        )
        let name = VaultNaming.uniqueFileName(base: clean, ext: "md", in: root)
        let contents = "# \(clean)\n\n" + (body.isEmpty ? "" : body + "\n")
        guard await (try? store.writeString(
            contents, to: root.appendingPathComponent(name)
        )) != nil else { return nil }
        return name
    }
}
