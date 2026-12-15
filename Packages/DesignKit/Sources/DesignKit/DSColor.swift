import Foundation
import SwiftUI
#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

public extension DS {
    /// An sRGB colour as plain numbers, so contrast can be computed and unit tested.
    struct RGB: Equatable, Sendable {
        public let red: Double
        public let green: Double
        public let blue: Double

        public init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        /// 0xRRGGBB.
        public init(hex: UInt32) {
            self.init(
                red: Double((hex >> 16) & 0xFF) / 255,
                green: Double((hex >> 8) & 0xFF) / 255,
                blue: Double(hex & 0xFF) / 255
            )
        }

        private static func linearised(_ channel: Double) -> Double {
            channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }

        /// WCAG 2.x relative luminance.
        public var relativeLuminance: Double {
            0.2126 * Self.linearised(red) + 0.7152 * Self.linearised(green) + 0.0722 * Self.linearised(blue)
        }

        /// WCAG 2.x contrast ratio, 1...21, order-independent.
        public func contrastRatio(against other: RGB) -> Double {
            let first = relativeLuminance
            let second = other.relativeLuminance
            return (max(first, second) + 0.05) / (min(first, second) + 0.05)
        }

        /// This colour at `alpha` over an opaque `base`.
        public func composited(over base: RGB, alpha: Double) -> RGB {
            RGB(
                red: red * alpha + base.red * (1 - alpha),
                green: green * alpha + base.green * (1 - alpha),
                blue: blue * alpha + base.blue * (1 - alpha)
            )
        }

        public var color: Color {
            Color(.sRGB, red: red, green: green, blue: blue, opacity: 1)
        }
    }
}

#if canImport(AppKit)
    public typealias DSPlatformColor = NSColor
#else
    public typealias DSPlatformColor = UIColor
#endif

public extension DS {
    /// A colour that resolves per appearance (no asset catalog needed).
    static func dynamicPlatformColor(light: RGB, dark: RGB) -> DSPlatformColor {
        #if canImport(AppKit)
            NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                let rgb = isDark ? dark : light
                return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
            }
        #else
            UIColor { traits in
                let rgb = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
            }
        #endif
    }

    static func dynamicColor(light: RGB, dark: RGB) -> Color {
        color(dynamicPlatformColor(light: light, dark: dark))
    }

    /// Wraps a platform colour without copying it, so a cached platform
    /// colour gives a SwiftUI colour that resolves identically.
    static func color(_ platform: DSPlatformColor) -> Color {
        #if canImport(AppKit)
            Color(nsColor: platform)
        #else
            Color(uiColor: platform)
        #endif
    }
}
