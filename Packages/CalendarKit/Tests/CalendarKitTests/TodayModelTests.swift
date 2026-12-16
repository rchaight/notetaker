@testable import CalendarKit
import Foundation
import Testing

private let chicago = TimeZone(identifier: "America/Chicago")!
private var cal: Calendar {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = chicago
    return c
}

private func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 0, _ min: Int = 0, _ s: Int = 0) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: day, hour: h, minute: min, second: s))!
}

private func ev(
    _ id: String, _ title: String, _ start: Date, _ end: Date,
    allDay: Bool = false, status: CalendarEvent.Status = .confirmed
) -> CalendarEvent {
    CalendarEvent(
        id: id, title: title, start: start, end: end, allDay: allDay,
        calendarId: "c1", calendarTitle: "Work", calendarColorHex: "#112233",
        location: "Room 4", status: status, organizer: "Ann", attendees: []
    )
}

private func task(
    _ id: String, _ bucket: TodayTask.Bucket, priority: Int? = nil, due: String? = nil,
    note: String = "a.md", line: Int = 1, start: Date? = nil, end: Date? = nil
) -> TodayTask {
    TodayTask(
        id: id, noteId: note, line: line, text: id, priority: priority, dueDay: due,
        bucket: bucket, kind: nil, assignee: nil, isRecurring: false, start: start, end: end
    )
}

private let fixedNow = d(2026, 11, 13, 10, 30)

private func build(
    date: Date = fixedNow, now: Date = fixedNow, events: [CalendarEvent] = [], tasks: [TodayTask] = []
) -> TodayModel {
    TodayModel.build(TodayInput(
        date: date, now: now, calendar: cal, events: events, availability: .granted,
        tasks: tasks, dailyNoteExists: false
    ))
}

private func kinds(_ m: TodayModel) -> [String] {
    m.timeline.map { item in
        switch item.kind {
        case .nowMarker: "now"
        case let .event(e, current, past):
            e.id + (current ? ":current" : (past ? ":past" : ":future"))
        }
    }
}

struct TodayModelTests {
    @Test func emptyDay() {
        let m = build()
        #expect(m.allDayEvents.isEmpty && m.overdue.isEmpty && m.dueToday.isEmpty)
        #expect(m.summary == TodayModel.Summary(eventsRemaining: 0, tasksOpen: 0, overdueCount: 0))
        #expect(m.dailyNoteId == "Daily/2026-11-13.md")
        #expect(m.dayKey == "2026-11-13")
        #expect(m.timeline == [TodayModel.TimelineItem(id: "now", kind: .nowMarker)])
        #expect(m.dayOffset == 0 && m.isToday)
        #expect(m.tomorrow == TodayModel.TomorrowPreview(dayKey: "2026-11-14", events: [], tasks: []))
    }

    @Test func allDaySeparatedAndSortedByTitle() {
        let m = build(events: [
            ev("t", "Timed", d(2026, 11, 13, 14), d(2026, 11, 13, 15)),
            ev("b", "Bravo", d(2026, 11, 13), d(2026, 11, 14), allDay: true),
            ev("a", "Alpha", d(2026, 11, 13), d(2026, 11, 14), allDay: true),
        ])
        #expect(m.allDayEvents.map(\.id) == ["a", "b"])
        #expect(kinds(m) == ["now", "t:future"])
    }

    @Test func multiDayAllDayAppearsOnMiddleDay() {
        let m = build(events: [ev("x", "Trip", d(2026, 11, 12), d(2026, 11, 15), allDay: true)])
        #expect(m.allDayEvents.map(\.id) == ["x"])
    }

    @Test func allDayEndingAtMidnightNotShownNextDay() {
        let e = ev("x", "Today only", d(2026, 11, 13), d(2026, 11, 14), allDay: true)
        #expect(build(date: d(2026, 11, 14), events: [e]).allDayEvents.isEmpty)
        #expect(build(events: [e]).tomorrow?.events.isEmpty == true)
    }

