import SwiftUI

private struct FloatingGlass: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background(DS.Colors.surfaceHeader, in: Capsule())
        } else {
            content.glassEffect(.regular, in: .capsule)
        }
    }
}

public extension View {
    /// The one sanctioned glass use: a small floating chip over content. Falls back to an
    /// opaque capsule when Reduce Transparency is on. Never on Mac headers (CLAUDE.md trap).
    func dsFloatingGlass() -> some View {
        modifier(FloatingGlass())
    }
}
