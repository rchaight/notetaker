@testable import DesignKit
import Testing

struct PaletteTests {
    /// EditorKit's incremental restyle compares attributes against a full
    /// restyle; a new colour instance per call would never compare equal.
    @Test func platformChipTextIsStablePerHue() {
        for hue in DS.Hue.allCases {
            #expect(hue.platformChipText === hue.platformChipText)
        }
    }

    /// SwiftUI chip colours are built once per hue too: the same value
    /// every call, so a redraw never sees a "new" colour.
    @Test func chipColoursAreStablePerHue() {
        for hue in DS.Hue.allCases {
            #expect(hue.chipText == hue.chipText)
            #expect(hue.chipBackground == hue.chipBackground)
        }
    }

    @Test func priorityHues() {
        #expect(DS.Palette.priority(1) == .red)
        #expect(DS.Palette.priority(2) == .orange)
        #expect(DS.Palette.priority(3) == .blue)
        #expect(DS.Palette.priority(4) == .gray)
        #expect(DS.Palette.priority(nil) == .gray)
        #expect(DS.Palette.priority(9) == .gray)
    }

    @Test func kindHues() {
        #expect(DS.Palette.kind("discuss") == .teal)
        #expect(DS.Palette.kind("waiting") == .orange)
        #expect(DS.Palette.kind("next") == .green)
        #expect(DS.Palette.kind("someday") == .gray)
        #expect(DS.Palette.kind("followup") == .blue)
        #expect(DS.Palette.kind(nil) == .indigo)
        #expect(DS.Palette.kind("bogus") == .indigo)
    }

    @Test func labelHashIsStable() {
        #expect(DS.Palette.labelHue(for: "admin") == .indigo)
        #expect(DS.Palette.labelHue(for: "api") == .brown)
        #expect(DS.Palette.labelHue(for: "milestone") == .teal)
        #expect(DS.Palette.labelHue(for: "work") == .blue)
        #expect(DS.Palette.labelHue(for: "a") == .indigo)
    }

    @Test func labelOverride() {
        #expect(DS.Palette.labelHue(for: "admin", override: 2) == .orange)
        #expect(DS.Palette.labelHue(for: "admin", override: 99) == .indigo)
        #expect(DS.Palette.labelHue(for: "admin", override: -1) == .indigo)
    }

    @Test func labelsOrder() {
        #expect(DS.Palette.labels == [.blue, .green, .orange, .purple, .pink, .teal, .indigo, .brown])
    }
}
