import SwiftUI

/// A small capsule chip: coloured text on an opaque, contrast-checked tint.
public struct ChipView: View {
    private let text: String
    private let hue: DS.Hue
    private let systemImage: String?
    @Environment(\.colorSchemeContrast) private var contrast

    public init(_ text: String, hue: DS.Hue, systemImage: String? = nil) {
        self.text = text
        self.hue = hue
        self.systemImage = systemImage
    }

    public var body: some View {
        HStack(spacing: 3) {
            if let systemImage {
                Image(systemName: systemImage)
                    .imageScale(.small)
            }
            Text(text)
        }
        .font(DS.Typography.chip)
        .lineLimit(1)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .foregroundStyle(contrast == .increased ? Color.primary : hue.chipText)
        .background(hue.chipBackground, in: Capsule())
    }
}
