import Foundation

/// What a removal took out of a note, enough to put it back. Value type, memory only.
public struct RemovedLines: Equatable, Sendable {
    /// The removed lines exactly as they were (a trailing "\r" is kept). First = the task line.
    public let lines: [String]
    /// Index of the first removed line before the removal.
    public let index: Int
    /// The line just above the block; nil when the block started the file.
    public let before: String?
    /// The line just below the block; nil when the block ended the file.
    public let after: String?

    public init(lines: [String], index: Int, before: String?, after: String?) {
        self.lines = lines
        self.index = index
        self.before = before
        self.after = after
    }
}

/// Remove a task's lines and put them back. Addresses lines only, like `TaskLineToggler`.
public enum TaskLineRemoval {
    public enum Placement: Equatable, Sendable {
        /// Same index, both neighbours as they were.
        case original
        /// The note changed; placed by its neighbours.
        case relocated
        /// Neighbours gone; added at the end of the note.
        case appended
    }

    /// The line at `index` plus the lines nested under it: following lines that are not blank
    /// and are indented deeper than it (leading spaces and tabs counted, "\r" ignored).
    public static func blockRange(in lines: [String], at index: Int) -> Range<Int> {
        guard lines.indices.contains(index) else { return index ..< index }
        let parentIndent = indent(of: lines[index])
        var end = index + 1
        while end < lines.count {
            let line = lines[end]
            if isBlank(line) || indent(of: line) <= parentIndent {
                break
            }
            end += 1
        }
        return index ..< end
    }

    /// nil when `line` is out of range.
    public static func removing(
        _ contents: String, at line: Int, includingNestedBlock: Bool = true
    ) -> (contents: String, removed: RemovedLines)? {
        var lines = splitLines(contents)
        guard lines.indices.contains(line) else { return nil }
        let range = includingNestedBlock ? blockRange(in: lines, at: line) : line ..< line + 1
        let before = range.lowerBound > 0 ? lines[range.lowerBound - 1] : nil
        let after = range.upperBound < lines.count ? lines[range.upperBound] : nil
        let removed = RemovedLines(
            lines: Array(lines[range]), index: range.lowerBound, before: before, after: after
        )
        lines.removeSubrange(range)
        return (lines.joined(separator: "\n"), removed)
    }

    /// Never fails: worst case the lines are appended.
    public static func restoring(
        _ contents: String, removed: RemovedLines
    ) -> (contents: String, placement: Placement) {
        // "" is either no lines or one blank line; a blank neighbour of the
        // removed block means it was the blank line (a trailing newline or a
        // leading empty line), so Undo restores the file byte-exact.
        var lines: [String] = []
        if !contents.isEmpty {
            lines = splitLines(contents)
        } else if removed.before == "" || removed.after == "" {
            lines = [""]
        }

        func fits(_ p: Int) -> Bool {
            guard p >= 0, p <= lines.count else { return false }
            if let before = removed.before {
                guard p > 0, lines[p - 1] == before else { return false }
            } else if p != 0 {
                return false
            }
            if let after = removed.after {
                return p < lines.count && lines[p] == after
            }
            return p == lines.count
        }

        func result(_ p: Int, _ placement: Placement) -> (contents: String, placement: Placement) {
            lines.insert(contentsOf: removed.lines, at: p)
            return (lines.joined(separator: "\n"), placement)
        }

        // 1. The original position.
        if fits(removed.index) {
            return result(removed.index, .original)
        }
        // 2. The nearest position where both neighbours are still adjacent.
        var best: Int?
        for p in 0 ... lines.count where fits(p) {
            if let current = best {
                if abs(p - removed.index) < abs(current - removed.index) {
                    best = p
                }
            } else {
                best = p
            }
        }
        if let best {
            return result(best, .relocated)
        }
        // 3. After a unique, non-blank line above.
        if let before = removed.before, !isBlank(before) {
            let hits = lines.indices.filter { lines[$0] == before }
            if hits.count == 1 {
                return result(hits[0] + 1, .relocated)
            }
        }
        // 4. Before a unique, non-blank line below.
        if let after = removed.after, !isBlank(after) {
            let hits = lines.indices.filter { lines[$0] == after }
            if hits.count == 1 {
                return result(hits[0], .relocated)
            }
        }
        // 5. Append, keeping a trailing newline last.
        if lines.last == "", lines.count > 0 {
            return result(lines.count - 1, .appended)
        }
        return result(lines.count, .appended)
    }

    private static func isBlank(_ line: String) -> Bool {
        strippingCarriageReturn(line).trimmingCharacters(in: .whitespaces).isEmpty
    }

    private static func indent(of line: String) -> Int {
        line.prefix { $0 == " " || $0 == "\t" }.count
    }
}
