import SwiftUI
#if canImport(AppKit)
    import AppKit
#else
    import UIKit
#endif

public extension DS {
    enum Hue: String, CaseIterable, Sendable {
        case red, orange, green, teal, blue, indigo, purple, pink, brown, gray

        /// The system colour, for glyphs, dots and bars (never for caption-size text).
        public var fill: Color {
            switch self {
            case .red: .red
            case .orange: .orange
            case .green: .green
            case .teal: .teal
            case .blue: .blue
            case .indigo: .indigo
            case .purple: .purple
            case .pink: .pink
            case .brown: .brown
            case .gray: Color.secondary
            }
        }

        /// (light text, light background, dark text, dark background)
        private var values: (UInt32, UInt32, UInt32, UInt32) {
            switch self {
            case .red: (0xC40A00, 0xFFE0DE, 0xFF7C75, 0x522625)
            case .orange: (0x945600, 0xFFEED6, 0xFF9F0A, 0x523B19)
            case .green: (0x1E7434, 0xDFF6E4, 0x30D158, 0x21472C)
            case .teal: (0x1E6F7D, 0xDEF2F6, 0x40C8E0, 0x25454D)
            case .blue: (0x005EC4, 0xD6EAFF, 0x51A8FF, 0x183554)
            case .indigo: (0x4E4CD4, 0xE4E4F8, 0x9795EF, 0x2C2B4E)
            case .purple: (0x9326CA, 0xF2E3FA, 0xD189F6, 0x432B51)
            case .pink: (0xC10025, 0xFFDDE4, 0xFF7490, 0x52222E)
            case .brown: (0x755F44, 0xF0EBE5, 0xBEA789, 0x3F3730)
            case .gray: (0x646469, 0xEDEDEE, 0xA8A8AC, 0x37373A)
            }
        }

        public func chipText(dark: Bool) -> RGB {
            RGB(hex: dark ? values.2 : values.0)
        }

        public func chipBackground(dark: Bool) -> RGB {
            RGB(hex: dark ? values.3 : values.1)
        }

        /// Dynamic (resolves per appearance). Built once per hue, like
        /// `platformChipText`, so views don't make a new colour every redraw.
        public var chipText: Color {
            Self.chipTextCache[self]!
        }

        /// Dynamic, opaque. Built once per hue.
        public var chipBackground: Color {
            Self.chipBackgroundCache[self]!
        }

        private static let chipTextCache: [Hue: Color] =
            Dictionary(uniqueKeysWithValues: allCases.map { hue in
                (hue, DS.color(hue.platformChipText))
            })

        private static let chipBackgroundCache: [Hue: Color] =
            Dictionary(uniqueKeysWithValues: allCases.map { hue in
                (hue, DS.dynamicColor(light: hue.chipBackground(dark: false), dark: hue.chipBackground(dark: true)))
            })

        /// For TextKit (EditorKit). One shared instance per hue: an unnamed
        /// dynamic colour compares and describes by identity, so a fresh one
        /// per call makes every restyle look like a colour change.
        public var platformChipText: DSPlatformColor {
            Self.platformChipTextCache[self]!
        }

        private nonisolated(unsafe) static let platformChipTextCache: [Hue: DSPlatformColor] =
            Dictionary(uniqueKeysWithValues: allCases.map { hue in
                (hue, DS.dynamicPlatformColor(light: hue.chipText(dark: false), dark: hue.chipText(dark: true)))
            })
    }

    enum Palette {
        /// P1 red, P2 orange, P3 blue, P4 / nil / anything else gray.
        public static func priority(_ priority: Int?) -> Hue {
            switch priority {
            case 1: .red
            case 2: .orange
            case 3: .blue
            default: .gray
            }
        }

        /// discuss teal, waiting orange, next green, someday gray, followup blue;
        /// nil or unknown is indigo (a bare @person item reads as delegated).
        public static func kind(_ kind: String?) -> Hue {
            switch kind {
            case "discuss": .teal
            case "waiting": .orange
            case "next": .green
            case "someday": .gray
            case "followup": .blue
            default: .indigo
            }
        }

        /// The 8 label hues in their stored order (override indexes point into it).
        public static let labels: [Hue] = [.blue, .green, .orange, .purple, .pink, .teal, .indigo, .brown]

        /// `override` (an index into `labels`) wins when valid; otherwise the label's
        /// unicode scalars are folded, then `labels[abs(result) % labels.count]`.
        public static func labelHue(for label: String, override: Int? = nil) -> Hue {
            if let override, labels.indices.contains(override) {
                return labels[override]
            }
            let folded = label.unicodeScalars.reduce(5381) { ($0 << 5) &+ $0 &+ Int($1.value) }
            return labels[abs(folded) % labels.count]
        }
    }

    enum Colors {
        public static var surfaceHeader: Color {
            #if canImport(AppKit)
                Color(nsColor: .windowBackgroundColor)
            #else
                Color(uiColor: .systemBackground)
            #endif
        }

        public static var selectedFill: Color {
            Color.accentColor.opacity(0.18)
        }

        public static var currentFill: Color {
            Color.accentColor.opacity(0.08)
        }

        public static var dangerText: Color {
            Hue.red.chipText
        }

        public static var warningText: Color {
            Hue.orange.chipText
        }

        public static var successText: Color {
            Hue.green.chipText
        }
    }
}
