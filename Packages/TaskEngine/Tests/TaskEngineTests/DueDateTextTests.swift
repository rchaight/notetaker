import Foundation
@testable import TaskEngine
import Testing

struct DueDateTextTests {
    private static func makeCalendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private let utc = DueDateTextTests.makeCalendar("UTC")
    private let us = Locale(identifier: "en_US")

    /// 2026-12-14 12:00 UTC, a Monday.
    private var now: Date {
        Date(timeIntervalSince1970: 1_797_249_600)
    }

    private func due(_ iso: String, role: DueDateText.Role = .due) -> DueDateText.Label? {
        DueDateText.label(iso: iso, role: role, now: now, calendar: utc, locale: us)
    }

    @Test func dueOverdue() {
        #expect(due("2026-12-11") == .init(text: "3 days overdue", tone: .overdue, dayOffset: -3))
        #expect(due("2025-11-30")?.text == "379 days overdue")
    }

    @Test func dueYesterday() {
        #expect(due("2026-12-13") == .init(text: "Yesterday", tone: .overdue, dayOffset: -1))
    }

    @Test func dueToday() {
        #expect(due("2026-12-14") == .init(text: "Today", tone: .today, dayOffset: 0))
    }

    @Test func dueTomorrow() {
        #expect(due("2026-12-15") == .init(text: "Tomorrow", tone: .neutral, dayOffset: 1))
    }

    @Test func dueWeekdayWithinSixDays() {
        #expect(due("2026-12-16")?.text == "Wed")
        #expect(due("2026-12-20")?.text == "Sun")
    }

    @Test func dueSameYear() {
        #expect(due("2026-12-21")?.text == "Dec 21")
        #expect(due("2026-12-31")?.text == "Dec 31")
    }

    @Test func dueOtherYear() {
        #expect(due("2027-01-05")?.text == "Jan 5, 2027")
    }

    @Test func startFuture() {
        #expect(due("2026-12-16", role: .start)?.text == "Starts Wed")
        #expect(due("2026-12-21", role: .start)?.text == "Starts Dec 21")
        #expect(due("2027-01-05", role: .start)?.text == "Starts Jan 5, 2027")
        for iso in ["2026-12-16", "2026-12-21", "2027-01-05"] {
            #expect(due(iso, role: .start)?.tone == .neutral)
        }
    }

    @Test func startTodayTomorrow() {
        #expect(due("2026-12-14", role: .start)?.text == "Starts today")
        #expect(due("2026-12-14", role: .start)?.tone == .today)
        #expect(due("2026-12-15", role: .start)?.text == "Starts tomorrow")
    }

    @Test func startPastIsNeverOverdue() {
        #expect(due("2026-12-13", role: .start)?.text == "Started yesterday")
        #expect(due("2026-12-11", role: .start)?.text == "Started Dec 11")
        #expect(due("2025-11-30", role: .start)?.text == "Started Nov 30, 2025")
        for iso in ["2026-12-13", "2026-12-11", "2025-11-30"] {
            #expect(due(iso, role: .start)?.tone == .neutral)
        }
    }

    @Test func localeOrdersTheDate() {
        let gb = Locale(identifier: "en_GB")
        #expect(DueDateText.label(iso: "2026-12-21", now: now, calendar: utc, locale: gb)?.text == "21 Dec")
        #expect(DueDateText.label(iso: "2027-01-05", now: now, calendar: utc, locale: gb)?.text == "5 Jan 2027")
    }

    @Test func invalidInputIsNil() {
        for iso in ["", "tomorrow", "2026-13-01", "2026-02-31", "2026-12-14T09:30", "26-12-14"] {
            #expect(due(iso) == nil)
        }
    }

    @Test func timeZoneDecidesToday() {
        let chicago = DueDateTextTests.makeCalendar("America/Chicago")
        let late = Date(timeIntervalSince1970: 1_797_312_600) // 2026-12-15T05:30:00Z
        #expect(DueDateText.label(iso: "2026-12-14", now: late, calendar: chicago, locale: us)?.text == "Today")
        #expect(DueDateText.label(iso: "2026-12-14", now: late, calendar: utc, locale: us)?.text == "Yesterday")
    }

    @Test func daylightSavingDoesNotShiftDays() {
        let chicago = DueDateTextTests.makeCalendar("America/Chicago")
        let spring = Date(timeIntervalSince1970: 1_772_906_400) // 2026-03-07T18:00:00Z
        let label = DueDateText.label(iso: "2026-03-09", now: spring, calendar: chicago, locale: us)
        #expect(label?.dayOffset == 2)
        #expect(label?.text == "Mon")
    }

    @Test func spokenForms() {
        func spoken(_ iso: String, _ role: DueDateText.Role = .due) -> String? {
            DueDateText.spoken(iso: iso, role: role, now: now, calendar: utc, locale: us)
        }
        #expect(spoken("2026-12-11") == "3 days overdue")
        #expect(spoken("2026-12-13") == "1 day overdue")
        #expect(spoken("2026-12-14") == "Due today")
        #expect(spoken("2026-12-16") == "Due Wednesday, December 16")
        #expect(spoken("2027-01-05") == "Due January 5, 2027")
        #expect(spoken("2026-12-16", .start) == "Starts Wednesday, December 16")
    }

    @Test func dayHeadings() {
        func heading(_ iso: String) -> String? {
            DueDateText.dayHeading(iso: iso, now: now, calendar: utc, locale: us)
        }
        #expect(heading("2026-12-13") == "Yesterday")
        #expect(heading("2026-12-14") == "Today")
        #expect(heading("2026-12-15") == "Tomorrow")
        #expect(heading("2026-12-16") == "Wed, Dec 16")
        #expect(heading("2025-11-30") == "Nov 30, 2025")
        #expect(heading("Unknown") == nil)
    }
}
