@testable import DesignKit
import Testing

struct ContrastTests {
    @Test func blackOnWhiteIs21() {
        let black = DS.RGB(hex: 0x000000)
        let white = DS.RGB(hex: 0xFFFFFF)
        #expect(abs(black.contrastRatio(against: white) - 21) < 0.01)
        #expect(abs(white.contrastRatio(against: black) - 21) < 0.01)
    }

    @Test func knownGreys() {
        let white = DS.RGB(hex: 0xFFFFFF)
        #expect(abs(DS.RGB(hex: 0x777777).contrastRatio(against: white) - 4.48) < 0.01)
        #expect(abs(DS.RGB(hex: 0x767676).contrastRatio(against: white) - 4.54) < 0.01)
    }

    @Test func compositing() {
        let result = DS.RGB(hex: 0xFF0000).composited(over: DS.RGB(hex: 0xFFFFFF), alpha: 0.5)
        #expect(abs(result.red - 1.0) < 0.001)
        #expect(abs(result.green - 0.5) < 0.001)
        #expect(abs(result.blue - 0.5) < 0.001)
    }

    @Test func everyChipPairMeetsAA() {
        for hue in DS.Hue.allCases {
            for dark in [false, true] {
                let ratio = hue.chipText(dark: dark).contrastRatio(against: hue.chipBackground(dark: dark))
                #expect(ratio >= 4.5, "\(hue) dark=\(dark) ratio \(ratio)")
            }
        }
    }

    @Test func chipTextOnPlainSurfaces() {
        let lightSurfaces = [0xFFFFFF, 0xF2F2F7, 0xECECEC].map { DS.RGB(hex: UInt32($0)) }
        let darkSurfaces = [0x000000, 0x1C1C1E, 0x323232].map { DS.RGB(hex: UInt32($0)) }
        for hue in DS.Hue.allCases {
            for surface in lightSurfaces {
                let ratio = hue.chipText(dark: false).contrastRatio(against: surface)
                #expect(ratio >= 4.5, "\(hue) light ratio \(ratio)")
            }
            for surface in darkSurfaces {
                let ratio = hue.chipText(dark: true).contrastRatio(against: surface)
                #expect(ratio >= 4.5, "\(hue) dark ratio \(ratio)")
            }
        }
    }

    @Test func tableValues() {
        #expect(DS.Hue.red.chipText(dark: false) == DS.RGB(hex: 0xC40A00))
        #expect(DS.Hue.orange.chipBackground(dark: true) == DS.RGB(hex: 0x523B19))
        #expect(DS.Hue.gray.chipBackground(dark: false) == DS.RGB(hex: 0xEDEDEE))
    }
}
