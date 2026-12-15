import SwiftUI

extension View {
    /// iOS, `action` non-nil: a leading "Browse" nav-bar button, plus a 20 pt strip on the leading
    /// edge whose rightward drag (60 pt or more, under 40 pt vertical) calls `action`, so the edge
    /// swipe still goes back. macOS, or nil: returns `self`.
    @ViewBuilder
    func browseBackButton(_ action: (() -> Void)?) -> some View {
        #if os(iOS)
            if let action {
                toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: action) {
                            Label("Browse", systemImage: "chevron.backward")
                                .labelStyle(.titleAndIcon)
                        }
                    }
                }
                .overlay(alignment: .leading) {
                    Color.clear
                        .frame(width: 20)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 20).onEnded { value in
                                if value.translation.width > 60, abs(value.translation.height) < 40 {
                                    action()
                                }
                            }
                        )
                        .accessibilityHidden(true)
                }
            } else {
                self
            }
        #else
            self
        #endif
    }
}