    @Test func nowMarkerBetweenEvents() {
        let m = build(events: [
            ev("late", "Late", d(2026, 11, 13, 11), d(2026, 11, 13, 12)),
            ev("early", "Early", d(2026, 11, 13, 9), d(2026, 11, 13, 10)),
        ])
        #expect(kinds(m) == ["early:past", "now", "late:future"])
    }

    @Test func nowMarkerAfterLastEvent() {
        let m = build(events: [ev("e", "E", d(2026, 11, 13, 8), d(2026, 11, 13, 9))])
        #expect(kinds(m) == ["e:past", "now"])
    }

    @Test func nowMarkerAbsentForAnotherDay() {
        let m = build(date: d(2026, 11, 14), events: [
            ev("e", "E", d(2026, 11, 14, 8), d(2026, 11, 14, 9)),
            ev("f", "F", d(2026, 11, 14, 20), d(2026, 11, 14, 21)),
        ], tasks: [task("t", .dueTomorrow)])
        #expect(kinds(m) == ["e:future", "f:future"])
        #expect(!m.isToday && m.dayOffset == 1 && m.tomorrow == nil)
        #expect(m.dayKey == "2026-11-14" && m.dailyNoteId == "Daily/2026-11-14.md")
    }

    @Test func currentEventFlagged() {
        let m = build(events: [ev("e", "E", d(2026, 11, 13, 10), d(2026, 11, 13, 11))])
        #expect(kinds(m) == ["e:current", "now"])
    }

    @Test func canceledEventKept() {
        let m = build(events: [ev("e", "E", d(2026, 11, 13, 14), d(2026, 11, 13, 15), status: .canceled)])
        guard case let .event(e, _, _) = m.timeline.last?.kind else {
            Issue.record("expected an event last")
            return
        }
        #expect(e.status == .canceled)
        #expect(m.timeline.count == 2)
    }

    @Test func overdueSortedByPriorityThenDueDayThenNoteLine() {
        let m = build(tasks: [
            task("nilA", .overdue, due: "2026-11-01"),
            task("p2b", .overdue, priority: 2, due: "2026-11-10"),
            task("p2a", .overdue, priority: 2, due: "2026-11-05"),
            task("p1", .overdue, priority: 1, due: "2026-11-12"),
            task("p2c", .overdue, priority: 2, due: "2026-11-05", line: 0),
        ])
        #expect(m.overdue.map(\.id) == ["p1", "p2c", "p2a", "p2b", "nilA"])
    }

    @Test func dueTodaySortedByPriorityThenNoteLine() {
        let m = build(tasks: [
            task("n", .dueToday),
            task("p3b", .dueToday, priority: 3, note: "b.md", line: 1),
            task("p3a2", .dueToday, priority: 3, note: "a.md", line: 9),
            task("p3a1", .dueToday, priority: 3, note: "a.md", line: 2),
            task("p1", .dueToday, priority: 1, note: "z.md"),
        ])
        #expect(m.dueToday.map(\.id) == ["p1", "p3a1", "p3a2", "p3b", "n"])
    }

    @Test func tomorrowPreviewHoldsTomorrowsEventsAndTasks() {
        let events = [
            ev("today", "Today", d(2026, 11, 13, 14), d(2026, 11, 13, 15)),
            ev("tt", "Timed", d(2026, 11, 14, 9), d(2026, 11, 14, 10)),
            ev("ta", "All", d(2026, 11, 14), d(2026, 11, 15), allDay: true),
        ]
        let withTomorrow = build(events: events, tasks: [task("tm", .dueTomorrow), task("d", .dueToday)])
        #expect(withTomorrow.tomorrow?.events.map(\.id) == ["ta", "tt"])
        #expect(withTomorrow.tomorrow?.tasks.count == 1)
        let without = build(events: [events[0]], tasks: [task("d", .dueToday)])
        #expect(withTomorrow.timeline == without.timeline)
        #expect(withTomorrow.allDayEvents.isEmpty)
        #expect(withTomorrow.summary.eventsRemaining == 1)
        #expect(withTomorrow.summary == TodayModel.Summary(eventsRemaining: 1, tasksOpen: 1, overdueCount: 0))
    }

