import SwiftUI

/// The label of an icon-only control: a real title for VoiceOver, the glyph on screen,
/// and the platform's minimum hit area. Use it directly as a `Menu` label.
public struct IconLabel: View {
    public enum Size: Sendable { case small, regular, large }
    public enum Density: Sendable {
        /// 44 pt on iOS.
        case standard
        /// The Mac size on iOS too; only for strips a later spec restructures.
        case dense
    }

    private let title: String
    private let systemImage: String
    private let size: Size
    private let density: Density

    public init(_ title: String, systemImage: String, size: Size = .regular, density: Density = .standard) {
        self.title = title
        self.systemImage = systemImage
        self.size = size
        self.density = density
    }

    private var font: Font {
        switch size {
        case .small: .caption
        case .regular: .body
        case .large: .title3
        }
    }

    private var macSide: CGFloat {
        switch size {
        case .small: 20
        case .regular: 24
        case .large: 28
        }
    }

    private var side: CGFloat {
        #if os(iOS)
            density == .dense ? macSide : 44
        #else
            macSide
        #endif
    }

    public var body: some View {
        Label(title, systemImage: systemImage)
            .labelStyle(.iconOnly)
            .font(font)
            .frame(minWidth: side, minHeight: side)
            .contentShape(Rectangle())
    }
}

public struct IconButton: View {
    private let title: String
    private let systemImage: String
    private let help: String?
    private let size: IconLabel.Size
    private let density: IconLabel.Density
    private let tint: Color?
    private let action: @MainActor () -> Void

    public init(
        _ title: String,
        systemImage: String,
        help: String? = nil,
        size: IconLabel.Size = .regular,
        density: IconLabel.Density = .standard,
        tint: Color? = nil,
        action: @escaping @MainActor () -> Void
    ) {
        self.title = title
        self.systemImage = systemImage
        self.help = help
        self.size = size
        self.density = density
        self.tint = tint
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            IconLabel(title, systemImage: systemImage, size: size, density: density)
                .foregroundStyle(tint ?? Color.secondary)
        }
        .buttonStyle(.plain)
        .help(help ?? title)
    }
}

/// A full-width plain button for list rows that used `.onTapGesture`.
public struct RowButton<Content: View>: View {
    private let isSelected: Bool
    private let action: @MainActor () -> Void
    private let content: Content

    public init(
        isSelected: Bool = false,
        action: @escaping @MainActor () -> Void,
        @ViewBuilder label: () -> Content
    ) {
        self.isSelected = isSelected
        self.action = action
        content = label()
    }

    public var body: some View {
        Button(action: action) {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
