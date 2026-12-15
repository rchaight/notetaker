import Foundation

/// Human labels for the ISO `yyyy-MM-dd` days the index stores. Pure and deterministic:
/// `now`, `calendar` and `locale` are injected. Relative words are English (the app is not
/// localised); weekday and month names follow `locale`.
public enum DueDateText {
    public enum Role: Sendable { case due, start }
    public enum Tone: Sendable, Equatable { case overdue, today, neutral }

    public struct Label: Equatable, Sendable {
        public let text: String
        public let tone: Tone
        /// Whole days from today's start to the date's start (negative = past).
        public let dayOffset: Int
    }

    /// nil when `iso` is not a real `yyyy-MM-dd` day (the caller shows the raw string).
    public static func label(
        iso: String,
        role: Role = .due,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> Label? {
        guard let date = parse(iso, calendar: calendar),
              let offset = offset(of: date, now: now, calendar: calendar)
        else { return nil }
        let sameYear = isSameYear(date, now, calendar)
        func monthDay() -> String {
            formatted(date, template: sameYear ? "MMMd" : "yMMMd", calendar: calendar, locale: locale)
        }
        func weekday() -> String {
            formatted(date, template: "EEE", calendar: calendar, locale: locale)
        }
        switch role {
        case .due:
            switch offset {
            case ..<(-1): return Label(text: "\(-offset) days overdue", tone: .overdue, dayOffset: offset)
            case -1: return Label(text: "Yesterday", tone: .overdue, dayOffset: offset)
            case 0: return Label(text: "Today", tone: .today, dayOffset: offset)
            case 1: return Label(text: "Tomorrow", tone: .neutral, dayOffset: offset)
            case 2 ... 6: return Label(text: weekday(), tone: .neutral, dayOffset: offset)
            default: return Label(text: monthDay(), tone: .neutral, dayOffset: offset)
            }
        case .start:
            switch offset {
            case ..<(-1): return Label(text: "Started " + monthDay(), tone: .neutral, dayOffset: offset)
            case -1: return Label(text: "Started yesterday", tone: .neutral, dayOffset: offset)
            case 0: return Label(text: "Starts today", tone: .today, dayOffset: offset)
            case 1: return Label(text: "Starts tomorrow", tone: .neutral, dayOffset: offset)
            case 2 ... 6: return Label(text: "Starts " + weekday(), tone: .neutral, dayOffset: offset)
            default: return Label(text: "Starts " + monthDay(), tone: .neutral, dayOffset: offset)
            }
        }
    }

    /// A full sentence for VoiceOver: "Due Wednesday, December 16", "3 days overdue".
    public static func spoken(
        iso: String,
        role: Role = .due,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String? {
        guard let date = parse(iso, calendar: calendar),
              let offset = offset(of: date, now: now, calendar: calendar)
        else { return nil }
        let sameYear = isSameYear(date, now, calendar)
        func monthDay() -> String {
            formatted(date, template: sameYear ? "MMMMd" : "yMMMMd", calendar: calendar, locale: locale)
        }
        func weekdayMonthDay() -> String {
            formatted(date, template: sameYear ? "EEEEMMMMd" : "yMMMMd", calendar: calendar, locale: locale)
        }
        switch role {
        case .due:
            switch offset {
            case ..<(-1): return "\(-offset) days overdue"
            case -1: return "1 day overdue"
            case 0: return "Due today"
            case 1: return "Due tomorrow"
            default: return "Due " + weekdayMonthDay()
            }
        case .start:
            switch offset {
            case ..<(-1): return "Started " + monthDay()
            case -1: return "Started yesterday"
            case 0: return "Starts today"
            case 1: return "Starts tomorrow"
            case 2 ... 6: return "Starts " + weekdayMonthDay()
            default: return "Starts " + monthDay()
            }
        }
    }

    /// A section heading for a day: "Today", "Yesterday", "Tomorrow", "Wed, Dec 16", "Nov 30, 2025".
    public static func dayHeading(
        iso: String,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String? {
        guard let date = parse(iso, calendar: calendar),
              let offset = offset(of: date, now: now, calendar: calendar)
        else { return nil }
        switch offset {
        case -1: return "Yesterday"
        case 0: return "Today"
        case 1: return "Tomorrow"
        default:
            let template = isSameYear(date, now, calendar) ? "EEEMMMd" : "yMMMd"
            return formatted(date, template: template, calendar: calendar, locale: locale)
        }
    }

    public static func dayOffset(iso: String, now: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard let date = parse(iso, calendar: calendar) else { return nil }
        return offset(of: date, now: now, calendar: calendar)
    }

    // MARK: - Private

    private static func parse(_ iso: String, calendar: Calendar) -> Date? {
        let parts = iso.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              parts[0].count == 4, parts[1].count == 2, parts[2].count == 2,
              parts.allSatisfy({ $0.utf8.allSatisfy { $0 >= 48 && $0 <= 57 } }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
        else { return nil }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        guard let date = gregorian.date(from: components) else { return nil }
        let back = gregorian.dateComponents([.year, .month, .day], from: date)
        guard back.year == year, back.month == month, back.day == day else { return nil }
        return date
    }

    private static func offset(of date: Date, now: Date, calendar: Calendar) -> Int? {
        calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: now),
            to: calendar.startOfDay(for: date)
        ).day
    }

    private static func isSameYear(_ date: Date, _ now: Date, _ calendar: Calendar) -> Bool {
        calendar.component(.year, from: date) == calendar.component(.year, from: now)
    }

    private static func formatted(_ date: Date, template: String, calendar: Calendar, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }
}
