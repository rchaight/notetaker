import DesignKit
import IndexKit
import SwiftUI

/// ONE chip vocabulary for every to-do surface (List/Board/Agenda/Matrix):
/// Todoist-style priority colors and per-label color chips. Label colors
/// are deterministic from a fixed palette, overridable per label (stored
/// in AppStorage as JSON {label: paletteIndex}).
enum TaskChipStyle {
    /// Todoist convention: P1 red, P2 orange, P3 blue, P4/none muted.
    static func priorityColor(_ priority: Int?) -> Color {
        DS.Palette.priority(priority).chipText
    }

    /// `?kind` chip tint — the meeting vocabulary's colors, shared with
    /// Reading mode so a `?waiting` token is orange everywhere. nil kind
    /// (a bare `@person` item) reads as delegated.
    static func kindColor(_ kind: String?) -> Color {
        DS.Palette.kind(kind).chipText
    }

    static func labelHue(_ label: String) -> DS.Hue {
        DS.Palette.labelHue(for: label, override: overrides()[label])
    }

    static func labelColor(_ label: String) -> Color {
        labelHue(label).chipText
    }

    static func setLabelColor(_ label: String, paletteIndex: Int?) {
        var current = overrides()
        current[label] = paletteIndex
        if let data = try? JSONEncoder().encode(current) {
            UserDefaults.standard.set(String(data: data, encoding: .utf8), forKey: "labelColors")
        }
    }

    private static func overrides() -> [String: Int] {
        guard let raw = UserDefaults.standard.string(forKey: "labelColors"),
              let decoded = try? JSONDecoder().decode([String: Int].self, from: Data(raw.utf8))
        else { return [:] }
        return decoded
    }
}

struct PriorityChip: View {
    let priority: Int?

    var body: some View {
        if let priority {
            ChipView("P\(priority)", hue: DS.Palette.priority(priority))
                .accessibilityLabel("Priority \(priority)")
        }
    }
}

/// Marks tasks that also live on a Meetings page (any @audience or
/// ?kind token): teal = to discuss, orange = waiting, indigo = delegated.
struct MeetingChip: View {
    let assignee: String?
    let kind: String?

    var body: some View {
        if assignee != nil || kind != nil {
            ChipView(assignee.map { "@" + $0 } ?? (kind ?? ""), hue: DS.Palette.kind(kind), systemImage: "person.3")
                .help(helpText)
        }
    }

    private var helpText: String {
        switch kind {
        case "discuss": "On the meeting agenda" + (assignee.map { " for @\($0)" } ?? "")
        case "waiting": "Waiting on " + (assignee.map { "@" + $0 } ?? "someone")
        case "next": "Chosen next action"
        case "someday": "Someday/maybe — parked"
        case "followup": "Follow up" + (assignee.map { " with @\($0)" } ?? "")
        default: "Delegated to " + (assignee.map { "@" + $0 } ?? "someone")
        }
    }
}

struct LabelChips: View {
    let labels: [String]

    var body: some View {
        ForEach(labels, id: \.self) { label in
            ChipView("#" + label, hue: TaskChipStyle.labelHue(label))
                .contextMenu {
                    Picker("Color", selection: Binding(
                        get: { -1 },
                        set: { TaskChipStyle.setLabelColor(label, paletteIndex: $0 >= 0 ? $0 : nil) }
                    )) {
                        Text("Auto").tag(-1)
                        ForEach(0 ..< DS.Palette.labels.count, id: \.self) { index in
                            Label("Color \(index + 1)", systemImage: "circle.fill").tag(index)
                        }
                    }
                }
        }
    }
}
