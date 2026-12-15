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
    /// A save failure the phone must show (the form caption hides behind the keyboard and is
    /// replaced by the iCloud warning when offline). The Mac keeps the footer caption.
    @State private var saveError: String?
    /// The task this window opened on has a `^id`/extras key and can no longer be found: show
    /// "Task Not Found" rather than adopting whatever now sits at its old position.
    @State private var taskLost = false
    /// A Save is in flight: the buttons are disabled so a double tap cannot start a second
    /// line write (which would fail on drift and raise a spurious alert) or a second dismiss.
    @State private var saving = false
    @FocusState private var titleFocused: Bool
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
        @State private var confirmingDiscard = false
        /// What to do once the user agrees to throw the staged edits away.
        @State private var discardAction: (() -> Void)?
    #endif

    var body: some View {
        #if os(iOS)
            NavigationStack {
                content
                    .navigationTitle("Task")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { leave { dismiss() } }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") {
                                if let task {
                                    saveAndExit(task)
                                }
                            }
                            .disabled(task == nil || saving || extrasStore.state == .loading)
                        }
                    }
            }
            .interactiveDismissDisabled(isDirty)
            .alert(
                "Couldn't Save",
                isPresented: Binding(get: { saveError != nil }, set: {
                    if !$0 {
                        saveError = nil
                    }
                })
            ) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
            .confirmationDialog("Discard changes?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { discardAction?() }
                Button("Keep Editing", role: .cancel) { discardAction = nil }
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

    /// Every way out of the sheet that would drop staged edits goes through here: on the phone
    /// a dirty form asks "Discard changes?" first; on the Mac (separate window) it runs at once.
    private func leave(_ action: @escaping () -> Void) {
        #if os(iOS)
            if isDirty {
                discardAction = action
                confirmingDiscard = true
                return
            }
        #endif
        action()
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
            || extrasChanged(extras)
    }

    /// Only the three text fields count: `updatedAt` changes on every save, so comparing the
    /// whole struct left the form spuriously dirty after a save.
    private func extrasChanged(_ staged: TaskExtrasStore.Extras) -> Bool {
        staged.objective != loadedExtras.objective
            || staged.description != loadedExtras.description
            || staged.url != loadedExtras.url
    }

    /// Runs on open and whenever `tasksVersion` bumps (sync, another surface, our own writes).
    ///
    /// `TaskRecord.id` is positional (`<note>#<line>`), so once a task is showing it is followed
    /// by its `^id`, or failing that its raw line, never by `taskId` again: a line inserted above
    /// it must not make the form adopt the neighbour. While the form has staged edits only the
    /// non-staged state is refreshed (the record and its raw line, subtasks, bullets), so a later
    /// save is a three-way merge: staged fields against `baseline`, applied to the current line.
    private func load() async {
        guard !taskLost else { return }
        let dirty = isDirty
        if let current = task {
            if let found = currentRecord(of: current) {
                await adopt(found, keepingEdits: dirty)
            } else if current.blockId != nil || extrasKey != nil {
                // It has an identity (and maybe extras under it) and is gone: never fall back to
                // position, or the form would show, and Save would write to, another task. A
                // dirty form stays as it is: its edits stay reachable, Save fails visibly (the
                // exact raw line no longer exists) and never writes extras, and the form follows
                // the task again if its `^id` reappears (a cut-and-paste across a sync).
                if !dirty {
                    taskLost = true
                    task = nil
                }
            } else if !dirty {
                await adoptByPosition()
            }
            return
        }
        await adoptByPosition()
    }

    private func adoptByPosition() async {
        let all = service.openTasks() + service.completedTasks()
        let found = all.first { $0.id == taskId } ?? service
            .tasks(inNote: taskId.components(separatedBy: "#").first ?? "")
            .first { $0.id == taskId }
        guard let found else {
            task = nil
            return
        }
        await adopt(found, keepingEdits: false)
    }

    /// The current record of the task `old` described: same `^id` (or `blockId`) when it has
    /// one, else the same raw line in the same note, nearest to the old line number. Never
    /// by positional id.
    private func currentRecord(of old: TaskRecord, rawLine: String? = nil, blockId: String? = nil) -> TaskRecord? {
        let candidates = service.tasks(inNote: old.noteId)
        if let id = blockId ?? old.blockId {
            // A duplicated ^id in one note: follow the copy nearest the old line.
            if let hit = candidates.filter({ $0.blockId == id })
                .min(by: { abs($0.line - old.line) < abs($1.line - old.line) }) {
                return hit
            }
        }
        let raw = rawLine ?? old.rawLine
        return candidates
            .filter { $0.rawLine == raw }
            .min { abs($0.line - old.line) < abs($1.line - old.line) }
    }

    private func adopt(_ record: TaskRecord, keepingEdits: Bool) async {
        task = record
        noteTasks = service.tasks(inNote: record.noteId)
        subtasks = service.subtasks(of: record)
        fileBullets = await service.nestedBullets(for: record)
        if keepingEdits {
            return
        }
        titleText = record.text
        priority = record.priority
        dueDate = record.dueDate.flatMap(Self.parseISO)
        startDate = record.startDate.flatMap(Self.parseISO)
        labels = service.taskLabels()[record.id] ?? []
        isMilestone = labels.contains("milestone")
        assignee = record.assignee ?? ""
        kindSelection = record.kind ?? "task"
        baseline = record
        extrasKey = record.blockId
        if let key = record.blockId {
            extras = await extrasStore.extras(for: key)
            loadedExtras = extras
        } else {
            extras = TaskExtrasStore.Extras()
            loadedExtras = TaskExtrasStore.Extras()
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
                    leave {
                        Task {
                            await service.toggle(task)
                            dismiss()
                        }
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
                        leave {
                            openNote(task.noteId, task.line)
                            dismiss()
                        }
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
            Button("Save") {
                guard !saving else { return }
                saving = true
                Task {
                    await saveAll(task)
                    saving = false
                }
            }
            .disabled(saving || extrasStore.state == .loading)
            Button("Save & Exit") { saveAndExit(task) }
                .buttonStyle(.borderedProminent)
                .disabled(saving || extrasStore.state == .loading)
        }
        .padding(12)
        .background(.bar)
    }

    private func saveFailed(_ message: String = "The note changed since this task was opened. Close and reopen it.") {
        saveState = "Couldn't save: " + message
        saveError = message
    }

    /// After the line is written: adopt the rewritten record as the new baseline (so a second
    /// Save anchors on the new raw line) and put the staged extras back over what it reloads.
    @discardableResult
    private func adoptSaved(
        _ task: TaskRecord, rawLine: String, key: String?, staged: TaskExtrasStore.Extras
    ) async -> TaskRecord? {
        guard let current = currentRecord(of: task, rawLine: rawLine, blockId: key) else { return nil }
        await adopt(current, keepingEdits: false)
        extras = staged
        if let key {
            extrasKey = key
        }
        return current
    }

    /// Dismiss as soon as the markdown line (the source of truth) is written — on the Mac a slow
    /// iCloud round-trip for the extras must never hold the window open, so it finishes in the
    /// background. On the phone the extras are awaited and the sheet only closes on success, so an
    /// offline save is reported instead of silently dropping the description. Nothing is
    /// dismissed when the line could not be written, so the edits stay on screen.
    private func saveAndExit(_ task: TaskRecord) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            guard let newRaw = await saveLine(task) else {
                saveFailed()
                return
            }
            let staged = extras
            let changed = extrasChanged(staged)
            var key = extrasKey
            if key == nil, changed {
                // The line was just rewritten, so find it again before touching it.
                guard let found = currentRecord(of: task, rawLine: newRaw),
                      let assigned = await service.ensureStableId(found)
                else {
                    await adoptSaved(task, rawLine: newRaw, key: nil, staged: staged)
                    saveFailed("The description could not be saved because the note changed.")
                    return
                }
                key = assigned
            }
            #if os(iOS)
                if let key, changed {
                    guard await extrasStore.save(staged, for: key) else {
                        await adoptSaved(task, rawLine: newRaw, key: key, staged: staged)
                        saveFailed("The description could not be saved. Check iCloud and try again.")
                        return
                    }
                }
                dismiss()
            #else
                dismiss()
                if let key, changed {
                    _ = await extrasStore.save(staged, for: key)
                }
            #endif
        }
    }

    /// ONE atomic line rewrite composing every staged field diff —
    /// sequential single-field writes would invalidate each other's
    /// rawLine anchors. Afterwards the task is found again by `^id` or its rewritten line
    /// (never by positional id), adopted as the new baseline, and the staged extras are saved
    /// under the key captured before anything was reloaded.
    private func saveAll(_ start: TaskRecord) async {
        guard let newRaw = await saveLine(start) else {
            saveFailed()
            return
        }
        let staged = extras
        let changed = extrasChanged(staged)
        var key = extrasKey
        if key == nil, changed {
            guard let found = currentRecord(of: start, rawLine: newRaw),
                  let assigned = await service.ensureStableId(found)
            else {
                await adoptSaved(start, rawLine: newRaw, key: nil, staged: staged)
                saveFailed("The description could not be saved because the note changed.")
                return
            }
            key = assigned
        }
        await adoptSaved(start, rawLine: newRaw, key: key, staged: staged)
        guard changed, let key else {
            saveState = "Saved ✓"
            try? await Task.sleep(for: .seconds(2))
            saveState = nil
            return
        }
        saveState = "Saving…"
        let saved = await extrasStore.save(staged, for: key)
        if saved {
            loadedExtras = staged
        } else {
            saveError = "The description could not be saved. Check iCloud and try again."
        }
        saveState = saved ? "Saved ✓" : nil
        try? await Task.sleep(for: .seconds(2))
        saveState = nil
    }

    /// Writes the staged field diffs onto the task's line. Returns the rewritten raw line, or nil
    /// when the line could not be written (it drifted, or the write failed).
    private func saveLine(_ task: TaskRecord) async -> String? {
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
        let hadMilestone = labels.contains("milestone")
        let newPriority = priority
        var result = task.rawLine

        let written = await service.rewriteTaskLine(task) { line in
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
            if newPriority != base.priority {
                rewritten = TaskLineRewriter.settingPriority(rewritten, to: newPriority)
            }
            if newAssignee != (base.assignee ?? "") {
                rewritten = TaskLineRewriter.settingAssignee(
                    rewritten, to: newAssignee.isEmpty ? nil : newAssignee
                )
            }
            if newKind != base.kind {
                rewritten = TaskLineRewriter.settingKind(rewritten, to: newKind)
            }
            if milestone != hadMilestone {
                rewritten = milestone
                    ? TaskLineRewriter.addingLabel(rewritten, label: "milestone")
                    : TaskLineRewriter.removingLabel(rewritten, label: "milestone")
            }
            result = rewritten
            return rewritten
        }
        return written ? result : nil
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
                        Task {
                            // The dependent's own line changed: adopt it, keeping staged edits, so
                            // later saves anchor on the new raw line.
                            guard let newRaw = await service.addDependency(dependent: task, target: other),
                                  let found = currentRecord(of: task, rawLine: newRaw) else { return }
                            await adopt(found, keepingEdits: isDirty)
                        }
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
                Button(project.title) { leave { move(task, to: project.id) } }
            }
            if task.noteId != "Inbox.md" {
                Divider()
                Button("Inbox") { leave { move(task, to: "Inbox.md") } }
            }
        } label: {
            Text(service.projects().first { $0.id == task.noteId }?.title ?? "Move to…")
        }
        .menuIndicator(.visible)
        .fixedSize()
    }

    private func move(_ task: TaskRecord, to noteId: String) {
        Task {
            if await service.moveTask(task, toNote: noteId) {
                dismiss()
            }
        }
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
