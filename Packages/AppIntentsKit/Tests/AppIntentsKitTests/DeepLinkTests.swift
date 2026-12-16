@testable import AppIntentsKit
import Foundation
import Testing

struct DeepLinkTests {
    private func roundTrip(_ link: DeepLink) {
        #expect(DeepLink(url: link.url) == link, "\(link.url.absoluteString)")
    }

    private func parse(_ text: String) -> DeepLink? {
        URL(string: text).flatMap { DeepLink(url: $0) }
    }

    @Test func roundTripToday() {
        roundTrip(.today)
    }

    @Test func roundTripTasks() {
        roundTrip(.tasks)
    }

    @Test func roundTripCapture() {
        roundTrip(.capture)
    }

    @Test func roundTripTaskIdWithSlashSpaceAndHash() {
        let link = DeepLink.task(id: "Projects/Q1 Plan.md#12")
        roundTrip(link)
        let text = link.url.absoluteString
        #expect(text.contains("%23"))
        #expect(!text.contains("#"))
    }

    @Test func roundTripTaskIdWithPercentAndQuestionMark() {
        roundTrip(.task(id: "Notes/100% done?.md#3"))
    }

    @Test func roundTripNoteWithLine() {
        roundTrip(.note(id: "Projects/Q1 Plan.md", line: 7))
    }

    @Test func roundTripNoteWithoutLine() {
        roundTrip(.note(id: "Inbox.md", line: nil))
    }

    @Test func roundTripNonASCIIPath() {
        roundTrip(.note(id: "Café/Résumé.md", line: nil))
    }

    @Test func parsesHandWrittenURL() {
        #expect(parse("notetaker://note/Inbox.md?line=1") == .note(id: "Inbox.md", line: 1))
        #expect(parse("notetaker://task/Inbox.md%231") == .task(id: "Inbox.md#1"))
    }

    @Test func ignoresUnknownQueryItems() {
        #expect(parse("notetaker://capture?text=hi") == .capture)
    }

    @Test func badLineIsDropped() {
        #expect(parse("notetaker://note/Inbox.md?line=abc") == .note(id: "Inbox.md", line: nil))
        #expect(parse("notetaker://note/Inbox.md?line=-2") == .note(id: "Inbox.md", line: nil))
    }

    @Test func rejectsOtherScheme() {
        #expect(parse("https://today") == nil)
    }

    @Test func rejectsUnknownHost() {
        #expect(parse("notetaker://bogus") == nil)
    }

    @Test func rejectsEmptyPayload() {
        #expect(parse("notetaker://task") == nil)
        #expect(parse("notetaker://task/") == nil)
        #expect(parse("notetaker://note") == nil)
    }

    @Test func schemeIsCaseInsensitive() {
        #expect(parse("NoteTaker://Today") == .today)
    }

    @Test func splitTaskIdTable() {
        let a = DeepLink.splitTaskId("Inbox.md#3")
        #expect(a?.noteId == "Inbox.md" && a?.line == 3)
        let b = DeepLink.splitTaskId("a#b#4")
        #expect(b?.noteId == "a#b" && b?.line == 4)
        #expect(DeepLink.splitTaskId("Inbox.md") == nil)
        #expect(DeepLink.splitTaskId("Inbox.md#x") == nil)
        #expect(DeepLink.splitTaskId("#3") == nil)
    }
}
