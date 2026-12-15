import DesignKit
import SwiftUI

/// The floating word-count chip over the editor. It owns its own state so a
/// keystroke does not make `NotesView.body` count the whole note: the count
/// runs off the main actor, 300 ms after typing stops.
struct EditorStatsChip: View {
    let noteID: String?
    let text: String

    @State private var label = ""
    @State private var countedNoteID: String?
    /// True from a note change until the first text change after it: the
    /// model sets the id, then awaits the file read, then sets the text.
    @State private var awaitingLoad = false

    private struct Key: Equatable {
        let noteID: String?
        let text: String
    }

    /// Whether this count should wait out the typing debounce. Pure.
    nonisolated static func shouldDebounce(
        noteChanged: Bool, awaitingLoad: Bool, hasLabel: Bool
    ) -> Bool {
        hasLabel && !noteChanged && !awaitingLoad
    }

    var body: some View {
        Text(label)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .dsFloatingGlass()
            .padding(12)
            // Hidden, not removed: this view owns the task below.
            .opacity(label.isEmpty ? 0 : 1)
            .task(id: Key(noteID: noteID, text: text)) {
                // Flags change before the first suspension, so a cancelled
                // task cannot bring the delay back for a note switch.
                let noteChanged = countedNoteID != noteID
                let debounce = Self.shouldDebounce(
                    noteChanged: noteChanged, awaitingLoad: awaitingLoad, hasLabel: !label.isEmpty
                )
                if noteChanged {
                    countedNoteID = noteID
                    awaitingLoad = true
                } else {
                    awaitingLoad = false
                }
                if debounce {
                    try? await Task.sleep(for: .milliseconds(300))
                    if Task.isCancelled {
                        return
                    }
                }
                let snapshot = text
                let result = await Task.detached(priority: .utility) {
                    Self.label(for: snapshot)
                }.value
                if Task.isCancelled {
                    return
                }
                label = result
            }
    }

    nonisolated static func wordCount(in text: String) -> Int {
        text.split(whereSeparator: \.isWhitespace).count
    }

    nonisolated static func label(for text: String) -> String {
        let words = wordCount(in: text)
        guard words > 0 else { return "0 words" }
        // ~220 wpm silent-reading average; floor at one minute.
        let minutes = max(1, Int((Double(words) / 220.0).rounded()))
        return "\(words) words · \(minutes) min read"
    }
}
