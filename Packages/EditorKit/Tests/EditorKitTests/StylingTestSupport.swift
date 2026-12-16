#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif
@testable import EditorKit
import Foundation
import MarkdownKit

// Shared by the "incremental == full pass" suites (RevealScopeTests,
// EditRestyleTests).

/// Per-character attribute description — stricter than comparing runs, and
/// immune to how the storage happens to coalesce them.
@MainActor
func attributeDump(_ storage: NSTextStorage) -> [String] {
    var dump: [String] = []
    dump.reserveCapacity(storage.length)
    var index = 0
    while index < storage.length {
        var run = NSRange(location: 0, length: 0)
        let attributes = storage.attributes(at: index, effectiveRange: &run)
        let description = attributes.keys.map(\.rawValue).sorted().map { key in
            "\(key)=\(describeAttribute(attributes[NSAttributedString.Key(key)]))"
        }.joined(separator: "|")
        let next = max(NSMaxRange(run), index + 1)
        dump.append(contentsOf: repeatElement(description, count: next - index))
        index = next
    }
    return dump
}

@MainActor
func describeAttribute(_ value: Any?) -> String {
    switch value {
    case let font as PlatformFont:
        "\(font.fontName)@\(font.pointSize)"
    case let url as URL:
        url.absoluteString
    case let style as NSParagraphStyle:
        [
            style.firstLineHeadIndent, style.headIndent, style.tailIndent,
            style.paragraphSpacing, style.paragraphSpacingBefore,
            style.lineHeightMultiple, style.minimumLineHeight, style.maximumLineHeight,
            style.defaultTabInterval,
        ].map { "\($0)" }.joined(separator: ",") + ",\(style.alignment.rawValue),\(style.tabStops.count)"
    default:
        String(describing: value)
    }
}

/// Where two dumps part, readable in a CI log; nil when they are equal.
func firstDifference(_ actual: [String], _ expected: [String], in text: String) -> String? {
    guard actual != expected else { return nil }
    guard actual.count == expected.count else {
        return "\(actual.count) characters, expected \(expected.count)"
    }
    let index = zip(actual, expected).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? 0
    let ns = text as NSString
    let line = ns.substring(with: ns.paragraphRange(for: NSRange(location: index, length: 0)))
    // Only the attributes that differ: CI cuts long lines.
    let found = Set(actual[index].split(separator: "|"))
    let wanted = Set(expected[index].split(separator: "|"))
    let wrong = found.subtracting(wanted).sorted().joined(separator: "|")
    let missing = wanted.subtracting(found).sorted().joined(separator: "|")
    return "at \(index) in \(line.prefix(40).debugDescription): \(wrong) INSTEAD OF \(missing)"
}

/// Caret positions worth probing: every marker edge (the interesting
/// transitions) plus an even sweep, capped so the pair matrix stays quick,
/// plus two selections.
func probeSelections(in text: String) -> [NSRange] {
    let ns = text as NSString
    let styled = MarkdownStyler.styleRanges(in: text)
    var edges = Set<Int>([0, ns.length])
    for group in SyntaxMarkers.markerGroups(in: text, styled: styled) {
        for marker in group.markers {
            edges.insert(marker.location)
            edges.insert(NSMaxRange(marker))
            edges.insert(min(marker.location + 1, ns.length))
        }
    }
    for step in stride(from: 0, to: ns.length, by: max(1, ns.length / 5)) {
        edges.insert(step)
    }
    let sorted = edges.sorted()
    let keep = 8
    let sampled = sorted.count <= keep
        ? sorted
        : (0 ..< keep).map { sorted[$0 * (sorted.count - 1) / (keep - 1)] }
    var selections = sampled.map { NSRange(location: $0, length: 0) }
    if ns.length > 12 {
        selections.append(NSRange(location: 0, length: 12))
        selections.append(NSRange(location: ns.length / 3, length: min(9, ns.length - ns.length / 3)))
    }
    return selections
}
