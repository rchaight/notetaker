import Foundation

public struct TodayTask: Identifiable, Equatable, Sendable {
    /// Decided by the app (SmartBuckets). `dueToday` means "due on the day being shown".
    public enum Bucket: Sendable, Equatable { case overdue, dueToday, dueTomorrow }

    public let id: String
    public let noteId: String
    public let line: Int
    public let text: String
    /// 1 highest ... 4.
    public let priority: Int?
    /// "yyyy-MM-dd".
    public let dueDay: String?
    public let bucket: Bucket
    /// "discuss"/"waiting"/nil — display only.
    public let kind: String?
    public let assignee: String?
    public let isRecurring: Bool
    /// A time block for this task on the shown day. Always nil in Phase 3; Track D1 fills it
    /// and places the task on the timeline. `TodayModel.build` ignores both today.
    public let start: Date?
    public let end: Date?

    public init(
        id: String, noteId: String, line: Int, text: String, priority: Int?, dueDay: String?,
        bucket: Bucket, kind: String?, assignee: String?, isRecurring: Bool,
        start: Date? = nil, end: Date? = nil
    ) {
        self.id = id
        self.noteId = noteId
        self.line = line
        self.text = text
        self.priority = priority
        self.dueDay = dueDay
        self.bucket = bucket
        self.kind = kind
        self.assignee = assignee
        self.isRecurring = isRecurring
        self.start = start
        self.end = end
    }
}

public enum CalendarAvailability: Sendable, Equatable {
    case granted, denied, notRequested, noCalendarsIncluded
}

public struct TodayInput: Sendable {
    /// The day being shown (any instant in it).
    public var date: Date
    /// For the now-line and "current" flags.
    public var now: Date
    public var calendar: Calendar
    /// Whatever overlaps the shown day (and the next one, when the shown day is today);
    /// the model re-filters.
    public var events: [CalendarEvent]
    public var availability: CalendarAvailability
    public var tasks: [TodayTask]
    public var dailyNoteExists: Bool

    public init(
        date: Date, now: Date, calendar: Calendar, events: [CalendarEvent],
        availability: CalendarAvailability, tasks: [TodayTask], dailyNoteExists: Bool
    ) {
        self.date = date
        self.now = now
        self.calendar = calendar
        self.events = events
        self.availability = availability
        self.tasks = tasks
        self.dailyNoteExists = dailyNoteExists
    }
}

