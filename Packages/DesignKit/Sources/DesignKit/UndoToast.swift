import SwiftUI

public struct UndoToast: View {
    private let center: UndoCenter
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled

    public init(center: UndoCenter) {
        self.center = center
    }

    public var body: some View {
        Group {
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
    /// Hosts the centre's toast at the bottom of this view.
    func undoToast(_ center: UndoCenter) -> some View {
        overlay(alignment: .bottom) { UndoToast(center: center) }
    }
}
