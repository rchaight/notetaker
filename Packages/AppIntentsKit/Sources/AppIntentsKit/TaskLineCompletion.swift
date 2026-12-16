import Foundation
import MarkdownKit
import TaskEngine

/// Completing a task line outside the task list (the widget's check button, notification
/// actions). Pure: the caller does the file I/O.
public enum TaskLineCompletion {
    /// `contents` with the task at `anchorLine` completed — the same three calls
    /// `VaultIndexService.toggle` makes (locate with drift protection →
    /// `RecurrenceEngine.completeTaskLine` → `replacingLine`).
    ///
    /// nil when the line drifted beyond an exact relocated match, has no checkbox, or is already
    /// checked (this entry point only completes; it never reopens).
    public static func completing(
        in contents: String,
        anchorLine: Int,
        expectedRawLine: String,
        today: Date = Date(),
        calendar: Calendar = .current
    ) -> String? {
        guard !isChecked(expectedRawLine),
              let line = TaskLineToggler.locate(
                  contents: contents, anchorLine: anchorLine, expectedRawLine: expectedRawLine
              ),
              let completed = RecurrenceEngine.completeTaskLine(
                  expectedRawLine, today: today, calendar: calendar
              )
        else { return nil }
        return TaskLineToggler.replacingLine(contents, at: line, with: completed)
    }

    private static func isChecked(_ line: String) -> Bool {
        line.range(of: #"^\s*(?:[-*+]|\d+[.)])\s+\[[xX]\]"#, options: .regularExpression) != nil
    }
}