public struct TodayModel: Equatable, Sendable {
    public struct TimelineItem: Identifiable, Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            case event(CalendarEvent, isCurrent: Bool, isPast: Bool)
            case nowMarker
        }

        /// Event id, or "now".
        public let id: String
        public let kind: Kind

        public init(id: String, kind: Kind) {
            self.id = id
            self.kind = kind
        }
    }

    public struct Summary: Equatable, Sendable {
        public let eventsRemaining: Int
        public let tasksOpen: Int
        public let overdueCount: Int

        public init(eventsRemaining: Int, tasksOpen: Int, overdueCount: Int) {
            self.eventsRemaining = eventsRemaining
            self.tasksOpen = tasksOpen
            self.overdueCount = overdueCount
        }
    }

    public struct TomorrowPreview: Equatable, Sendable {
        public let dayKey: String
        /// Everything overlapping tomorrow, `AgendaBuilder` order.
        public let events: [CalendarEvent]
        /// Bucket `.dueTomorrow`; priority asc (nil last), noteId, line.
        public let tasks: [TodayTask]

        public init(dayKey: String, events: [CalendarEvent], tasks: [TodayTask]) {
            self.dayKey = dayKey
            self.events = events
            self.tasks = tasks
        }
    }

    public let dayKey: String
    /// Whole days from `now`'s day to `date`'s day; 0 = today.
    public let dayOffset: Int
    public let isToday: Bool
    public let availability: CalendarAvailability
    /// Sorted by title, id.
    public let allDayEvents: [CalendarEvent]
    /// Timed events by (start, title, id); a `.nowMarker` is inserted before the first event
    /// whose start is after now, or appended, only when `isToday`.
    public let timeline: [TimelineItem]
    /// Priority asc (nil last), dueDay asc, noteId, line.
    public let overdue: [TodayTask]
    /// Priority asc (nil last), noteId, line.
    public let dueToday: [TodayTask]
    /// Non-nil only when `isToday`.
    public let tomorrow: TomorrowPreview?
    /// "Daily/<dayKey>.md".
    public let dailyNoteId: String
    public let dailyNoteExists: Bool
    public let summary: Summary

    /// Start of the day `offset` days from `now`'s day (calendar arithmetic, not 86 400 s).
    public static func day(offset: Int, from now: Date, calendar: Calendar) -> Date {
        let start = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: offset, to: start) ?? start
    }

    public static func build(_ input: TodayInput) -> TodayModel {
        let cal = input.calendar
        let now = input.now
        let dayStart = cal.startOfDay(for: input.date)
        let nextStart = cal.date(byAdding: .day, value: 1, to: dayStart) ?? dayStart
        let afterNext = cal.date(byAdding: .day, value: 1, to: nextStart) ?? nextStart
        let dayKey = DayKey.string(for: dayStart, calendar: cal)
        let offset = cal.dateComponents(
            [.day], from: cal.startOfDay(for: now), to: dayStart
        ).day ?? 0
        let isToday = offset == 0

        let shown = AgendaBuilder
            .events(input.events, overlapping: dayStart, nextStart, calendar: cal)
            .sorted(by: AgendaBuilder.agendaOrder)
        let allDay = shown.filter(\.allDay)
        let timed = shown.filter { !$0.allDay }

        var timeline: [TimelineItem] = []
        var markerPlaced = !isToday
        for e in timed {
            if !markerPlaced, e.start > now {
                timeline.append(TimelineItem(id: "now", kind: .nowMarker))
                markerPlaced = true
            }
            let current = isToday && e.start <= now && now < e.end
            let past = isToday && e.end <= now
            timeline.append(TimelineItem(
                id: e.id, kind: .event(e, isCurrent: current, isPast: past)
            ))
        }
        if !markerPlaced {
            timeline.append(TimelineItem(id: "now", kind: .nowMarker))
        }

        func prio(_ t: TodayTask) -> Int {
            t.priority ?? Int.max
        }
        // Another day has no Overdue section; ignore `.overdue` tasks defensively.
        let overdue = input.tasks.filter { isToday && $0.bucket == .overdue }.sorted {
            (prio($0), $0.dueDay ?? "", $0.noteId, $0.line)
                < (prio($1), $1.dueDay ?? "", $1.noteId, $1.line)
        }
        let byPriority: (TodayTask, TodayTask) -> Bool = {
            (prio($0), $0.noteId, $0.line) < (prio($1), $1.noteId, $1.line)
        }
        let dueToday = input.tasks.filter { $0.bucket == .dueToday }.sorted(by: byPriority)

        var tomorrow: TomorrowPreview?
        if isToday {
            let events = AgendaBuilder
                .events(input.events, overlapping: nextStart, afterNext, calendar: cal)
                .sorted(by: AgendaBuilder.agendaOrder)
            let tasks = input.tasks.filter { $0.bucket == .dueTomorrow }.sorted(by: byPriority)
            tomorrow = TomorrowPreview(
                dayKey: DayKey.string(for: nextStart, calendar: cal), events: events, tasks: tasks
            )
        }

        let remaining = timed.filter { $0.status != .canceled && (!isToday || $0.end > now) }.count
        return TodayModel(
            dayKey: dayKey, dayOffset: offset, isToday: isToday,
            availability: input.availability, allDayEvents: allDay, timeline: timeline,
            overdue: overdue, dueToday: dueToday, tomorrow: tomorrow,
            dailyNoteId: "Daily/\(dayKey).md", dailyNoteExists: input.dailyNoteExists,
            summary: Summary(
                eventsRemaining: remaining, tasksOpen: overdue.count + dueToday.count,
                overdueCount: overdue.count
            )
        )
    }
}
