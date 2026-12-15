import DesignKit
import IndexKit
import SwiftUI
import TaskEngine

/// The one task row. Every list that shows a task (To-Do, Meetings, Projects, Tags, Board,
/// Matrix, Agenda, project board, subtasks, Logbook) builds it with a style and a set of actions;
/// a nil action hides its control, menu item and VoiceOver action.
struct TaskRow: View {
    enum Style {
        /// To-Do master list: large circle, title + meta line, swipes.
        case list
        /// One line: circle, title, trailing chips/date (Meetings, Projects, Tags, Agenda).
        case compact
        /// One line, callout, secondary.
        case subtask
        /// Board / Matrix / project board: title + meta in a rounded card.
        case card
        /// Logbook / Discussed: struck title, trailing note name.
        case completed
    }

    /// What the row can do.
    struct Actions {
        /// Complete or reopen.
        var toggle: (TaskRecord) -> Void
        /// Task details.
        var open: ((TaskRecord) -> Void)?
        var openInNote: ((TaskRecord) -> Void)?
        /// ISO day; nil clears the due date.
        var reschedule: ((TaskRecord, String?) -> Void)?
        var delete: ((TaskRecord) -> Void)?
        /// Selection mode only.
        var select: ((TaskRecord) -> Void)?
    }

    let task: TaskRecord
    var style: Style = .compact
    var labels: [String] = []
    var progress: (done: Int, total: Int)?
    var noteName: String?
    /// Circle tint; nil = the priority's colour.
    var tint: Color?
    var isCompleting = false
    /// non-nil = selection mode; the circle becomes a selection mark.
    var isSelected: Bool?
    var usesCompactFont = false
    var showsMeta = true
    var verticalPadding: CGFloat = 0
    var showsOpenInNoteButton = false
    var menuExtras: AnyView?
    let actions: Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: style == .list ? 10 : 8) {
            leadingControl
            mainArea
            if style == .compact || style == .completed {
                Spacer(minLength: 0)
                trailing
            }
        }
        .padding(.vertical, verticalPadding)
        .modifier(CardChrome(isCard: style == .card))
        .opacity(isCompleting ? 0.45 : 1)
        .contextMenu { menu }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if style == .list {
                Button {
                    actions.toggle(task)
                } label: {
                    Label("Complete", systemImage: "checkmark.circle.fill")
                }
                .tint(DS.Hue.green.fill)
            }
        }
        .swipeActions(edge: .trailing) {
            if style == .list {
                if let delete = actions.delete {
                    Button(role: .destructive) {
                        delete(task)
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
                if let reschedule = actions.reschedule {
                    Button {
                        reschedule(task, SmartBuckets.isoDay(offsetFromToday: 1))
                    } label: {
                        Label("Tomorrow", systemImage: "moon.zzz")
                    }
                    .tint(DS.Hue.orange.fill)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spokenLabel)
        .accessibilityAddTraits(accessibilityTraits)
        .accessibilityAction { defaultAction() }
        .accessibilityActions { namedActions }
    }

    // MARK: - Leading control

    private var leadingControl: some View {
        let size: IconLabel.Size = style == .list ? .large : .regular
        return Group {
            if let isSelected {
                IconButton(
                    isSelected ? "Deselect" : "Select",
                    systemImage: isSelected ? "checkmark.circle.fill" : "circle",
                    size: size,
                    tint: isSelected ? Color.accentColor : Color.secondary
                ) {
                    actions.select?(task)
                }
            } else {
                IconButton(
                    task.checked ? "Reopen" : "Complete",
                    systemImage: task.checked || isCompleting ? "checkmark.circle.fill" : "circle",
                    size: size,
                    tint: circleTint
                ) {
                    actions.toggle(task)
                }
                .disabled(isCompleting)
            }
        }
    }

    private var circleTint: Color {
        if style == .completed {
            return DS.Hue.green.fill
        }
        if task.checked || isCompleting {
            return Color.secondary
        }
        return tint ?? DS.Palette.priority(task.priority).fill
    }

    // MARK: - Main area

    private var hasPrimaryAction: Bool {
        isSelected != nil ? actions.select != nil : actions.open != nil
    }

    private func primary() {
        if isSelected != nil {
            actions.select?(task)
        } else {
            actions.open?(task)
        }
    }

    /// `.list` rows sit in a selectable `List` (Mac click-select, ⌘-click) and
    /// `.card`/`.compact` rows may be draggable at the call site (Board,
    /// Agenda), so there only the title is the button: the rest of the row
    /// keeps selecting and starting drags, as the title-only tap target did
    /// before TaskRow. No width frame here: `.compact` rows share the HStack
    /// with a `Spacer`, and `.card` gets its width from `CardChrome`.
    @ViewBuilder private var mainArea: some View {
        if !hasPrimaryAction {
            mainContent(titleButton: false)
        } else if style == .subtask || style == .completed {
            RowButton(action: primary) { mainContent(titleButton: false) }
        } else {
            mainContent(titleButton: true)
        }
    }

    private func mainContent(titleButton: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if titleButton {
                Button(action: primary) {
                    titleText
                }
                .buttonStyle(.plain)
                .help(isSelected != nil ? "Toggle selection" : "Open task details")
            } else {
                titleText
            }
            if (style == .list && showsMeta) || style == .card {
                metaLine
            }
        }
    }

    private var titleFont: Font {
        switch style {
        case .list: usesCompactFont ? DS.Typography.rowTitleCompact : DS.Typography.rowTitle
        case .compact, .completed: DS.Typography.rowTitle
        case .subtask, .card: DS.Typography.rowTitleCompact
        }
    }

    private var titleStyle: HierarchicalShapeStyle {
        if task.text.isEmpty {
            return .tertiary
        }
        if task.checked || style == .subtask || style == .completed {
            return .secondary
        }
        return .primary
    }

    private var titleText: some View {
        Text(task.text.isEmpty ? "(untitled task)" : task.text)
            .font(titleFont)
            .foregroundStyle(titleStyle)
            .italic(task.text.isEmpty)
            .strikethrough(task.checked || isCompleting)
            .lineLimit(style == .card ? 3 : nil)
            .multilineTextAlignment(.leading)
    }

    private var metaLine: some View {
        HStack(spacing: 8) {
            if let due = task.dueDate, !task.checked {
                DueDateLabel(iso: due)
            }
            if let start = task.startDate {
                DueDateLabel(iso: start, role: .start)
            }
            PriorityChip(priority: task.priority)
            LabelChips(labels: labels)
            MeetingChip(assignee: task.assignee, kind: task.kind)
            if let progress {
                Label("\(progress.done)/\(progress.total)", systemImage: "checklist")
                    .foregroundStyle(progress.done == progress.total ? DS.Colors.successText : Color.secondary)
            }
            if task.dependsOn != nil {
                Image(systemName: "link")
                    .accessibilityHidden(true)
            }
            if let noteName {
                Text(noteName)
                    .lineLimit(1)
            }
        }
        .font(DS.Typography.rowMeta)
        .foregroundStyle(.secondary)
    }

    // MARK: - Trailing

    @ViewBuilder private var trailing: some View {
        if style == .compact {
            if task.dependsOn != nil {
                Image(systemName: "link")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            PriorityChip(priority: task.priority)
            if let due = task.dueDate, !task.checked {
                DueDateLabel(iso: due, showsIcon: false)
                    .font(DS.Typography.rowMeta)
            }
        } else if let noteName {
            Text(noteName)
                .font(DS.Typography.rowMeta)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        if showsOpenInNoteButton, let openInNote = actions.openInNote {
            IconButton("Open in Note", systemImage: "arrow.up.right.square") {
                openInNote(task)
            }
        }
    }

    // MARK: - Context menu

    @ViewBuilder private var menu: some View {
        if let open = actions.open {
            Button("Open Details", systemImage: "rectangle.expand.vertical") { open(task) }
        }
        if let openInNote = actions.openInNote {
            Button("Open in Note", systemImage: "arrow.up.right.square") { openInNote(task) }
        }
        if let menuExtras {
            menuExtras
        }
        if let reschedule = actions.reschedule, !task.checked {
            Menu("Reschedule") {
                Button("Today") { reschedule(task, SmartBuckets.isoDay(offsetFromToday: 0)) }
                Button("Tomorrow") { reschedule(task, SmartBuckets.isoDay(offsetFromToday: 1)) }
                Button("No Date") { reschedule(task, nil) }
            }
        }
        if task.checked {
            Button("Reopen", systemImage: "arrow.uturn.backward") { actions.toggle(task) }
        }
        if let delete = actions.delete {
            Button("Delete Task", systemImage: "trash", role: .destructive) { delete(task) }
        }
    }

    // MARK: - Accessibility

    private var spokenLabel: String {
        var parts = [task.text.isEmpty ? "Untitled task" : task.text]
        if task.checked {
            parts.append("completed")
        }
        if let due = task.dueDate, !task.checked, let spoken = DueDateText.spoken(iso: due) {
            parts.append(spoken)
        }
        if let start = task.startDate, let spoken = DueDateText.spoken(iso: start, role: .start) {
            parts.append(spoken)
        }
        if let priority = task.priority {
            parts.append("priority \(priority)")
        }
        if let assignee = task.assignee {
            parts.append("for @\(assignee)")
        }
        if let kind = task.kind {
            parts.append(kind)
        }
        if let progress {
            parts.append("\(progress.done) of \(progress.total) subtasks done")
        }
        if let noteName {
            parts.append("in \(noteName)")
        }
        return parts.joined(separator: ", ")
    }

    private var accessibilityTraits: AccessibilityTraits {
        var traits: AccessibilityTraits = .isButton
        if isSelected == true {
            traits.insert(.isSelected)
        }
        return traits
    }

    private func defaultAction() {
        if isSelected != nil {
            actions.select?(task)
        } else if let open = actions.open {
            open(task)
        } else {
            actions.toggle(task)
        }
    }

    @ViewBuilder private var namedActions: some View {
        Button(task.checked ? "Reopen" : "Complete") { actions.toggle(task) }
        if let reschedule = actions.reschedule, !task.checked {
            Button("Due Tomorrow") { reschedule(task, SmartBuckets.isoDay(offsetFromToday: 1)) }
        }
        if let openInNote = actions.openInNote {
            Button("Open in Note") { openInNote(task) }
        }
        if let delete = actions.delete {
            Button("Delete") { delete(task) }
        }
    }
}

private struct CardChrome: ViewModifier {
    let isCard: Bool

    func body(content: Content) -> some View {
        if isCard {
            content
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.background, in: RoundedRectangle(cornerRadius: DS.Radius.card))
                .overlay(RoundedRectangle(cornerRadius: DS.Radius.card).strokeBorder(.quaternary))
        } else {
            content
        }
    }
}
