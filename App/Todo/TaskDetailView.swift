import IndexKit
import SwiftUI
import TaskEngine

/// Todoist-style task detail: the line-grammar fields edit the markdown
/// source through the existing write engines; description/link/objective
/// live in the private CloudKit database, joined by the task's ^id.
/// Layout: scrollable form + pinned footer (fields were overflow-hidden
/// in the fixed layout, user-reported).
struct TaskDetailView: View {
    let service: VaultIndexService
    let extrasStore: TaskExtrasStore
    let taskId: String
    var openNote: (String, Int?) -> Void = { _, _ in }

    @State private var task: TaskRecord?
    @State private var noteTasks: [TaskRecord] = []
    @State private var titleText = ""
    @State private var dueDate: Date?
    @State private var startDate: Date?
    @State private var priority: Int?
    @State private var assignee = ""
    @State private var isMilestone = false
    @State private var kindSelection = "task"
    @State private var baseline: TaskRecord?
    @State private var labels: [String] = []
    @State private var subtasks: [TaskRecord] = []
    @State private var fileBullets: [String] = []
    @State private var newSubtask = ""
    @State private var extras = TaskExtrasStore.Extras()
    /// `extras` as last loaded or saved; the dirty check compares against it.
    @State private var loadedExtras = TaskExtrasStore.Extras()
    @State private var extrasKey: String?
    @State private var saveState: String?
    @FocusState private var titleFocused: Bool
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
        @State private var confirmingDiscard = false
    #endif

