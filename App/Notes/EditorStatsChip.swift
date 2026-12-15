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

    private struct Key: Equatable {
        let noteID: String?
        let length: Int
    }

    var body: some View {
        Text(label)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .dsFloatingGlass()
            .padding(12)
            .task(id: Key(noteID: noteID, length: text.utf16.count)) {
                // First show for a note: no delay. After that: debounce.
                if !label.isEmpty, countedNoteID == noteID {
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
                countedNoteID = noteID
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
