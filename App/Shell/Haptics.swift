import Foundation
#if os(iOS)
    import UIKit
#endif

/// Small, consistent haptic taps. iOS only; every call is a no-op on macOS and when the
/// Settings › Feedback toggle is off (the system's own "System Haptics" switch still applies).
enum Haptics {
    enum Kind { case success, warning, impact, selection }

    static let enabledKey = "hapticsEnabled"

    /// Absent means on.
    static var isEnabled: Bool {
        (UserDefaults.standard.object(forKey: enabledKey) as? Bool) ?? true
    }

    @MainActor static func play(_ kind: Kind) {
        #if os(iOS)
            guard isEnabled else { return }
            switch kind {
            case .success:
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            case .warning:
                UINotificationFeedbackGenerator().notificationOccurred(.warning)
            case .impact:
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .selection:
                UISelectionFeedbackGenerator().selectionChanged()
            }
        #endif
    }
}
