@testable import EditorKit
import SwiftUI
import Testing

struct EditorTextScalingTests {
    @Test func bodySizeTable() {
        let expected: [(DynamicTypeSize, CGFloat)] = [
            (.xSmall, 14), (.small, 15), (.medium, 16), (.large, 17), (.xLarge, 19), (.xxLarge, 21),
            (.xxxLarge, 23), (.accessibility1, 28), (.accessibility2, 33), (.accessibility3, 40),
            (.accessibility4, 47), (.accessibility5, 53),
        ]
        for (size, points) in expected {
            #expect(EditorTextScaling.iOSBodySize(for: size) == points)
        }
    }

    @Test func tableIsMonotonic() {
        let sizes = DynamicTypeSize.allCases.map { EditorTextScaling.iOSBodySize(for: $0) }
        for (a, b) in zip(sizes, sizes.dropFirst()) {
            #expect(a < b)
        }
    }

    @Test func standardSizeIsIdentity() {
        #expect(EditorTextScaling.effectiveSize(stored: 17, bodySize: 17, referenceBodySize: 17) == 17)
        #expect(EditorTextScaling.effectiveSize(stored: 22, bodySize: 17, referenceBodySize: 17) == 22)
    }

    @Test func scalesWithTheSystemSize() {
        #expect(EditorTextScaling.effectiveSize(stored: 17, bodySize: 40, referenceBodySize: 17) == 40)
        #expect(EditorTextScaling.effectiveSize(stored: 17, bodySize: 53, referenceBodySize: 17) == 53)
        #expect(EditorTextScaling.effectiveSize(stored: 20, bodySize: 19, referenceBodySize: 17) == 22)
        #expect(EditorTextScaling.effectiveSize(stored: 17, bodySize: 14, referenceBodySize: 17) == 14)
    }

    @Test func preferenceAndSystemCompose() {
        #expect(EditorTextScaling.effectiveSize(stored: 34, bodySize: 28, referenceBodySize: 17) == 56)
    }

    @Test func clampsToTheEffectiveRange() {
        #expect(EditorTextScaling.effectiveSize(stored: 40, bodySize: 53, referenceBodySize: 17) == 120)
        #expect(EditorTextScaling.effectiveSize(stored: 11, bodySize: 14, referenceBodySize: 17) == 9)
        #expect(EditorTextScaling.effectiveSize(stored: 5, bodySize: 14, referenceBodySize: 17) == 9)
    }

    @Test func zeroReferenceIsSafe() {
        #expect(EditorTextScaling.effectiveSize(stored: 17, bodySize: 17, referenceBodySize: 0) == 17)
    }

    @Test func macHasNoDynamicType() {
        #if canImport(AppKit)
            #expect(EditorTextScaling.bodySize(for: .accessibility3) == EditorTextScaling.referenceBodySize)
        #endif
    }

    @Test func accessibilitySizesAreReachable() {
        let size = EditorTextScaling.effectiveSize(
            stored: EditorFontPreferences.defaultSize,
            bodySize: EditorTextScaling.iOSBodySize(for: .accessibility5),
            referenceBodySize: 17
        )
        #expect(size > 28)
    }
}
