import SwiftUI

/// The toast itself. Host it with `.undoToast(center)`, which also posts the
/// VoiceOver announcement and lengthens the timeout under VoiceOver: those
/// handlers live on the host, because this view is empty between toasts.
public struct UndoToast: View {
    private let center: UndoCenter

    public init(center: UndoCenter) {
        self.center = center
    }

    public var body: some View {
        if let toast = center.current {
            HStack(spacing: DS.Spacing.s) {
                Image(systemName: toast.systemImage)
                    .accessibilityHidden(true)
                    .foregroundStyle(toast.isError ? DS.Colors.dangerText : Color.secondary)
                Text(toast.message)
                    .lineLimit(2)
                Spacer(minLength: DS.Spacing.xs)
                if let actionTitle = toast.actionTitle {
                    Button(actionTitle) {
                        Task { await center.performAction() }
                    }
                    .buttonStyle(.borderless)
                    .fontWeight(.semibold)
                }
                Button {
                    center.dismiss()
                } label: {
                    Label("Dismiss", systemImage: "xmark")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
            }
            .font(.callout)
            .padding(.horizontal, DS.Spacing.m)
            .padding(.vertical, DS.Spacing.s)
            .background(DS.Colors.surfaceHeader, in: RoundedRectangle(cornerRadius: DS.Radius.card))
            .overlay(RoundedRectangle(cornerRadius: DS.Radius.card).strokeBorder(.quaternary))
            .frame(maxWidth: 520)
            .padding(.horizontal, DS.Spacing.m)
            .padding(.bottom, DS.Spacing.s)
        }
    }
}

/// Attaches the toast and its announcement handlers to the host view, which
/// is always in the hierarchy (an empty `Group` may never run `onChange`).
private struct UndoToastHost: ViewModifier {
    let center: UndoCenter
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) { UndoToast(center: center) }
            .onChange(of: voiceOverEnabled, initial: true) {
                center.prefersExtendedDuration = voiceOverEnabled
            }
            .onChange(of: center.current?.id) {
                if let toast = center.current {
                    let spoken = toast.actionTitle.map { "\(toast.message). \($0) available." } ?? toast.message
                    AccessibilityNotification.Announcement(spoken).post()
                }
            }
    }
}

public extension View {
    /// Hosts the centre's toast at the bottom of this view, and announces
    /// each new toast to VoiceOver.
    func undoToast(_ center: UndoCenter) -> some View {
        modifier(UndoToastHost(center: center))
    }
}
