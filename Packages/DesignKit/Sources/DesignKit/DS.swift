import SwiftUI

/// The design-token namespace: spacing, radii, hit targets, type roles, palettes.
public enum DS {
    public enum Spacing {
        public static let xxs: CGFloat = 2
        public static let xs: CGFloat = 4
        public static let s: CGFloat = 8
        public static let m: CGFloat = 12
        public static let l: CGFloat = 16
        public static let xl: CGFloat = 20
        public static let xxl: CGFloat = 24
    }

    public enum Radius {
        /// Calendar colour bar.
        public static let marker: CGFloat = 1.5
        /// Fields.
        public static let control: CGFloat = 6
        /// Task cards, toasts.
        public static let card: CGFloat = 8
        /// Board columns, matrix quadrants.
        public static let panel: CGFloat = 10
    }

    public enum HitTarget {
        /// 44 pt on iOS; 24 pt on the Mac (pointer).
        public static var minimum: CGFloat {
            #if os(iOS)
                44
            #else
                24
            #endif
        }
    }

    public enum Typography {
        public static var pageTitle: Font {
            .title2.weight(.semibold)
        }

        public static var sheetTitle: Font {
            .headline
        }

        public static var sectionHeader: Font {
            .subheadline.weight(.semibold)
        }

        public static var rowTitle: Font {
            .body
        }

        public static var rowTitleCompact: Font {
            .callout
        }

        public static var rowMeta: Font {
            .caption
        }

        public static var chip: Font {
            .caption2.weight(.semibold)
        }

        public static var footnote: Font {
            .caption
        }
    }
}