    @Test func tomorrowTasksIgnoredOnAnotherDay() {
        let m = build(date: d(2026, 11, 14), tasks: [task("tm", .dueTomorrow), task("d", .dueToday)])
        #expect(m.tomorrow == nil)
        #expect(m.dueToday.map(\.id) == ["d"])
        #expect(m.summary.tasksOpen == 1)
    }

    @Test func dayOffsetTable() {
        #expect(build(date: d(2026, 11, 12)).dayOffset == -1)
        #expect(build(date: d(2026, 11, 13, 23, 59)).dayOffset == 0)
        #expect(build(date: d(2026, 11, 20)).dayOffset == 7)
        #expect(build(date: d(2026, 11, 2, 0, 30), now: d(2026, 10, 31, 12)).dayOffset == 2)
    }

    @Test func dayHelperIsDSTSafe() {
        let from = d(2026, 10, 31, 23, 30)
        #expect(TodayModel.day(offset: 1, from: from, calendar: cal) == d(2026, 11, 1))
        #expect(TodayModel.day(offset: 2, from: from, calendar: cal) == d(2026, 11, 2))
        #expect(TodayModel.day(offset: 0, from: from, calendar: cal) == d(2026, 10, 31))
    }

    @Test func timeBlockFieldsDoNotChangeTheModel() {
        let events = [
            ev("a", "A", d(2026, 11, 13, 9), d(2026, 11, 13, 10)),
            ev("b", "B", d(2026, 11, 13, 11), d(2026, 11, 13, 12)),
        ]
        let plain = [task("x", .dueToday, priority: 1), task("y", .overdue, due: "2026-11-01")]
        let blocked = [
            task("x", .dueToday, priority: 1, start: d(2026, 11, 13, 13), end: d(2026, 11, 13, 14)),
            task("y", .overdue, due: "2026-11-01", start: d(2026, 11, 13, 9), end: d(2026, 11, 13, 10)),
        ]
        let p = build(events: events, tasks: plain)
        let b = build(events: events, tasks: blocked)
        #expect(p.timeline == b.timeline)
        #expect(p.summary == b.summary)
        #expect(p.overdue.map(\.id) == b.overdue.map(\.id))
        #expect(p.dueToday.map(\.id) == b.dueToday.map(\.id))
    }

    @Test func summaryCounts() {
        let m = build(events: [
            ev("ended", "E", d(2026, 11, 13, 8), d(2026, 11, 13, 9)),
            ev("cur", "C", d(2026, 11, 13, 10), d(2026, 11, 13, 11)),
            ev("fut", "F", d(2026, 11, 13, 15), d(2026, 11, 13, 16)),
        ], tasks: [
            task("o1", .overdue), task("o2", .overdue), task("t", .dueToday), task("tm", .dueTomorrow),
        ])
        #expect(m.summary == TodayModel.Summary(eventsRemaining: 2, tasksOpen: 3, overdueCount: 2))
    }

    @Test func agendaEventsOverloadUsesGivenCalendar() {
        let e = ev("late", "Late", d(2026, 11, 13, 23, 30), d(2026, 11, 13, 23, 45))
        let dayStart = d(2026, 11, 13)
        let next = d(2026, 11, 14)
        let after = d(2026, 11, 15)
        #expect(AgendaBuilder.events([e], overlapping: dayStart, next, calendar: cal).count == 1)
        #expect(AgendaBuilder.events([e], overlapping: next, after, calendar: cal).isEmpty)
    }

    @Test func canceledEventsAreNotRemaining() {
        let m = build(events: [
            ev("c", "C", d(2026, 11, 13, 14), d(2026, 11, 13, 15), status: .canceled),
            ev("k", "K", d(2026, 11, 13, 16), d(2026, 11, 13, 17)),
        ])
        #expect(m.summary.eventsRemaining == 1)
        #expect(m.timeline.count == 3)
    }

