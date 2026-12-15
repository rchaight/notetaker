@testable import MarkdownKit
import Testing

struct TaskLineRemovalTests {
    let plan = "# Plan\n\n- [ ] a\n- [ ] b\n- [ ] c\n"
    let nested = "- [ ] parent\n  - [ ] child\n  - note\n- [ ] next\n"

    @Test func removesOneLineAndRecordsNeighbours() throws {
        let result = try #require(TaskLineRemoval.removing(plan, at: 3))
        #expect(result.contents == "# Plan\n\n- [ ] a\n- [ ] c\n")
        #expect(result.removed == RemovedLines(lines: ["- [ ] b"], index: 3, before: "- [ ] a", after: "- [ ] c"))
    }

    @Test func restoresAtOriginalPosition() throws {
        let result = try #require(TaskLineRemoval.removing(plan, at: 3))
        let back = TaskLineRemoval.restoring(result.contents, removed: result.removed)
        #expect(back.contents == plan)
        #expect(back.placement == .original)
    }

    @Test func removesNestedBlock() throws {
        let result = try #require(TaskLineRemoval.removing(nested, at: 0))
        #expect(result.contents == "- [ ] next\n")
        #expect(result.removed.lines.count == 3)
        #expect(result.removed.before == nil)
        #expect(result.removed.after == "- [ ] next")
        let back = TaskLineRemoval.restoring(result.contents, removed: result.removed)
        #expect(back.contents == nested)
        #expect(back.placement == .original)
    }

    @Test func childWithoutDeeperLinesIsOneLine() throws {
        let result = try #require(TaskLineRemoval.removing(nested, at: 1))
        #expect(result.contents == "- [ ] parent\n  - note\n- [ ] next\n")
    }

    @Test func nestedBlockStopsAtBlankLine() throws {
        let result = try #require(TaskLineRemoval.removing("- [ ] parent\n  - [ ] child\n\n  stray\n", at: 0))
        #expect(result.contents == "\n  stray\n")
    }

    @Test func lineOnlyWhenAsked() throws {
        let result = try #require(TaskLineRemoval.removing(nested, at: 0, includingNestedBlock: false))
        #expect(result.contents == "  - [ ] child\n  - note\n- [ ] next\n")
    }

    @Test func lastLineWithoutTrailingNewline() throws {
        let text = "a\n- [ ] t"
        let result = try #require(TaskLineRemoval.removing(text, at: 1))
        #expect(result.contents == "a")
        #expect(result.removed.after == nil)
        let back = TaskLineRemoval.restoring(result.contents, removed: result.removed)
        #expect(back.contents == text)
        #expect(back.placement == .original)
    }

    @Test func onlyLineInFile() throws {
        let result = try #require(TaskLineRemoval.removing("- [ ] t", at: 0))
        #expect(result.contents == "")
        let back = TaskLineRemoval.restoring(result.contents, removed: result.removed)
        #expect(back.contents == "- [ ] t")
        #expect(back.placement == .original)
    }

    @Test func onlyLineInFileWithTrailingNewline() throws {
        let result = try #require(TaskLineRemoval.removing("- [ ] t\n", at: 0))
        #expect(result.contents == "")
        let back = TaskLineRemoval.restoring(result.contents, removed: result.removed)
        #expect(back.contents == "- [ ] t\n")
        #expect(back.placement == .original)
    }

    @Test func onlyTaskAfterLeadingBlankLine() throws {
        let result = try #require(TaskLineRemoval.removing("\n- [ ] t", at: 1))
        #expect(result.contents == "")
        let back = TaskLineRemoval.restoring(result.contents, removed: result.removed)
        #expect(back.contents == "\n- [ ] t")
        #expect(back.placement == .original)
    }

    @Test func carriageReturnsSurvive() throws {
        let text = "a\r\n- [ ] t\r\nb\r\n"
        let result = try #require(TaskLineRemoval.removing(text, at: 1))
        #expect(result.contents == "a\r\nb\r\n")
        #expect(result.removed.lines == ["- [ ] t\r"])
        let back = TaskLineRemoval.restoring(result.contents, removed: result.removed)
        #expect(back.contents == text)
    }

    @Test func relocatesWhenLinesWereAddedAbove() throws {
        let result = try #require(TaskLineRemoval.removing(plan, at: 3))
        let back = TaskLineRemoval.restoring("new\nmore\n" + result.contents, removed: result.removed)
        #expect(back.contents == "new\nmore\n# Plan\n\n- [ ] a\n- [ ] b\n- [ ] c\n")
        #expect(back.placement == .relocated)
    }

    @Test func relocatesAfterUniqueLineAbove() throws {
        let result = try #require(TaskLineRemoval.removing(plan, at: 3))
        let back = TaskLineRemoval.restoring(
            "intro\n# Plan\n\n- [ ] a\n- [ ] c edited\n", removed: result.removed
        )
        #expect(back.contents == "intro\n# Plan\n\n- [ ] a\n- [ ] b\n- [ ] c edited\n")
        #expect(back.placement == .relocated)
    }

    @Test func relocatesBeforeUniqueLineBelow() throws {
        let result = try #require(TaskLineRemoval.removing(plan, at: 3))
        let back = TaskLineRemoval.restoring("# Plan\n\n- [ ] a edited\n- [ ] c\n", removed: result.removed)
        #expect(back.contents == "# Plan\n\n- [ ] a edited\n- [ ] b\n- [ ] c\n")
        #expect(back.placement == .relocated)
    }

    @Test func appendsWhenNeighboursAreGone() throws {
        let result = try #require(TaskLineRemoval.removing(plan, at: 3))
        let back = TaskLineRemoval.restoring("totally different\n", removed: result.removed)
        #expect(back.contents == "totally different\n- [ ] b\n")
        #expect(back.placement == .appended)
        let bare = TaskLineRemoval.restoring("x", removed: result.removed)
        #expect(bare.contents == "x\n- [ ] b")
        #expect(bare.placement == .appended)
    }

    @Test func blankNeighboursAreNotTrusted() throws {
        let result = try #require(TaskLineRemoval.removing("- [ ] a\n\n- [ ] b\n\n- [ ] c\n", at: 2))
        #expect(result.removed.before == "")
        #expect(result.removed.after == "")
        let back = TaskLineRemoval.restoring("x\n\ny\n\nz\n", removed: result.removed)
        #expect(back.contents == "x\n\ny\n\nz\n- [ ] b\n")
        #expect(back.placement == .appended)
    }

    @Test func batchRoundTrip() throws {
        let first = try #require(TaskLineRemoval.removing(plan, at: 4))
        let second = try #require(TaskLineRemoval.removing(first.contents, at: 2))
        let one = TaskLineRemoval.restoring(second.contents, removed: second.removed)
        #expect(one.placement == .original)
        let two = TaskLineRemoval.restoring(one.contents, removed: first.removed)
        #expect(two.placement == .original)
        #expect(two.contents == plan)
    }

    @Test func outOfRangeIsNil() {
        #expect(TaskLineRemoval.removing(plan, at: 99) == nil)
        #expect(TaskLineRemoval.removing(plan, at: -1) == nil)
    }
}