    var body: some View {
        #if os(iOS)
            NavigationStack {
                content
                    .navigationTitle("Task")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") {
                                if isDirty {
                                    confirmingDiscard = true
                                } else {
                                    dismiss()
                                }
                            }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") {
                                if let task {
                                    saveAndExit(task)
                                }
                            }
                            .disabled(task == nil || extrasStore.state == .loading)
                        }
                    }
            }
            .interactiveDismissDisabled(isDirty)
            .confirmationDialog("Discard changes?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            }
        #else
            content
        #endif
    }

    private var content: some View {
        Group {
            if let task {
                VStack(spacing: 0) {
                    ScrollView {
                        form(task)
                            .padding(18)
                    }
                    #if os(macOS)
                        Divider()
                        footer(task)
                    #endif
                }
            } else {
                ContentUnavailableView(
                    "Task Not Found",
                    systemImage: "questionmark.circle",
                    description: Text("It may have been completed, moved, or edited elsewhere.")
                )
            }
        }
        .sheetFrame(minWidth: 460, idealWidth: 540, minHeight: 480, idealHeight: 620)
        .task(id: "\(taskId)-\(service.tasksVersion)") { await load() }
    }

    // MARK: - Loading

    /// True when saving would change something: mirrors the conditions in `saveLine`, plus the
    /// iCloud-side extras. False before the first load.
    private var isDirty: Bool {
        guard let base = baseline else { return false }
        let newTitle = titleText.trimmingCharacters(in: .whitespaces)
        let newAssignee = assignee
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "@", with: "")
        let newKind = kindSelection == "task" ? nil : kindSelection
        return (!newTitle.isEmpty && newTitle != base.text)
            || dueDate.map(Self.formatISO) != base.dueDate
            || startDate.map(Self.formatISO) != base.startDate
            || priority != base.priority
            || newAssignee != (base.assignee ?? "")
            || newKind != base.kind
            || isMilestone != labels.contains("milestone")
            || extras != loadedExtras
    }

    /// `force` is for after our own save: the staged fields now match the file, so the form
    /// must adopt the new baseline instead of treating the save as an outside change.
    private func load(force: Bool = false) async {
        // A sync or another surface bumped `tasksVersion`: keep what the user is typing. The
        // next save still goes through `rewriteTaskLine`'s drift protection.
        if !force, isDirty, task?.id == taskId {
            return
        }
        let all = service.openTasks() + service.completedTasks()
        task = all.first { $0.id == taskId } ?? service
            .tasks(inNote: taskId.components(separatedBy: "#").first ?? "")
            .first { $0.id == taskId }
        guard let task else { return }
        noteTasks = service.tasks(inNote: task.noteId)
        titleText = task.text
        priority = task.priority
        dueDate = task.dueDate.flatMap(Self.parseISO)
        startDate = task.startDate.flatMap(Self.parseISO)
        labels = service.taskLabels()[task.id] ?? []
        isMilestone = labels.contains("milestone")
        assignee = task.assignee ?? ""
        kindSelection = task.kind ?? "task"
        baseline = task
        subtasks = service.subtasks(of: task)
        fileBullets = await service.nestedBullets(for: task)
        if let key = task.blockId {
            extrasKey = key
            extras = await extrasStore.extras(for: key)
            loadedExtras = extras
        }
    }

    // MARK: - Derived status

    private enum Status {
        case done, blocked, ready

        var label: (String, Color) {
            switch self {
            case .done: ("Done", .green)
            case .blocked: ("Blocked", .orange)
            case .ready: ("Open", .blue)
            }
        }
    }

    private func status(_ task: TaskRecord) -> Status {
        if task.checked {
            return .done
        }
        let unfinished = Set(noteTasks.filter { !$0.checked }.compactMap(\.blockId))
        let blocked = (task.dependsOn ?? "")
            .split(separator: " ")
            .contains { unfinished.contains(String($0)) }
        return blocked ? .blocked : .ready
    }

    // MARK: - Form

    private func form(_ task: TaskRecord) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                Button {
                    Task {
                        await service.toggle(task)
                        dismiss()
                    }
                } label: {
                    Image(systemName: task.checked ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(task.checked ? Color.secondary : Color.accentColor)
                    #if os(iOS)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    #endif
                }
                .buttonStyle(.plain)
                .accessibilityLabel(task.checked ? "Reopen" : "Complete")
                .help(task.checked ? "Reopen" : "Complete")
                TextField("Task", text: $titleText, axis: .vertical)
                    .font(.title3)
                    .textFieldStyle(.plain)
                    .focused($titleFocused)
            }

            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    rowLabel("Status", "circlebadge.2")
                    statusRow(task)
                }
                GridRow {
                    rowLabel("Due", "calendar")
                    datePickerRow("Due date", date: $dueDate) {}
                }
                GridRow {
                    rowLabel("Start", "hourglass")
                    datePickerRow("Start date", date: $startDate) {}
                }
                GridRow {
                    rowLabel("Priority", "flag")
                    Picker("Priority", selection: Binding(
                        get: { priority ?? 0 },
                        set: { priority = $0 == 0 ? nil : $0 }
                    )) {
                        Text("None").tag(0)
                        ForEach(1 ... 4, id: \.self) { level in
                            Text("P\(level)").tag(level)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    #if os(macOS)
                        .frame(maxWidth: 260)
                    #endif
                }
                GridRow {
                    rowLabel("Kind", "bubble.left.and.bubble.right")
                    Picker("Kind", selection: $kindSelection) {
                        Text("Task").tag("task")
                        Text("Next").tag("next")
                        Text("Discuss").tag("discuss")
                        Text("Waiting").tag("waiting")
                        Text("Follow-up").tag("followup")
                        Text("Someday").tag("someday")
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .fixedSize()
                }
                GridRow {
                    rowLabel("Assignee", "person")
                    TextField("@name", text: $assignee)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 200)
                }
                GridRow {
                    rowLabel("Milestone", "diamond")
                    Toggle("Milestone", isOn: $isMilestone)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                GridRow {
                    rowLabel("Blocked by", "hand.raised")
                    dependencyRow(task)
                }
                if let recurrence = task.recurrence {
                    GridRow {
                        rowLabel("Repeats", "repeat")
                        Text(recurrence).font(.callout)
                    }
                }
                GridRow {
                    rowLabel("Project", "calendar.day.timeline.left")
                    projectMenu(task)
                }
                GridRow {
                    rowLabel("Note", "note.text")
                    Button {
                        openNote(task.noteId, task.line)
                        dismiss()
                    } label: {
                        Text(noteName(task.noteId))
                            .foregroundStyle(Color.accentColor)
                            .underline()
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    rowLabel("Subtasks", "checklist")
                    if !subtasks.isEmpty {
                        let done = subtasks.count(where: \.checked)
                        Text("\(done)/\(subtasks.count)")
                            .font(.caption)
                            .foregroundStyle(done == subtasks.count ? .green : .secondary)
                    }
                    Spacer()
                }
                ForEach(subtasks) { subtask in
                    TaskRow(
                        task: subtask,
                        style: .subtask,
                        actions: TaskRow.Actions(toggle: { task in Task { await service.toggle(task) } })
                    )
                    .padding(.leading, 4)
                }
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle")
                        .foregroundStyle(Color.accentColor)
                    TextField("Add a subtask…", text: $newSubtask)
                        .textFieldStyle(.plain)
                        .onSubmit {
                            let text = newSubtask.trimmingCharacters(in: .whitespaces)
                            guard !text.isEmpty else { return }
                            newSubtask = ""
                            Task { await service.addSubtask(to: task, text: text) }
                        }
                }
                .padding(.leading, 4)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                if !fileBullets.isEmpty {
                    rowLabel("From the note", "text.badge.minus")
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(fileBullets, id: \.self) { bullet in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text("•").foregroundStyle(.secondary)
                                Text(bullet)
                            }
                            .font(.callout)
                        }
                    }
                    .padding(.leading, 4)
                    Text("Nested bullets under the task line — edit them in the note.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                rowLabel("Objective", "target")
                TextField("What does done look like?", text: $extras.objective)
                    .textFieldStyle(.roundedBorder)
                HStack {
                    rowLabel("Description", "text.alignleft")
                    Spacer()
                    if case let .unavailable(message) = extrasStore.state {
                        Text(message).font(.caption).foregroundStyle(.orange)
                    } else if let saveState {
                        Text(saveState).font(.caption).foregroundStyle(.secondary)
                    }
                }
                TextEditor(text: $extras.description)
                    .font(.body)
                    .frame(minHeight: 100)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
                TextField("Link (https://…)", text: $extras.url)
                    .textFieldStyle(.roundedBorder)
                Text(
                    "Objective, description & link sync via your private iCloud database. Everything else lives in the note's markdown line."
                )
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
        }
    }

    private func statusRow(_ task: TaskRecord) -> some View {
        let (text, color) = status(task).label
        return HStack(spacing: 6) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(text).font(.callout)
            if isMilestone {
                Text("· Milestone")
                    .font(.callout)
                    .foregroundStyle(.purple)
            }
        }
    }

    private func footer(_ task: TaskRecord) -> some View {
        HStack {
            if let saveState {
                Text(saveState).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel", role: .cancel) { dismiss() }
            Button("Save") { Task { await saveAll(task) } }
                .disabled(extrasStore.state == .loading)
            Button("Save & Exit") { saveAndExit(task) }
                .buttonStyle(.borderedProminent)
                .disabled(extrasStore.state == .loading)
        }
        .padding(12)
        .background(.bar)
    }

    /// Dismiss as soon as the markdown line (the source of truth) is written — a slow iCloud
    /// round-trip for the extras must never hold the window open; it finishes in the background.
    private func saveAndExit(_ task: TaskRecord) {
        Task {
            await saveLine(task)
            var key = extrasKey
            if key == nil {
                key = await service.ensureStableId(task)
            }
            dismiss()
            if let key {
                _ = await extrasStore.save(extras, for: key)
            }
        }
    }

    /// ONE atomic line rewrite composing every staged field diff —
    /// sequential single-field writes would invalidate each other's
    /// rawLine anchors.
    private func saveAll(_ task: TaskRecord) async {
        await saveLine(task)
        // Adopt the rewritten line as the new baseline now (the reload overwrites `extras`, so
        // restore the staged ones for the save below).
        let stagedExtras = extras
        await load(force: true)
        extras = stagedExtras
        await saveExtras(task)
    }

    private func saveLine(_ task: TaskRecord) async {
        saveState = "Saving…"
        let base = baseline ?? task
        let newTitle = titleText.trimmingCharacters(in: .whitespaces)
        let newDue = dueDate.map(Self.formatISO)
        let newStart = startDate.map(Self.formatISO)
        let newAssignee = assignee
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: "@", with: "")
        let newKind = kindSelection == "task" ? nil : kindSelection
        let milestone = isMilestone

        await service.rewriteTaskLine(task) { line in
            var rewritten = line
            if !newTitle.isEmpty, newTitle != base.text {
                rewritten = TaskLineRewriter.replacingText(rewritten, with: newTitle)
            }
            if newDue != base.dueDate {
                rewritten = TaskLineRewriter.settingDueDate(rewritten, to: newDue)
            }
            if newStart != base.startDate {
                rewritten = TaskLineRewriter.settingStartDate(rewritten, to: newStart)
            }
            if priority != base.priority {
                rewritten = TaskLineRewriter.settingPriority(rewritten, to: priority)
            }
            if newAssignee != (base.assignee ?? "") {
                rewritten = TaskLineRewriter.settingAssignee(
                    rewritten, to: newAssignee.isEmpty ? nil : newAssignee
                )
            }
            if newKind != base.kind {
                rewritten = TaskLineRewriter.settingKind(rewritten, to: newKind)
            }
            let hadMilestone = (service.taskLabels()[base.id] ?? []).contains("milestone")
            if milestone != hadMilestone {
                rewritten = milestone
                    ? TaskLineRewriter.addingLabel(rewritten, label: "milestone")
                    : TaskLineRewriter.removingLabel(rewritten, label: "milestone")
            }
            return rewritten
        }
    }

    private func rowLabel(_ text: String, _ icon: String) -> some View {
        Label(text, systemImage: icon)
            .foregroundStyle(.secondary)
            .font(.callout)
    }

    private func datePickerRow(
        _ label: String, date: Binding<Date?>, commit: @escaping () -> Void
    ) -> some View {
        HStack {
            DatePicker(
                label,
                selection: Binding(
                    get: { date.wrappedValue ?? Date() },
                    set: { date.wrappedValue = $0; commit() }
                ),
                displayedComponents: .date
            )
            .labelsHidden()
            .opacity(date.wrappedValue == nil ? 0.4 : 1)
            if date.wrappedValue != nil {
                Button("Clear") {
                    date.wrappedValue = nil
                    commit()
                }
                .controlSize(.small)
            } else {
                Text("None").font(.caption).foregroundStyle(.tertiary)
            }
        }
    }

    private func dependencyRow(_ task: TaskRecord) -> some View {
        HStack(spacing: 8) {
            let current = (task.dependsOn ?? "").split(separator: " ").map(String.init)
            if !current.isEmpty {
                Text(current.map { "^" + $0 }.joined(separator: ", "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Menu("Add…") {
                ForEach(noteTasks.filter { $0.id != task.id && !$0.checked }) { other in
                    Button(other.text) {
                        Task { await service.addDependency(dependent: task, target: other) }
                    }
                }
            }
            .fixedSize()
            .disabled(noteTasks.count < 2)
        }
    }

    private func projectMenu(_ task: TaskRecord) -> some View {
        Menu {
            ForEach(service.projects().filter { $0.id != task.noteId }, id: \.id) { project in
                Button(project.title) {
                    Task {
                        if await service.moveTask(task, toNote: project.id) {
                            dismiss()
                        }
                    }
                }
            }
            if task.noteId != "Inbox.md" {
                Divider()
                Button("Inbox") {
                    Task {
                        if await service.moveTask(task, toNote: "Inbox.md") {
                            dismiss()
                        }
                    }
                }
            }
        } label: {
            Text(service.projects().first { $0.id == task.noteId }?.title ?? "Move to…")
        }
        .menuIndicator(.visible)
        .fixedSize()
    }

    // MARK: - Commits (each through the grammar-safe write engines)

    private func saveExtras(_ task: TaskRecord) async {
        saveState = "Saving…"
        var key = extrasKey
        if key == nil {
            key = await service.ensureStableId(task)
            extrasKey = key
        }
        guard let key else {
            saveState = "Couldn't assign an id"
            return
        }
        let saved = await extrasStore.save(extras, for: key)
        if saved {
            loadedExtras = extras
        }
        saveState = saved ? "Saved ✓" : nil
        try? await Task.sleep(for: .seconds(2))
        saveState = nil
    }

    private func noteName(_ noteId: String) -> String {
        URL(fileURLWithPath: noteId).deletingPathExtension().lastPathComponent
    }

    static func parseISO(_ day: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: day)
    }

    static func formatISO(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}