    @Test func overdueTasksDroppedOnAnotherDay() {
        let m = build(date: d(2026, 11, 14), tasks: [
            task("o", .overdue, due: "2026-11-01"), task("d", .dueToday),
        ])
        #expect(m.overdue.isEmpty)
        #expect(m.summary == TodayModel.Summary(eventsRemaining: 0, tasksOpen: 1, overdueCount: 0))
    }

    @Test func pastDayEventIsNeitherPastNorCurrent() {
        let m = build(
            date: d(2026, 11, 12), now: d(2026, 11, 13, 10, 30),
            events: [ev("e", "E", d(2026, 11, 12, 8), d(2026, 11, 12, 9))]
        )
        #expect(kinds(m) == ["e:future"])
        #expect(m.summary.eventsRemaining == 1)
        #expect(m.dayOffset == -1 && !m.isToday)
    }

    @Test func allDayOverloadUsesGivenCalendar() {
        let e = ev(
            "ad", "AD", d(2026, 11, 13), d(2026, 11, 13, 23, 59, 59), allDay: true
        )
        let next = d(2026, 11, 14)
        let after = d(2026, 11, 15)
        #expect(AgendaBuilder.events([e], overlapping: d(2026, 11, 13), next, calendar: cal).count == 1)
        #expect(AgendaBuilder.events([e], overlapping: next, after, calendar: cal).isEmpty)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone.gmt
        // The same window with a UTC calendar rounds the event's end up to the next UTC
        // midnight, so it overlaps Chicago's next day: proves the parameter is honoured.
        #expect(AgendaBuilder.events([e], overlapping: next, after, calendar: utc).count == 1)
    }

    @Test func overdueTiebreakByNoteId() {
        let m = build(tasks: [
            task("b", .overdue, priority: 1, due: "2026-11-05", note: "b.md", line: 1),
            task("a", .overdue, priority: 1, due: "2026-11-05", note: "a.md", line: 9),
        ])
        #expect(m.overdue.map(\.id) == ["a", "b"])
    }

    @Test func tomorrowPreviewTaskOrder() {
        let m = build(tasks: [
            task("n", .dueTomorrow),
            task("p2", .dueTomorrow, priority: 2, note: "a.md", line: 5),
            task("p1b", .dueTomorrow, priority: 1, note: "b.md", line: 1),
            task("p1a", .dueTomorrow, priority: 1, note: "a.md", line: 3),
        ])
        #expect(m.tomorrow?.tasks.map(\.id) == ["p1a", "p1b", "p2", "n"])
    }

    @Test func allDayIdTiebreak() {
        let m = build(events: [
            ev("2", "Same", d(2026, 11, 13), d(2026, 11, 14), allDay: true),
            ev("1", "Same", d(2026, 11, 13), d(2026, 11, 14), allDay: true),
        ])
        #expect(m.allDayEvents.map(\.id) == ["1", "2"])
    }

    @Test func springForwardDay() {
        // 2026-03-08 is the 23-hour US spring-forward day.
        let now = d(2026, 3, 7, 12)
        let next = TodayModel.day(offset: 1, from: now, calendar: cal)
        #expect(next == d(2026, 3, 8))
        let after = TodayModel.day(offset: 2, from: now, calendar: cal)
        #expect(after == d(2026, 3, 9))
        #expect(after.timeIntervalSince(next) == 23 * 3600)
        #expect(build(date: d(2026, 3, 9, 0, 30), now: now).dayOffset == 2)
        #expect(build(date: d(2026, 3, 8, 23, 30), now: now).dayOffset == 1)
    }

    @Test func eventStraddlingMidnight() {
        let late = ev("late", "Late", d(2026, 11, 13, 23), d(2026, 11, 14, 1))
        let m = build(events: [late])
        #expect(kinds(m) == ["now", "late:future"])
        #expect(m.tomorrow?.events.map(\.id) == ["late"])
    }
}
