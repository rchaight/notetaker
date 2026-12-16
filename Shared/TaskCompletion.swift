#if os(iOS)
    import AppIntents
    import AppIntentsKit
    import Foundation
    import os
    import VaultKit

    /// Completes one task line from outside the task list: the widget's check button now,
    /// notification actions in Track C. Works in whichever process runs it, as long as that
    /// process can reach the vault.
    enum TaskCompletion {
        /// `handledInApp`: the app's index service took it and republished the snapshot, which
        /// shows the result; the line may have drifted and been left alone.
        enum Outcome: String, Equatable, Sendable { case completed, handledInApp, drifted, unavailable }

        /// Set by `AppShell` while its index service is live in this process. Returns true when it
        /// took the task through `VaultIndexService` and republished the snapshot. Nil in the widget extension and in a
        /// UI-less background launch.
        @MainActor static var inAppHandler: (@MainActor (_ taskId: String, _ rawLine: String) async -> Bool)?

        private static let logger = Logger(subsystem: "com.rchaight.notetaker", category: "widget")

        static func complete(taskId: String, rawLine: String) async -> Outcome {
            let outcome = await run(taskId: taskId, rawLine: rawLine)
            // No task text in the log: the outcome and which process ran it (the gate diagnosis).
            logger.info(
                "complete: \(outcome.rawValue, privacy: .public) in \(Bundle.main.bundleIdentifier ?? "?", privacy: .public)"
            )
            return outcome
        }

        private static func run(taskId: String, rawLine: String) async -> Outcome {
            // 1. The app is alive: the service flushes the editor, writes, reindexes, republishes.
            let handler = await MainActor.run { inAppHandler }
            if let handler, await handler(taskId, rawLine) {
                return .handledInApp
            }

            // 2. Headless: read, complete through the one pure primitive, write back.
            guard let parts = DeepLink.splitTaskId(taskId),
                  !parts.noteId.split(separator: "/").contains("..")
            else { return .drifted }
            guard let root = try? await UbiquityContainer.documentsURL() else { return .unavailable }
            let url = root.appendingPathComponent(parts.noteId)
            let store = VaultFileStore()
            guard let contents = try? await store.readString(at: url) else { return .unavailable }
            guard let updated = TaskLineCompletion.completing(
                in: contents, anchorLine: parts.line, expectedRawLine: rawLine
            ) else { return .drifted }
            do {
                try await store.writeString(updated, to: url)
            } catch {
                return .unavailable
            }

            // 3. The widget reloads when the intent finishes; make it stop showing the row.
            TaskSnapshot.load()?.removing(id: taskId)?.save()
            return .completed
        }
    }

    struct CompleteTaskIntent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Complete Task"
        static let isDiscoverable = false

        @Parameter(title: "Task")
        var taskId: String

        @Parameter(title: "Line")
        var rawLine: String

        init() {}

        init(taskId: String, rawLine: String) {
            self.taskId = taskId
            self.rawLine = rawLine
        }

        func perform() async throws -> some IntentResult {
            _ = await TaskCompletion.complete(taskId: taskId, rawLine: rawLine)
            return .result()
        }
    }
#endif
