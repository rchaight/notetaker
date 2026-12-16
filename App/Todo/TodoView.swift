import DesignKit
import IndexKit
import SwiftUI
import TaskEngine
#if os(macOS)
    import AppKit
#endif

/// The master To-Do tab: every inline `- [ ]` across the vault, live,
/// grouped into Overdue / Today / Upcoming / Inbox. Checking a row edits
/// the exact source line in the note.
struct TodoView: View {
    let service: VaultIndexService
    var extrasStore = TaskExtrasStore()
    /// Ribbon signal: each increment opens the Quick Add sheet.
    var quickAddSignal = 0
    /// Shell-owned so other surfaces can host the same toast; this view hosts it here.
    var undoCenter = UndoCenter()
    /// The menu-bar / palette command bus; this view performs the Task commands.
    var commands = ShellCommandBus()
    /// Jump to the task's source note (noteId, line) — wired by AppShell.
    var openNote: (String, Int?) -> Void = { _, _ in }
    @State private var grouped: [SmartBucket: [TaskRecord]] = [:]
    @State private var subtaskProgress: [String: (done: Int, total: Int)] = [:]
    @State private var showingQuickAdd = false
    /// Set by onAppear / onDisappear; the count onChange republishes it.
    @State private var isOnScreen = false
    @State private var quickAddText = ""
    @State private var addingQuickTask = false
    @State private var quickAddFailed = false
    @State private var quickAddDestination = "Inbox.md"
    /// Things-style calm completion: rows strike + fade for a beat before
    /// the write removes them from the list.
    @State private var completingIds: Set<String> = []
    @State private var taskLabels: [String: [String]] = [:]
    @State private var subtasksByParent: [String: [TaskRecord]] = [:]
    @State private var nextTasks: [TaskRecord] = []
    @State private var somedayTasks: [TaskRecord] = []
    @State private var somedayExpanded = false
    @State private var selectedTaskIds: Set<String> = []
    /// A multi-task delete waiting for the confirmation dialog.
    @State private var pendingBatchDelete: [TaskRecord] = []
    @State private var detailTaskId: String?
    /// Explicit multi-select mode (the ⌘-click path was undiscoverable,
    /// and single-click now opens task details).
    @State private var selectionMode = false
    @Environment(\.openWindow) private var openWindow
    @AppStorage("todoDensity") private var densityRaw = "comfortable"
    @AppStorage("showStreaks") private var showStreaks = false

    private enum Density: String, CaseIterable {
        case compact, comfortable, relaxed

        var title: String {
            rawValue.capitalized
        }

        var rowPadding: CGFloat {
            switch self {
            case .compact: 0
            case .comfortable: 4
            case .relaxed: 9
            }
        }

        var showsMetaLine: Bool {
            self != .compact
        }
    }

    private var density: Density {
        Density(rawValue: densityRaw) ?? .comfortable
    }

    @State private var filterText = ""
    #if os(iOS)
        /// The sidebar List's OWN selection. A compact NavigationSplitView pushes its detail
        /// column only when the sidebar List's selection becomes non-nil (PROGRESS 228), so
        /// row taps must set it instead of running onTapGesture handlers.
        @State private var sidebarSelection: SidebarItem?
    #endif
    @AppStorage("todoViewMode") private var viewModeRaw = ViewMode.list.rawValue
    private var viewMode: ViewMode {
        ViewMode(rawValue: viewModeRaw) ?? .list
    }

    enum ViewMode: String, CaseIterable {
        case list = "List"
        case board = "Board"
        case agenda = "Agenda"
        case matrix = "Matrix"
        case log = "Log"
    }

    /// One selectable sidebar row (iOS selection tag).
    private enum SidebarItem: Hashable {
        case mode(ViewMode)
        case filter(String)
    }

    @AppStorage("savedTaskFilters") private var savedFiltersJSON = "[]"

    private var savedFilters: [String] {
        (try? JSONDecoder().decode([String].self, from: Data(savedFiltersJSON.utf8))) ?? []
    }

