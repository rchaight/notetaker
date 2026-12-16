@testable import AppIntentsKit
import Foundation
import TaskEngine
import Testing

struct TaskLineCompletionTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Chicago")!
        return calendar
    }

    /// 2026-12-14, noon Chicago.
    private var today: Date {
        var components = DateComponents()
        components.year = 2026; components.month = 12; components.day = 14; components.hour = 12
        components.timeZone = TimeZone(identifier: "America/Chicago")
        return calendar.date(from: components)!
    }

    private func complete(_ contents: String, anchor: Int, raw: String) -> String? {
        TaskLineCompletion.completing(
            in: contents, anchorLine: anchor, expectedRawLine: raw, today: today, calendar: calendar
        )
    }

    @Test func stampsPlainTask() {
        let raw = "- [ ] call Amber >2026-12-14"
        let contents = "# Inbox\n\(raw)\n- [ ] other\n"
        let result = complete(contents, anchor: 1, raw: raw)
        #expect(result == "# Inbox\n- [x] call Amber >2026-12-14 ✅2026-12-14\n- [ ] other\n")
    }

    @Test func recurringAdvancesAndStaysOpen() throws {
        let raw = "- [ ] water plants >2026-12-14 &every week"
        let result = try #require(complete(raw, anchor: 0, raw: raw))
        #expect(result.hasPrefix("- [ ] water plants"))
        #expect(!result.contains("✅"))
        #expect(!result.contains(">2026-12-14"))
        #expect(result.contains(">2026-12-21"))
    }

    @Test func relocatedLineStillCompletes() {
        let raw = "- [ ] call Amber"
        let contents = "new line above\n# Inbox\n\(raw)\n"
        let result = complete(contents, anchor: 1, raw: raw)
        #expect(result == "new line above\n# Inbox\n- [x] call Amber ✅2026-12-14\n")
    }

    @Test func windowsLineEndingsSurvive() {
        let raw = "- [ ] call Amber\r" // the index keeps the trailing CR
        let result = complete("# Inbox\r\n\(raw)\n- [ ] other\r\n", anchor: 1, raw: raw)
        #expect(result == "# Inbox\r\n- [x] call Amber ✅2026-12-14\r\n- [ ] other\r\n")
    }

    @Test func ofIdenticalLinesOnlyTheAnchoredOneCompletes() {
        let raw = "- [ ] call Amber"
        let result = complete("\(raw)\ntext\n\(raw)\n", anchor: 2, raw: raw)
        #expect(result == "\(raw)\ntext\n- [x] call Amber ✅2026-12-14\n")
    }

    @Test func driftedLineReturnsNil() {
        let contents = "- [ ] call Amber about the budget\n"
        #expect(complete(contents, anchor: 0, raw: "- [ ] call Amber") == nil)
    }

    @Test func nonCheckboxReturnsNil() {
        let raw = "just a line"
        #expect(complete(raw, anchor: 0, raw: raw) == nil)
    }

    @Test func alreadyDoneReturnsNil() {
        let raw = "- [x] call Amber ✅2026-12-13"
        #expect(complete(raw, anchor: 0, raw: raw) == nil)
    }

    @Test func matchesRecurrenceEngineOutput() {
        let raw = "- [ ] file report !p1 >2026-12-14"
        let expected = RecurrenceEngine.completeTaskLine(raw, today: today, calendar: calendar)
        #expect(complete(raw, anchor: 0, raw: raw) == expected)
    }
}
