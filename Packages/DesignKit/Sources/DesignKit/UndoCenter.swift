import Foundation
import Observation
import SwiftUI

/// One toast at a time, with an optional action (usually Undo). Owned by the app shell;
/// any view can host it with `.undoToast(center)`. Holds no persistent state.
@MainActor @Observable
public final class UndoCenter {
    public struct Toast: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let message: String
        public let systemImage: String
        public let actionTitle: String?
        public let isError: Bool
    }

    public private(set) var current: Toast?
    /// `UndoToast` sets this while VoiceOver runs: toasts then stay 20 s, not 6.
    public var prefersExtendedDuration = false

    public static let standardDuration: Duration = .seconds(6)
    public static let extendedDuration: Duration = .seconds(20)

    @ObservationIgnored private var action: (@MainActor () async -> Void)?
    @ObservationIgnored private var timer: Task<Void, Never>?

    public init() {}

    /// Replaces any toast on screen (its action is dropped) and restarts the timer.
    public func show(
        _ message: String,
        systemImage: String = "info.circle",
        actionTitle: String? = nil,
        isError: Bool = false,
        action: (@MainActor () async -> Void)? = nil
    ) {
        timer?.cancel()
        let toast = Toast(
            id: UUID(),
            message: message,
            systemImage: systemImage,
            actionTitle: actionTitle,
            isError: isError
        )
        current = toast
        self.action = action
        let delay = prefersExtendedDuration ? Self.extendedDuration : Self.standardDuration
        timer = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.dismiss(id: toast.id)
        }
    }

    /// Runs the current action once and clears the toast first, so a double tap cannot run it twice.
    public func performAction() async {
        let pending = action
        dismiss()
        await pending?()
    }

    public func dismiss() {
        timer?.cancel()
        timer = nil
        current = nil
        action = nil
    }

    /// The timer's dismiss: ignored if a newer toast has replaced `id`.
    public func dismiss(id: UUID) {
        guard current?.id == id else { return }
        dismiss()
    }
}
