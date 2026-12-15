import SwiftUI
#if canImport(AppKit)
    import AppKit
#endif

/// How a stored editor size and the system text size combine (spec ux-foundation/05).
public enum EditorTextScaling {
    /// Body size at the standard text size: 17 pt on iOS; the system body size on the Mac.
    public static let referenceBodySize: CGFloat = {
        #if canImport(AppKit)
            NSFont.preferredFont(forTextStyle: .body).pointSize
        #else
            17
        #endif
    }()

    public static let minEffectiveSize: CGFloat = 9
    public static let maxEffectiveSize: CGFloat = 120

    /// Apple's body point size for each Dynamic Type size (iOS). Pure.
    public static func iOSBodySize(for size: DynamicTypeSize) -> CGFloat {
        switch size {
        case .xSmall: 14
        case .small: 15
        case .medium: 16
        case .large: 17
        case .xLarge: 19
        case .xxLarge: 21
        case .xxxLarge: 23
        case .accessibility1: 28
        case .accessibility2: 33
        case .accessibility3: 40
        case .accessibility4: 47
        case .accessibility5: 53
        @unknown default: 17
        }
    }

    /// The body size to scale against right now: the table on iOS, the reference on the Mac
    /// (which has no Dynamic Type, so the ratio is always 1 there).
    public static func bodySize(for size: DynamicTypeSize) -> CGFloat {
        #if canImport(AppKit)
            referenceBodySize
        #else
            iOSBodySize(for: size)
        #endif
    }

    /// stored × bodySize ÷ reference, rounded to a whole point, clamped to min/max.
    public static func effectiveSize(
        stored: CGFloat,
        bodySize: CGFloat,
        referenceBodySize: CGFloat = EditorTextScaling.referenceBodySize
    ) -> CGFloat {
        guard referenceBodySize > 0 else { return stored }
        return min(max((stored * bodySize / referenceBodySize).rounded(), minEffectiveSize), maxEffectiveSize)
    }
}
