@testable import DesignKit
import Testing

@MainActor
private final class Counter {
    var value = 0
}

@MainActor
struct UndoCenterTests {
    @Test func showSetsCurrent() {
        let center = UndoCenter()
        center.show("Deleted", actionTitle: "Undo")
        #expect(center.current?.message == "Deleted")
        #expect(center.current?.actionTitle == "Undo")
    }

    @Test func performActionRunsOnce() async {
        let center = UndoCenter()
        let counter = Counter()
        center.show("a", actionTitle: "Undo") { counter.value += 1 }
        await center.performAction()
        await center.performAction()
        #expect(counter.value == 1)
        #expect(center.current == nil)
    }

    @Test func newToastReplacesOld() async {
        let center = UndoCenter()
        let first = Counter()
        let second = Counter()
        center.show("a") { first.value += 1 }
        center.show("b") { second.value += 1 }
        await center.performAction()
        #expect(first.value == 0)
        #expect(second.value == 1)
    }

    @Test func staleTimerDoesNotDismissNewToast() throws {
        let center = UndoCenter()
        center.show("a")
        let firstId = try #require(center.current?.id)
        center.show("b")
        center.dismiss(id: firstId)
        #expect(center.current?.message == "b")
    }

    @Test func dismissDropsAction() async {
        let center = UndoCenter()
        let counter = Counter()
        center.show("a") { counter.value += 1 }
        center.dismiss()
        await center.performAction()
        #expect(counter.value == 0)
    }
}
