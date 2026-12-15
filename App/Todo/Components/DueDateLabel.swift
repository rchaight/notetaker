import DesignKit
import SwiftUI
import TaskEngine

/// A task's due or start day as words ("Today", "Fri", "3 days overdue"), never the raw ISO string.
/// Overdue is carried by the words as well as the colour.
struct DueDateLabel: View {
    let iso: String
    var role: DueDateText.Role = .due
    var showsIcon = true

    var body: some View {
        let label = DueDateText.label(iso: iso, role: role)
        let text = label?.text ?? iso
        Group {
            if showsIcon {
                Label(text, systemImage: role == .due ? "calendar" : "hourglass")
            } else {
                Text(text)
            }
        }
        .foregroundStyle(label?.tone == .overdue ? DS.Colors.dangerText : Color.secondary)
        .help(iso)
    }
}
