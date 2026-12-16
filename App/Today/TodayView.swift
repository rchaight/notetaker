#if os(iOS)
    import CalendarKit
    import DesignKit
    import EventKit
    import IndexKit
    import SwiftUI
    import TaskEngine

    /// The iPhone Today tab (spec ux-phase3/03): the shown day's events with a now-line, overdue
    /// and due tasks as Track A's `TaskRow`, the daily note, and a collapsed look at tomorrow.
    /// Composition is the pure `TodayModel`; this view only reads the index and EventKit and
    /// never scans the vault.
    struct TodayView: View {
        let service: VaultIndexService
        let extrasStore: TaskExtrasStore
        let notesModel: NotesModel
        /// AppShell bumps it when the Today tab is re-tapped.
        var resetSignal = 0
        /// AppShell: open a note (and line) and switch to the Notes tab.
        var openNote: (String, Int?) -> Void
        /// AppShell: open (creating when missing) that day's note and switch to the Notes tab.
        var openDailyNote: (Date) -> Void

        /// Relative, so "today" follows midnight by itself.
        @State private var dayOffset = 0
        @State private var model: TodayModel?
        @State private var shownDay = Date()
        /// The live records behind the model's tasks. A task is always looked up by its id here,
        /// never by its position in a list.
        @State private var recordsById: [String: TaskRecord] = [:]
        @State private var labelsById: [String: [String]] = [:]
        @State private var completingIds: Set<String> = []
        @State private var tomorrowExpanded = false
        /// Today's own Quick Add state; deliberately not shared with the Tasks tab.
        @State private var showingQuickAdd = false
        @State private var quickAddDestination = "Inbox.md"
        @State private var detailTaskId: String?
        @State private var expandedEventIds: Set<String> = []
        @ScaledMetric(relativeTo: .callout) private var timeColumnWidth: CGFloat = 96
        @Environment(\.scenePhase) private var scenePhase
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize

        var body: some View {
            NavigationStack {
                List {
                    if let model {
                        headerSection(model)
                        dailyNoteSection(model)
                        scheduleSection(model)
                        if !model.overdue.isEmpty {
                            Section("Overdue") {
                                taskRows(model.overdue, style: .list)
                            }
                        }
                        dueSection(model)
                        if let tomorrow = model.tomorrow {
                            Section {
                                tomorrowGroup(tomorrow)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
                .navigationTitle("Today")
                .settingsButton()
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("New Task", systemImage: "plus") { showingQuickAdd = true }
                    }
                }
            }
            .sheet(isPresented: $showingQuickAdd) {
                QuickAddSheet(
                    service: service, isPresented: $showingQuickAdd, destination: $quickAddDestination
                )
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
                reload()
                // Cold start: the database opens before the first scan ends, so last session's
                // tasks show within half a second. Only reads the index.
                while service.state == .starting, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(500))
                    if Task.isCancelled {
                        break
                    }
                    reload()
                }
            }
            .task {
                for await _ in NotificationCenter.default.notifications(named: .EKEventStoreChanged) {
                    reload()
                }
            }
            .task {
                for await _ in NotificationCenter.default.notifications(named: .NSCalendarDayChanged) {
                    reload()
                }
            }
            .onChange(of: service.state) { reload() }
            .onChange(of: service.tasksVersion) { reload() }
            .onChange(of: notesModel.lastRefresh) { reload() }
            .onChange(of: dayOffset) { reload() }
            .onChange(of: resetSignal) { dayOffset = 0 }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    reload()
                }
            }
        }

        // MARK: Sections

        private func headerSection(_ model: TodayModel) -> some View {
            Section {
                VStack(spacing: DS.Spacing.s) {
                    HStack(spacing: DS.Spacing.s) {
                        IconButton("Previous day", systemImage: "chevron.left", tint: Color.accentColor) {
                            dayOffset -= 1
                        }
                        VStack(spacing: DS.Spacing.xxs) {
                            Text(shownDay, format: .dateTime.weekday(.wide).month(.wide).day())
                                .font(DS.Typography.pageTitle)
                                .lineLimit(2)
                                .minimumScaleFactor(0.7)
                                .multilineTextAlignment(.center)
                                .accessibilityAddTraits(.isHeader)
                            Text(caption(model))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        IconButton("Next day", systemImage: "chevron.right", tint: Color.accentColor) {
                            dayOffset += 1
                        }
                    }
                    if dayOffset != 0 {
                        Button("Back to Today") { dayOffset = 0 }
                            .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .listRowBackground(Color.clear)
        }

        private func caption(_ model: TodayModel) -> String {
            if service.state == .starting {
                return "Updating…"
            }
            let summary = model.summary
            var text = "\(Self.count(summary.eventsRemaining, "event")) · \(Self.count(summary.tasksOpen, "task"))"
            if summary.overdueCount > 0 {
                text += " · \(summary.overdueCount) overdue"
            }
            return text
        }

        private static func count(_ n: Int, _ noun: String) -> String {
            "\(n) \(noun)\(n == 1 ? "" : "s")"
        }

        private func dailyNoteSection(_ model: TodayModel) -> some View {
            let verb = model.dailyNoteExists ? "Open" : "Create"
            let text: String
            if model.isToday {
                text = "\(verb) today's note"
            } else {
                let short = shownDay.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                text = "\(verb) note for \(short)"
            }
            return Section {
                Button {
                    openDailyNote(shownDay)
                } label: {
                    Label(text, systemImage: "note.text")
                }
            }
        }

        private func scheduleSection(_ model: TodayModel) -> some View {
            Section("Schedule") {
                switch model.availability {
                case .notRequested:
                    Button("Connect Calendars…", systemImage: "calendar.badge.plus") {
                        Task {
                            _ = await CalendarService.requestAccess()
                            reload()
                        }
                    }
                case .denied:
                    Text("Allow Notetaker in Settings › Privacy & Security › Calendars.")
                        .foregroundStyle(.secondary)
                case .noCalendarsIncluded:
                    Text("No calendars included — pick them in Settings › Calendar.")
                        .foregroundStyle(.secondary)
                case .granted:
                    if model.allDayEvents.isEmpty, model.timeline.allSatisfy({ !$0.isEvent }) {
                        Text(model.isToday ? "No events today" : "No events")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.allDayEvents) { event in
                        eventRow(event, isCurrent: false, isPast: false)
                    }
                    ForEach(model.timeline) { item in
                        switch item.kind {
                        case let .event(event, isCurrent, isPast):
                            eventRow(event, isCurrent: isCurrent, isPast: isPast)
                        case .nowMarker:
                            nowMarker
                        }
                    }
                }
            }
        }

        private var nowMarker: some View {
            HStack(spacing: DS.Spacing.s) {
                Text("now")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                Rectangle()
                    .fill(Color.accentColor)
                    .frame(height: 1)
            }
            .accessibilityHidden(true)
        }

        private func dueSection(_ model: TodayModel) -> some View {
            let title = if model.isToday {
                "Due Today"
            } else {
                "Due " + (DueDateText.dayHeading(iso: model.dayKey) ?? "this day")
            }
            return Section(title) {
                if model.dueToday.isEmpty {
                    if service.state == .starting {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel("Loading tasks")
                    } else {
                        Text(model.isToday ? "Nothing due today" : "Nothing due this day")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    taskRows(model.dueToday, style: .list)
                }
            }
        }

        private func tomorrowGroup(_ tomorrow: TodayModel.TomorrowPreview) -> some View {
            let caption = if tomorrow.events.isEmpty, tomorrow.tasks.isEmpty {
                "Nothing scheduled"
            } else {
                "\(Self.count(tomorrow.events.count, "event")) · \(Self.count(tomorrow.tasks.count, "task"))"
            }
            return DisclosureGroup(isExpanded: $tomorrowExpanded) {
                ForEach(tomorrow.events.prefix(3)) { event in
                    compactEventRow(event)
                }
                if tomorrow.events.count > 3 {
                    Text("+\(tomorrow.events.count - 3) more")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                taskRows(tomorrow.tasks, style: .compact)
                Button("Show Tomorrow") { dayOffset = 1 }
            } label: {
                VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                    Text("Tomorrow")
                        .font(.headline)
                    Text(caption)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }

        // MARK: Event rows

        private func timeText(_ e: CalendarEvent) -> String {
            if e.allDay {
                return "All day"
            }
            let t = Date.FormatStyle(time: .shortened)
            return "\(e.start.formatted(t)) – \(e.end.formatted(t))"
        }

        private func spokenTime(_ e: CalendarEvent) -> String {
            if e.allDay {
                return "All day"
            }
            let t = Date.FormatStyle(time: .shortened)
            return "\(e.start.formatted(t)) to \(e.end.formatted(t))"
        }

        private func eventRow(_ e: CalendarEvent, isCurrent: Bool, isPast: Bool) -> some View {
            let expanded = expandedEventIds.contains(e.id)
            let stacked = dynamicTypeSize.isAccessibilitySize
            let canceled = e.status == .canceled
            let time = Text(timeText(e))
                .font(.callout)
                .monospacedDigit()
                .foregroundStyle(.secondary)
            var spoken = "\(spokenTime(e)), \(e.title)"
            if let location = e.location {
                spoken += ", \(location)"
            }
            if isCurrent {
                spoken += ", now"
            }
            if canceled {
                spoken += ", canceled"
            }
            var details: [String] = []
            if let organizer = e.organizer {
                details.append("Organizer: \(organizer)")
            }
            if !e.attendees.isEmpty {
                details.append("Attendees: \(e.attendees.joined(separator: ", "))")
            }
            details.append("Calendar: \(e.calendarTitle)")
            details.append("Status: \(e.status.rawValue)")
            let toggle: @MainActor () -> Void = {
                if !expandedEventIds.insert(e.id).inserted {
                    expandedEventIds.remove(e.id)
                }
            }
            return RowButton(action: toggle) {
                VStack(alignment: .leading, spacing: DS.Spacing.xs) {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: DS.Radius.marker)
                            .fill(Color(hex: e.calendarColorHex) ?? .accentColor)
                            .frame(width: 3, height: 28)
                        if !stacked {
                            time.frame(width: timeColumnWidth, alignment: .trailing)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            if stacked {
                                time
                            }
                            Text(e.title)
                                .font(.body)
                                .strikethrough(canceled)
                                .foregroundStyle(canceled || isPast ? .secondary : .primary)
                            Text(e.location ?? e.calendarTitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    if expanded {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(details, id: \.self) { Text($0) }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.leading, stacked ? 13 : timeColumnWidth + 23)
                    }
                }
                .fontWeight(isCurrent ? .semibold : .regular)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityValue(expanded ? "Expanded. " + details.joined(separator: ". ") : "Collapsed")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { toggle() }
            .listRowBackground(isCurrent ? DS.Colors.currentFill : nil)
        }

        /// A tomorrow-preview event: time + title only, not interactive.
        private func compactEventRow(_ e: CalendarEvent) -> some View {
            HStack(spacing: DS.Spacing.s) {
                RoundedRectangle(cornerRadius: DS.Radius.marker)
                    .fill(Color(hex: e.calendarColorHex) ?? .accentColor)
                    .frame(width: 3, height: 20)
                Text(timeText(e))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(e.title)
                    .font(.callout)
                    .lineLimit(2)
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(spokenTime(e)), \(e.title)")
        }

        // MARK: Task rows

        private func taskRows(_ tasks: [TodayTask], style: TaskRow.Style) -> some View {
            ForEach(tasks) { task in
                if let record = recordsById[task.id] {
                    TaskRow(
                        task: record, style: style,
                        labels: labelsById[record.id] ?? [],
                        noteName: NotesModel.noteTitle(ofPath: record.noteId),
                        isCompleting: completingIds.contains(record.id),
                        actions: TaskRow.Actions(
                            toggle: { complete($0) },
                            open: { detailTaskId = $0.id },
                            openInNote: { openNote($0.noteId, $0.line) },
                            reschedule: { record, day in
                                Task {
                                    await service.reschedule(record, due: day)
                                    Haptics.play(.impact)
                                }
                            }
                        )
                    )
                }
            }
        }

        /// Same shape as `TodoView.completeWithFade`: dim, wait, write the line, tick.
        private func complete(_ record: TaskRecord) {
            guard !completingIds.contains(record.id) else { return }
            if reduceMotion {
                completingIds.insert(record.id)
            } else {
                withAnimation(.easeOut(duration: 0.15)) {
                    _ = completingIds.insert(record.id)
                }
            }
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                await service.toggle(record)
                Haptics.play(.success)
                completingIds.remove(record.id)
            }
        }

        // MARK: Loading

        /// Synchronous and main-actor: a cheap index read plus (when granted) one or two days of
        /// EventKit. Never scans the vault.
        private func reload() {
            let now = Date()
            let cal = Calendar.current
            let day = TodayModel.day(offset: dayOffset, from: now, calendar: cal)
            let dayKey = DayKey.string(for: day, calendar: cal)
            let isToday = dayOffset == 0

            let availability: CalendarAvailability = switch CalendarService.accessState() {
            case .notRequested: .notRequested
            case .denied: .denied
            case .granted: CalendarService.includedCalendars().isEmpty ? .noCalendarsIncluded : .granted
            }
            var events: [CalendarEvent] = []
            if availability == .granted {
                let span = isToday ? 2 : 1
                let end = cal.date(byAdding: .day, value: span, to: day) ?? day.addingTimeInterval(86400)
                events = CalendarService.events(from: day, to: end)
            }

            // Duplicate ids must not trap or double a row: keep the first record per id.
            var records: [String: TaskRecord] = [:]
            var ordered: [TaskRecord] = []
            for record in service.openTasks() where record.kind != "next" && record.kind != "someday" {
                if records[record.id] == nil {
                    records[record.id] = record
                    ordered.append(record)
                }
            }
            let tomorrowKey = SmartBuckets.isoDay(offsetFromToday: 1, today: now, calendar: cal)
            var tasks: [TodayTask] = []
            // Undated tasks never show on Today; skip them before the per-task date work.
            for r in ordered where r.dueDate != nil {
                let bucket: TodayTask.Bucket
                if isToday {
                    switch SmartBuckets.bucket(
                        dueDate: r.dueDate, startDate: r.startDate, today: now, calendar: cal
                    ) {
                    case .overdue: bucket = .overdue
                    case .today: bucket = .dueToday
                    default:
                        guard r.dueDate == tomorrowKey else { continue }
                        bucket = .dueTomorrow
                    }
                } else {
                    guard r.dueDate == dayKey else { continue }
                    bucket = .dueToday
                }
                tasks.append(TodayTask(
                    id: r.id, noteId: r.noteId, line: r.line, text: r.text, priority: r.priority,
                    dueDay: r.dueDate, bucket: bucket, kind: r.kind, assignee: r.assignee,
                    isRecurring: r.recurrence != nil
                ))
            }

            recordsById = records
            labelsById = service.taskLabels()
            shownDay = day
            model = TodayModel.build(TodayInput(
                date: day, now: now, calendar: cal, events: events, availability: availability,
                tasks: tasks, dailyNoteExists: notesModel.notesById["Daily/\(dayKey).md"] != nil
            ))
        }
    }

    private extension TodayModel.TimelineItem {
        var isEvent: Bool {
            if case .event = kind {
                return true
            }
            return false
        }
    }
#endif