    private func setSavedFilters(_ filters: [String]) {
        savedFiltersJSON = (try? String(data: JSONEncoder().encode(filters), encoding: .utf8)) ?? "[]"
    }

    private static let sections: [(SmartBucket, String, String)] = [
        (.overdue, "Overdue", "exclamationmark.circle"),
        (.today, "Today", "star"),
        (.upcoming, "Upcoming", "calendar"),
        (.inbox, "Inbox", "tray"),
    ]

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 170, ideal: 210, max: 300)
                .navigationTitle("To-Do")
                .settingsButton()
        } detail: {
            currentView
                .navigationTitle("To-Do")
                .toolbar {
                    ToolbarItem {
                        if showStreaks {
                            streakChip
                        }
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button("New Task", systemImage: "square.and.pencil") {
                            showingQuickAdd = true
                        }
                        .help("Quick Add (⇧⌘N) — e.g. \"email dean tomorrow p1 #admin\"")
                        Button("Agenda", systemImage: "calendar") {
                            viewModeRaw = ViewMode.agenda.rawValue
                        }
                        .help("Agenda view (by date)")
                        Button("Logbook", systemImage: "checkmark.circle") {
                            viewModeRaw = ViewMode.log.rawValue
                        }
                        .help("Completed tasks by day")
                    }
                }
                .undoToast(undoCenter)
                .confirmationDialog(
                    "Delete \(pendingBatchDelete.count) tasks?",
                    isPresented: Binding(
                        get: { !pendingBatchDelete.isEmpty },
                        set: {
                            if !$0 {
                                pendingBatchDelete = []
                            }
                        }
                    ),
                    titleVisibility: .visible
                ) {
                    Button("Delete \(pendingBatchDelete.count) Tasks", role: .destructive) {
                        let tasks = pendingBatchDelete
                        pendingBatchDelete = []
                        performDelete(tasks)
                    }
                    Button("Cancel", role: .cancel) {
                        pendingBatchDelete = []
                    }
                } message: {
                    Text(
                        "Their lines, and anything nested under them, are removed from your notes. "
                            + "You can undo for a few seconds afterwards."
                    )
                }
        }
        .sheet(isPresented: $showingQuickAdd) {
            quickAddSheet
        }
        .onChange(of: quickAddSignal) {
            showingQuickAdd = true
        }
        .sheet(
            isPresented: Binding(
                get: { detailTaskId != nil },
                set: {
                    if !$0 {
                        detailTaskId = nil
                    }
                }
            )
        ) {
            if let id = detailTaskId {
                TaskDetailView(
                    service: service, extrasStore: extrasStore, taskId: id, openNote: openNote
                )
            }
        }
        .task {
            await service.start()
            refresh()
        }
        .onChange(of: service.tasksVersion) {
            refresh()
        }
        .onChange(of: filterText) {
            refresh()
        }
        .onAppear {
            isOnScreen = true
            publishTaskCommandState()
        }
        .onDisappear {
            isOnScreen = false
            commands.publish(\.todoTabVisible, false)
            commands.publish(\.todoSelectionCount, 0)
        }
        // Republishes this view's own visibility, never a blanket `true`:
        // TodoView can stay alive behind another iOS tab, and a count change
        // there must not mark the To-Do tab visible. It still repairs a
        // vault switch where the old view's onDisappear lands after the new
        // view's onAppear.
        .onChange(of: commandTargets.count) {
            commands.publish(\.todoTabVisible, isOnScreen)
            commands.publish(\.todoSelectionCount, commandTargets.count)
        }
        .onChange(of: commands.requestID) {
            guard commands.todoTabVisible,
                  let command = commands.pending, command.scope == .todoSelection else { return }
            performTaskCommand(command)
        }
    }

    private var filterBar: some View {
        HStack(spacing: 8) {
            TextField("Filter — p1  due:today|overdue|week|none  #label  words", text: $filterText)
                .textFieldStyle(.roundedBorder)
            Menu {
                ForEach(savedFilters, id: \.self) { saved in
                    Button(saved) { filterText = saved }
                }
                if !savedFilters.isEmpty {
                    Divider()
                }
                if !filterText.trimmingCharacters(in: .whitespaces).isEmpty,
                   !savedFilters.contains(filterText) {
                    Button("Save Current Filter", systemImage: "plus.circle") {
                        setSavedFilters(savedFilters + [filterText])
                    }
                }
                if savedFilters.contains(filterText) {
                    Button("Delete Saved Filter", systemImage: "trash", role: .destructive) {
                        setSavedFilters(savedFilters.filter { $0 != filterText })
                    }
                }
                if !filterText.isEmpty {
                    Button("Clear Filter", systemImage: "xmark.circle") { filterText = "" }
                }
            } label: {
                Image(systemName: filterText.isEmpty
                    ? "line.3.horizontal.decrease.circle"
                    : "line.3.horizontal.decrease.circle.fill")
            }
            .menuIndicator(.hidden)
            .accessibilityLabel("Saved Filters")
            .accessibilityValue(filterText.isEmpty ? "" : "Filter active")
            .help("Saved filters")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var allFilteredTasks: [TaskRecord] {
        grouped.values.flatMap(\.self)
    }

    /// Every row the list lets you select: the bucketed tasks plus the Next and Someday
    /// sections. Batch actions and Select All use this; Agenda/Matrix keep `allFilteredTasks`.
    private var batchableTasks: [TaskRecord] {
        allFilteredTasks + nextTasks + somedayTasks
    }

    /// Mirrors the Notes sidebar: filter field on top, compact icon strip
    /// (positions match Notes — new to-do where new note sits), then lists.
    private var sidebar: some View {
        VStack(spacing: 0) {
            filterBar
                .padding(.top, 2)
            sidebarActionBar
            sidebarLists
        }
    }

    private var sidebarActionBar: some View {
        HStack(spacing: 4) {
            actionIcon("square.and.pencil", "New To-Do", help: "New to-do (⇧⌘N)") {
                showingQuickAdd = true
            }
            actionIcon("text.badge.plus", "Save Current Filter", help: "Save current filter") {
                let trimmed = filterText.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty, !savedFilters.contains(trimmed) {
                    setSavedFilters(savedFilters + [trimmed])
                }
            }
            actionIcon("checkmark.circle", "Logbook", help: "Open the Logbook") {
                viewModeRaw = ViewMode.log.rawValue
            }
            actionIcon(
                selectionMode ? "checklist.checked" : "checklist.unchecked",
                selectionMode ? "Exit Select Mode" : "Select Multiple",
                help: selectionMode ? "Exit select mode" : "Select multiple to-dos (mass edit/delete)",
                isOn: selectionMode
            ) {
                selectionMode.toggle()
                if !selectionMode {
                    selectedTaskIds = []
                }
            }
            Spacer()
            Menu {
                Toggle("Show Streaks", isOn: $showStreaks)
                Picker("Density", selection: $densityRaw) {
                    ForEach(Density.allCases, id: \.rawValue) { option in
                        Text(option.title).tag(option.rawValue)
                    }
                }
            } label: {
                IconLabel("View Options", systemImage: "rectangle.arrowtriangle.2.inward")
                    .foregroundStyle(.secondary)
            }
            .menuIndicator(.hidden)
            .buttonStyle(.plain)
            .help("Density & streaks")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }

    private func actionIcon(
        _ icon: String, _ title: String, help: String,
        isOn: Bool = false, action: @escaping () -> Void
    ) -> some View {
        IconButton(title, systemImage: icon, help: help, action: action)
            .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    #if os(iOS)
        /// iPhone/iPad: rows are selectable so a compact split view pushes the detail column.
        /// Popping back clears the selection, which is why a second tap on the same row works.
        /// A saved filter always applies here (it does not toggle off as on the Mac): tapping
        /// it navigates to the list, so landing on an unfiltered list would read as a bug.
        /// It is dropped again when the selection leaves it (back to the sidebar, or another
        /// row); the filter menu's Clear Filter removes it sooner.
        private var sidebarLists: some View {
            List(selection: $sidebarSelection) {
                Section("Views") {
                    ForEach(ViewMode.allCases, id: \.self) { mode in
                        Label(mode.rawValue, systemImage: Self.modeIcon(mode))
                            .tag(SidebarItem.mode(mode))
                    }
                }
                if !savedFilters.isEmpty {
                    Section("Saved Filters") {
                        ForEach(savedFilters, id: \.self) { saved in
                            Label(saved, systemImage: "line.3.horizontal.decrease")
                                .tag(SidebarItem.filter(saved))
                        }
                    }
                }
            }
            .onChange(of: sidebarSelection) { old, item in
                // Leaving a saved filter (popping back, or picking a view on iPad) must not leave
                // it applied invisibly — nothing in the sidebar would show why the list is
                // filtered. A filter the user typed or edited since is theirs and stays.
                if case let .filter(previous) = old, filterText == previous {
                    filterText = ""
                }
                switch item {
                case let .mode(mode): viewModeRaw = mode.rawValue
                case let .filter(saved): filterText = saved
                case nil: break
                }
            }
        }
    #else
        private var sidebarLists: some View {
            List {
                Section("Views") {
                    ForEach(ViewMode.allCases, id: \.self) { mode in
                        RowButton(isSelected: viewMode == mode) {
                            viewModeRaw = mode.rawValue
                        } label: {
                            Label(mode.rawValue, systemImage: Self.modeIcon(mode))
                        }
                        .listRowBackground(
                            viewMode == mode ? DS.Colors.selectedFill : Color.clear
                        )
                    }
                }
                if !savedFilters.isEmpty {
                    Section("Saved Filters") {
                        ForEach(savedFilters, id: \.self) { saved in
                            RowButton(isSelected: filterText == saved) {
                                filterText = filterText == saved ? "" : saved
                            } label: {
                                Label(saved, systemImage: "line.3.horizontal.decrease")
                            }
                            .listRowBackground(
                                filterText == saved ? DS.Colors.selectedFill : Color.clear
                            )
                        }
                    }
                }
            }
        }
    #endif

    private static func modeIcon(_ mode: ViewMode) -> String {
        switch mode {
        case .list: "list.bullet"
        case .board: "rectangle.split.3x1"
        case .agenda: "calendar"
        case .matrix: "square.grid.2x2"
        case .log: "checkmark.circle"
        }
    }

    @ViewBuilder private var currentView: some View {
        switch viewMode {
        case .list:
            taskList
        case .board:
            TaskBoardView(grouped: grouped, subtaskProgress: subtaskProgress, actions: alternateViewActions)
        case .agenda:
            TaskAgendaView(tasks: allFilteredTasks, actions: alternateViewActions)
        case .matrix:
            TaskMatrixView(tasks: allFilteredTasks, actions: alternateViewActions)
        case .log:
            logbook
        }
    }

    private var alternateViewActions: TaskRow.Actions {
        TaskRow.Actions(
            toggle: { task in Task { await service.toggle(task) } },
            open: { openDetail($0) },
            openInNote: { openNote($0.noteId, $0.line) },
            reschedule: { task, due in Task { await service.reschedule(task, due: due) } },
            delete: { deleteTasks([$0]) }
        )
    }

    private var taskList: some View {
        List(selection: $selectedTaskIds) {
            if !nextTasks.isEmpty {
                Section {
                    ForEach(nextTasks) { task in
                        row(task).tag(task.id)
                    }
                } header: {
                    Label("Next (\(nextTasks.count))", systemImage: "arrow.right.circle")
                        .foregroundStyle(.green)
                }
            }
            ForEach(Self.sections, id: \.0) { bucket, title, icon in
                if let tasks = grouped[bucket], !tasks.isEmpty {
                    Section {
                        ForEach(tasks) { task in
                            row(task).tag(task.id)
                            // Nested subtasks show inline, indented — hiding
                            // them entirely read as "tasks disappeared"
                            // (user-reported).
                            ForEach(subtasksByParent[task.id] ?? []) { subtask in
                                subtaskRow(subtask)
                            }
                        }
                    } header: {
                        Label(title, systemImage: icon)
                            .foregroundStyle(bucket == .overdue ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    }
                }
            }
            if !somedayTasks.isEmpty {
                Section {
                    DisclosureGroup(isExpanded: $somedayExpanded) {
                        ForEach(somedayTasks) { task in
                            row(task).tag(task.id)
                        }
                    } label: {
                        Label("Someday (\(somedayTasks.count))", systemImage: "tray")
                            .foregroundStyle(.secondary)
                            .selectionDisabled(true)
                    }
                }
            }
        }
        #if os(macOS)
        // A6 focus-scoped keys, on the List itself and before the batch bar's
        // inset, so Space on a focused batch-bar button (Full Keyboard Access)
        // presses that button instead of completing the selection.
        // Fallbacks if the device check shows a key not arriving:
        // Space/Return -> delete these two lines and `handleListKey` (⌘↩ / ⌘O remain);
        // ⌫ -> replace `.onDeleteCommand` with `.onKeyPress(.delete) { handleListKey(.taskDelete) }`.
        .onKeyPress(.space) { handleListKey(.taskComplete) }
        .onKeyPress(.return) { handleListKey(.taskOpen) }
        .onDeleteCommand { performTaskCommand(.taskDelete) }
        #endif
        .overlay {
            if grouped.values.allSatisfy(\.isEmpty), nextTasks.isEmpty, somedayTasks.isEmpty {
                ContentUnavailableView(
                    "No Open Tasks",
                    systemImage: "checklist",
                    description: Text("Write - [ ] anywhere in a note and it appears here.")
                )
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selectionMode || selectedTaskIds.count > 1 {
                batchBar
            }
        }
    }

    private func toggleSelection(_ id: String) {
        if selectedTaskIds.contains(id) {
            selectedTaskIds.remove(id)
        } else {
            selectedTaskIds.insert(id)
        }
    }

    /// Superlist-style bulk actions over the ⌘-click selection.
    private var batchBar: some View {
        HStack(spacing: 12) {
            Text("\(selectedTaskIds.count) selected")
                .font(.callout.weight(.medium))
            Button("Select All") {
                selectedTaskIds = Set(batchableTasks.map(\.id))
            }
            .disabled(selectedTaskIds.count == batchableTasks.count)
            Button("Complete", systemImage: "checkmark.circle") {
                batch { await service.toggle($0) }
            }
            Menu("Priority") {
                ForEach(1 ... 4, id: \.self) { level in
                    Button("P\(level)") {
                        batch { await service.setPriority($0, priority: level) }
                    }
                }
                Button("Clear") { batch { await service.setPriority($0, priority: nil) } }
            }
            Menu("Due") {
                Button("Today") {
                    batch { await service.reschedule($0, due: Self.todayISO()) }
                }
                Button("Tomorrow") {
                    batch { await service.reschedule($0, due: Self.tomorrowISO()) }
                }
                Button("Clear") {
                    batch { await service.reschedule($0, due: nil) }
                }
            }
            Button("Delete", systemImage: "trash", role: .destructive) {
                deleteTasks(batchableTasks.filter { selectedTaskIds.contains($0.id) })
            }
            Spacer()
            Button("Done") {
                selectedTaskIds = []
                selectionMode = false
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func batch(_ operation: @escaping (TaskRecord) async -> Void) {
        let targets = batchableTasks.filter { selectedTaskIds.contains($0.id) }
        selectedTaskIds = []
        Task {
            for task in targets {
                await operation(task)
            }
        }
    }

    /// The one way tasks are deleted from this view (row menu, swipe, batch bar, keyboard).
    /// More than one asks first; every delete offers Undo.
    private func deleteTasks(_ tasks: [TaskRecord]) {
        guard !tasks.isEmpty else { return }
        if tasks.count > 1 {
            pendingBatchDelete = tasks
        } else {
            performDelete(tasks)
        }
    }

    private func performDelete(_ tasks: [TaskRecord]) {
        // Bottom-up inside each note, so an earlier delete never shifts a later task's line.
        let ordered = tasks.sorted { ($0.noteId, $0.line) > ($1.noteId, $1.line) }
        selectedTaskIds.subtract(tasks.map(\.id))
        Task {
            var deleted: [DeletedTask] = []
            for task in ordered {
                if let receipt = await service.deleteTask(task) {
                    deleted.append(receipt)
                }
            }
            guard !deleted.isEmpty else {
                undoCenter.show(
                    "Couldn't delete: the note changed. Try again.",
                    systemImage: "exclamationmark.triangle", isError: true
                )
                return
            }
            undoCenter.show(
                Self.deletedMessage(deleted, requested: tasks.count),
                systemImage: "trash", actionTitle: "Undo"
            ) {
                await restoreDeleted(deleted)
            }
        }
    }

    /// Last deleted, first restored: each receipt's index is valid again once the ones
    /// deleted after it are back.
    private func restoreDeleted(_ deleted: [DeletedTask]) async {
        var failed: [DeletedTask] = []
        var appended = 0
        for item in deleted.reversed() {
            switch await service.restoreDeletedTask(item) {
            case .restored(.appended): appended += 1
            case .restored: break
            case .failed: failed.append(item)
            }
        }
        if !failed.isEmpty {
            let retry = Array(failed.reversed())
            undoCenter.show(
                Self.restoreFailedMessage(failed.count),
                systemImage: "exclamationmark.triangle", actionTitle: "Try Again", isError: true
            ) {
                await restoreDeleted(retry)
            }
        } else {
            undoCenter.show(
                Self.restoredMessage(deleted, appended: appended), systemImage: "arrow.uturn.backward"
            )
        }
    }

    private static func quotedTitle(_ item: DeletedTask) -> String {
        let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return "\u{201C}\(title.isEmpty ? "untitled task" : title)\u{201D}"
    }

    private static func deletedMessage(_ deleted: [DeletedTask], requested: Int) -> String {
        if deleted.count == 1, let item = deleted.first {
            let nested = item.removed.lines.count - 1
            if nested > 0 {
                return "Deleted \(quotedTitle(item)) and \(nested) nested line\(nested == 1 ? "" : "s")"
            }
            return "Deleted \(quotedTitle(item))"
        }
        if deleted.count < requested {
            return "Deleted \(deleted.count) of \(requested) tasks"
        }
        return "Deleted \(deleted.count) tasks"
    }

    private static func restoredMessage(_ deleted: [DeletedTask], appended: Int) -> String {
        if deleted.count == 1, let item = deleted.first {
            if appended > 0 {
                return "Restored. The note had changed, so the task is at the end of it."
            }
            return "Restored \(quotedTitle(item))"
        }
        if appended > 0 {
            return "Restored \(deleted.count) tasks. \(appended) went to the end of their notes "
                + "because the notes had changed."
        }
        return "Restored \(deleted.count) tasks"
    }

    private static func restoreFailedMessage(_ count: Int) -> String {
        "Couldn't restore \(count) task\(count == 1 ? "" : "s"): the note is missing or locked."
    }

    /// Things-style Logbook: completed tasks grouped by day, newest first.
    /// Unchecking here reopens the task (and strips its ✅ token).
    private var logbook: some View {
        let completed = service.completedTasks()
        let byDay = Dictionary(grouping: completed) { $0.completedDay ?? "Unknown" }
            .sorted { $0.key > $1.key }
        return List {
            ForEach(byDay, id: \.0) { day, tasks in
                Section(DueDateText.dayHeading(iso: day) ?? day) {
                    ForEach(tasks) { task in
                        TaskRow(
                            task: task,
                            style: .completed,
                            noteName: noteName(task.noteId),
                            actions: TaskRow.Actions(
                                toggle: { task in Task { await service.toggle(task) } },
                                openInNote: { openNote($0.noteId, $0.line) }
                            )
                        )
                    }
                }
            }
        }
        .overlay {
            if completed.isEmpty {
                ContentUnavailableView(
                    "Nothing Logged Yet",
                    systemImage: "checkmark.circle",
                    description: Text("Completed tasks appear here, grouped by day.")
                )
            }
        }
    }

    private var quickAddSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Quick Add")
                .font(.headline)
            TextField("email dean tomorrow p1 #admin", text: $quickAddText)
                .textFieldStyle(.roundedBorder)
                .onSubmit { submitQuickAdd() }
            Picker("Add to", selection: $quickAddDestination) {
                Text("Inbox").tag("Inbox.md")
                ForEach(service.projects(), id: \.id) { project in
                    Text(project.title).tag(project.id)
                }
            }
            Text("Natural dates work (tomorrow, friday, jul 20) — or tokens: >date  !p1–p4  #label  &every 3 days")
                .font(.caption)
                .foregroundStyle(.secondary)
            if quickAddFailed {
                Text("Couldn't add this task. The note may not be downloaded yet; try again in a moment.")
                    .font(.callout)
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) {
                    showingQuickAdd = false
                    quickAddText = ""
                    quickAddFailed = false
                }
                Button("Add Task") { submitQuickAdd() }
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        addingQuickTask || quickAddText.trimmingCharacters(in: .whitespaces).isEmpty
                    )
            }
        }
        .padding(20)
        .sheetFrame(minWidth: 420)
        .presentationDetents([.medium, .large])
    }

    /// The sheet closes once the task is saved. If it can't be, it stays open with the text.
    private func submitQuickAdd() {
        let input = quickAddText
        let destination = quickAddDestination
        guard !addingQuickTask, !input.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        addingQuickTask = true
        quickAddFailed = false
        Task {
            let added = if destination == "Inbox.md" {
                await service.quickAdd(input)
            } else {
                await service.addTask(to: destination, input: input)
            }
            addingQuickTask = false
            quickAddFailed = !added
            if added {
                showingQuickAdd = false
                quickAddText = ""
            }
        }
    }

    /// Strike + fade in place (~0.4s), then write the toggle; the reindex
    /// removes the row with a standard list animation.
    /// macOS: dedicated window (user request, Todoist-style); iOS: sheet.
    private func openDetail(_ task: TaskRecord) {
        #if os(macOS)
            openWindow(id: "task-detail", value: task.id)
        #else
            detailTaskId = task.id
        #endif
    }

    private func completeWithFade(_ task: TaskRecord) {
        guard !completingIds.contains(task.id) else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            _ = completingIds.insert(task.id)
        }
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            await service.toggle(task)
            completingIds.remove(task.id)
        }
    }

    private var streakChip: some View {
        let stats = Streaks.compute(
            completedDays: service.completedTasks().compactMap(\.completedDay)
        )
        return Text("\(stats.doneToday) done today · \(stats.streakDays)-day streak")
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(.quaternary.opacity(0.5), in: Capsule())
    }

    private func refresh() {
        let filter = TaskFilter.parse(filterText)
        let labels = service.taskLabels()
        let tasks = service.openTasks().filter { task in
            filter.isEmpty || filter.matches(
                text: task.text, noteId: task.noteId, dueDate: task.dueDate,
                priority: task.priority, labels: labels[task.id] ?? [],
                assignee: task.assignee, kind: task.kind
            )
        }
        nextTasks = tasks.filter { $0.kind == "next" }
        somedayTasks = tasks.filter { $0.kind == "someday" }
        let active = tasks.filter { $0.kind != "next" && $0.kind != "someday" }
        grouped = Dictionary(grouping: active) {
            SmartBuckets.bucket(dueDate: $0.dueDate, startDate: $0.startDate)
        }
        subtaskProgress = service.subtaskProgress()
        taskLabels = service.taskLabels()
        subtasksByParent = service.openSubtasksByParent()
    }

    private func subtaskRow(_ subtask: TaskRecord) -> some View {
        TaskRow(
            task: subtask,
            style: .subtask,
            actions: TaskRow.Actions(
                toggle: { task in Task { await service.toggle(task) } },
                open: { openDetail($0) }
            )
        )
        .padding(.leading, 34)
        .selectionDisabled(true)
    }

    private func row(_ task: TaskRecord) -> some View {
        let selected = selectedTaskIds.contains(task.id)
        return TaskRow(
            task: task,
            style: .list,
            labels: taskLabels[task.id] ?? [],
            progress: subtaskProgress[task.id],
            noteName: noteName(task.noteId),
            isCompleting: completingIds.contains(task.id),
            isSelected: selectionMode ? selected : nil,
            usesCompactFont: density == .compact,
            showsMeta: density.showsMetaLine,
            verticalPadding: density.rowPadding,
            menuExtras: AnyView(moveToProjectMenu(task)),
            actions: TaskRow.Actions(
                toggle: { completeWithFade($0) },
                open: { openDetail($0) },
                openInNote: { openNote($0.noteId, $0.line) },
                reschedule: { task, due in Task { await service.reschedule(task, due: due) } },
                delete: { deleteTasks([$0]) },
                select: { toggleSelection($0.id) }
            )
        )
        .listRowBackground(
            selectionMode && selected ? DS.Colors.selectedFill : Color.clear
        )
    }

    private func moveToProjectMenu(_ task: TaskRecord) -> some View {
        Menu("Move to Project") {
            ForEach(service.projects().filter { $0.id != task.noteId }, id: \.id) { project in
                Button(project.title) {
                    Task { _ = await service.moveTask(task, toNote: project.id) }
                }
            }
            Divider()
            if task.noteId != "Inbox.md" {
                Button("Inbox") {
                    Task { _ = await service.moveTask(task, toNote: "Inbox.md") }
                }
            }
        }
    }

    static func todayISO(calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    static func tomorrowISO(calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        return formatter.string(from: tomorrow)
    }

    private func noteName(_ noteId: String) -> String {
        URL(fileURLWithPath: noteId).deletingPathExtension().lastPathComponent
    }

    // MARK: - Task-menu commands (A6)

    /// The selected tasks a Task-menu command acts on. Empty outside the list
    /// view and while Quick Add is up, so the menu disables itself.
    private var commandTargets: [TaskRecord] {
        guard viewMode == .list, !showingQuickAdd else { return [] }
        return batchableTasks.filter { selectedTaskIds.contains($0.id) }
    }

    private func publishTaskCommandState() {
        commands.publish(\.todoTabVisible, true)
        commands.publish(\.todoSelectionCount, commandTargets.count)
    }

    private func performTaskCommand(_ command: ShellCommand) {
        #if os(macOS)
            // The menu bar is global. Skip when the Task window or Settings is key;
            // a sheet (the command palette) or the vault window may send.
            if let key = NSApp.keyWindow, !key.isSheet, key.titleVisibility != .hidden {
                return
            }
        #endif
        let targets = commandTargets
        guard !targets.isEmpty else { return }
        switch command {
        case .taskComplete: completeTasks(targets)
        case .taskOpen:
            if targets.count == 1 {
                openDetail(targets[0])
            }
        case .taskDueToday: rescheduleTasks(targets, due: Self.todayISO())
        case .taskDueTomorrow: rescheduleTasks(targets, due: Self.tomorrowISO())
        case .taskDelete: deleteTasks(targets)
        default: break
        }
    }

    #if os(macOS)
        private func handleListKey(_ command: ShellCommand) -> KeyPress.Result {
            let count = commandTargets.count
            guard command == .taskOpen ? count == 1 : count > 0 else { return .ignored }
            performTaskCommand(command)
            return .handled
        }
    #endif

    /// Fade all, then write one at a time: two toggles in the same note must
    /// not overlap (same rule as `batch`).
    private func completeTasks(_ tasks: [TaskRecord]) {
        let pending = tasks.filter { !completingIds.contains($0.id) }
        guard !pending.isEmpty else { return }
        withAnimation(.easeOut(duration: 0.15)) {
            completingIds.formUnion(pending.map(\.id))
        }
        selectedTaskIds.subtract(pending.map(\.id))
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            for task in pending {
                await service.toggle(task)
                completingIds.remove(task.id)
            }
        }
    }

    private func rescheduleTasks(_ tasks: [TaskRecord], due: String) {
        Task {
            for task in tasks {
                await service.reschedule(task, due: due)
            }
        }
    }
}
