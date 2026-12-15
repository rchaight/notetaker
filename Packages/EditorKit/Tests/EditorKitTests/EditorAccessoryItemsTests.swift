@testable import EditorKit
import Foundation
import Testing

struct EditorAccessoryItemsTests {
    private let full = EditorAccessoryItems.items(for: .full)

    @Test func fullOrderStartsWithMostUsed() {
        #expect(full.prefix(5).map(\.id) == ["todo", "due", "priority", "bold", "italic"])
    }

    @Test func tokensContentIsTheSixTokenButtons() {
        let tokens = EditorAccessoryItems.items(for: .tokens)
        #expect(tokens.map(\.id) == ["due", "priority", "tag", "mention", "kind", "repeat"])
    }

    @Test func kindAlternativesComeFromVocabulary() throws {
        let kind = try #require(full.first { $0.id == "kind" })
        #expect(kind.alternatives.map(\.command) == AutocompleteContext.kindVocabulary.map { .insertToken("?\($0)") })
        #expect(kind.alternatives.count == 5)
    }

    @Test func dueOffersTodayTomorrowWeekdaysAndPicker() throws {
        let due = try #require(full.first { $0.id == "due" })
        #expect(due.alternatives.count == 9)
        #expect(due.offersDatePicker)
        #expect(due.alternatives.first?.command == .insertToken(">today"))
        #expect(due.alternatives.last?.command == .insertToken(">sunday"))
        #expect(full.filter(\.offersDatePicker).map(\.id) == ["due"])
    }

    @Test func tokenButtonsTapInsertsBareSigil() {
        let sigils = ["due": ">", "priority": "!", "tag": "#", "mention": "@", "kind": "?", "repeat": "&"]
        for item in EditorAccessoryItems.items(for: .tokens) {
            #expect(item.command == .insertToken(sigils[item.id] ?? "?"), "\(item.id)")
            #expect(!item.menuIsPrimary)
        }
    }

    @Test func everyItemHasALabelAndUniqueId() {
        #expect(full.allSatisfy { !$0.label.isEmpty && !$0.symbol.isEmpty })
        #expect(Set(full.map(\.id)).count == full.count)
    }

    @Test func onlyHeadingAndInsertOpenTheirMenuOnTap() {
        #expect(full.filter(\.menuIsPrimary).map(\.id) == ["heading", "insert"])
    }
}
