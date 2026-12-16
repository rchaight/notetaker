import DesignKit
import Foundation
import MarkdownKit

#if canImport(AppKit)
    import AppKit

    public typealias PlatformFont = NSFont
    public typealias PlatformFontDescriptor = NSFontDescriptor
    public typealias PlatformColor = NSColor
#else
    import UIKit

    public typealias PlatformFont = UIFont
    public typealias PlatformFontDescriptor = UIFontDescriptor
    public typealias PlatformColor = UIColor
#endif

/// Maps markdown element kinds to text attributes. One theme drives the
/// whole editor so typography stays coherent; swap themes wholesale for
/// appearance options later.
///
/// @unchecked Sendable: value struct whose stored platform colors are
/// immutable class instances; fonts are derived on access.
public struct MarkdownTheme: @unchecked Sendable {
    public var baseFontSize: CGFloat
    /// "system" | "serif" | "rounded" | "mono" — applied to body AND
    /// headings; code spans stay monospaced regardless.
    public var fontDesign: String
    public var textColor: PlatformColor
    public var accentColor: PlatformColor
    public var codeBackground: PlatformColor
    public var secondaryColor: PlatformColor

    /// The platform's own Body size: 17 pt on iPhone at the default Dynamic Type setting,
    /// 13 pt on macOS. This is the launch-time value; it is no longer used for scaling
    /// (see `EditorTextScaling`).
    public static let systemBodySize: CGFloat = PlatformFont.preferredFont(forTextStyle: .body).pointSize

    public static let `default` = MarkdownTheme(
        baseFontSize: systemBodySize,
        textColor: .labelColorCompat,
        accentColor: .tintColorCompat,
        codeBackground: .codeBackgroundCompat,
        secondaryColor: .secondaryLabelColorCompat
    )

    public init(
        baseFontSize: CGFloat,
        fontDesign: String = "system",
        textColor: PlatformColor,
        accentColor: PlatformColor,
        codeBackground: PlatformColor,
        secondaryColor: PlatformColor
    ) {
        self.baseFontSize = baseFontSize
        self.fontDesign = fontDesign
        self.textColor = textColor
        self.accentColor = accentColor
        self.codeBackground = codeBackground
        self.secondaryColor = secondaryColor
    }

    /// "yellow" | "orange" | "pink" | "green" | "blue" — ⌘F match color.
    public var findHighlightName: String = "yellow"
    /// How much of each level's default enlargement to apply: 1 = the
    /// standard scale, 0 = headings the same size as body text (user
    /// request: "the headers to be smaller"). Applied in every mode.
    public var headingScale: CGFloat = 1.0

    /// A user-customized copy (Settings drives size + design + find color).
    public func customized(
        baseFontSize: CGFloat, fontDesign: String, findHighlight: String = "yellow",
        headingScale: CGFloat = 1.0
    ) -> MarkdownTheme {
        var theme = self
        theme.baseFontSize = baseFontSize
        theme.fontDesign = fontDesign
        theme.findHighlightName = findHighlight
        theme.headingScale = headingScale
        return theme
    }

    /// Vivid, opaque-ish so matches jump out (user request: BOLD color).
    public var findHighlightColor: PlatformColor {
        let base: PlatformColor = switch findHighlightName {
        case "orange": .systemOrange
        case "pink": .systemPink
        case "green": .systemGreen
        case "blue": .systemBlue
        default: .systemYellow
        }
        return base.withAlphaComponent(0.55)
    }

    private var systemDesign: PlatformFontDescriptor.SystemDesign? {
        switch fontDesign {
        case "serif": .serif
        case "rounded": .rounded
        case "mono": .monospaced
        default: nil
        }
    }

    func designedFont(size: CGFloat, bold: Bool = false) -> PlatformFont {
        let base = bold
            ? PlatformFont.boldSystemFont(ofSize: size)
            : PlatformFont.systemFont(ofSize: size)
        guard let design = systemDesign,
              let descriptor = base.fontDescriptor.withDesign(design)
        else { return base }
        #if canImport(AppKit)
            return PlatformFont(descriptor: descriptor, size: size) ?? base
        #else
            return PlatformFont(descriptor: descriptor, size: size)
        #endif
    }

    public var baseFont: PlatformFont {
        designedFont(size: baseFontSize)
    }

    public var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: baseFont, .foregroundColor: textColor]
    }

    /// Multipliers for heading levels 1–6. macOS takes the system text styles (H1 = Title 2,
    /// H2 = Title 3, H3-H6 = body size, bold). On iPhone those read too big, so H1 is 18 pt
    /// (a fixed 18:17 ratio to the reference body size, so it scales with the effective size)
    /// and H2-H6 are bold body.
    /// `ReadingStyle.headingScales` derives the same ladder; keep the two in step.
    static let headingScales: [CGFloat] = {
        #if canImport(AppKit)
            func ratio(_ style: PlatformFont.TextStyle) -> CGFloat {
                PlatformFont.preferredFont(forTextStyle: style).pointSize / systemBodySize
            }
            return [ratio(.title2), ratio(.title3), 1.0, 1.0, 1.0, 1.0]
        #else
            return [18 / EditorTextScaling.referenceBodySize, 1.0, 1.0, 1.0, 1.0, 1.0]
        #endif
    }()

    public func headingFont(level: Int) -> PlatformFont {
        let scale = 1 + (Self.headingScales[min(max(level, 1), 6) - 1] - 1) * headingScale
        return designedFont(size: (baseFontSize * scale).rounded(), bold: true)
    }

    public var tableHeaderFont: PlatformFont {
        .boldSystemFont(ofSize: baseFontSize * 0.95)
    }

    public var monoFont: PlatformFont {
        .monospacedSystemFont(ofSize: baseFontSize * 0.93, weight: .regular)
    }

    /// Live Preview: markers off the cursor line collapse to a hair-width,
    /// fully transparent run — attributes only, characters untouched.
    public var hiddenMarkerAttributes: [NSAttributedString.Key: Any] {
        [.font: PlatformFont.systemFont(ofSize: 0.01), .foregroundColor: PlatformColor.clear]
    }

    // MARK: - Stable blocks (tables, frontmatter)

    /// Table lines: monospaced in BOTH caret states so the pipe columns line
    /// up once the source is aligned (`TableEditing.aligned` runs on leave).
    /// One rendering means entering a table changes nothing but the caret.
    public var tableFont: PlatformFont {
        .monospacedSystemFont(ofSize: baseFontSize * 0.93, weight: .regular)
    }

    /// Pipes and separator-row dashes: full size, receded. They ARE the
    /// column separators, so they are never cleared and never collapsed —
    /// a 0.01pt run would take the row's height with it.
    public var tableSeparatorColor: PlatformColor {
        secondaryColor.withAlphaComponent(0.45)
    }

    /// The frontmatter card's fill — the same in both caret states, so
    /// entering the block cannot resize or repaint it.
    public var frontmatterCardBackground: PlatformColor {
        surfaceBackground
    }

    /// Frontmatter body metrics: small and monospaced so `key: value` pairs
    /// read as metadata, not prose. The SAME metrics apply whether or not
    /// the caret is inside the block — only the colors below change.
    public var frontmatterFont: PlatformFont {
        .monospacedSystemFont(ofSize: (baseFontSize * 0.8).rounded(), weight: .regular)
    }

    /// The `key:` half, emphasized at the body's exact point size (a size
    /// change here would reflow the card).
    public var frontmatterKeyFont: PlatformFont {
        .monospacedSystemFont(ofSize: (baseFontSize * 0.8).rounded(), weight: .semibold)
    }

    /// `focused` (the caret is inside the block) lifts the color only —
    /// never the font, never the paragraph style.
    public func frontmatterAttributes(focused: Bool) -> [NSAttributedString.Key: Any] {
        [
            .font: frontmatterFont,
            .foregroundColor: focused ? secondaryColor : focusDimColor,
            .paragraphStyle: frontmatterParagraphStyle,
        ]
    }

    public func frontmatterKeyAttributes(focused: Bool) -> [NSAttributedString.Key: Any] {
        [
            .font: frontmatterKeyFont,
            .foregroundColor: focused ? textColor : secondaryColor,
            .paragraphStyle: frontmatterParagraphStyle,
        ]
    }

    /// The `---` fences: dimmed, never hidden. Hiding them collapsed the
    /// row and moved the whole note — the jump this replaces.
    public func frontmatterFenceAttributes(focused: Bool) -> [NSAttributedString.Key: Any] {
        [
            .font: frontmatterFont,
            .foregroundColor: focused
                ? secondaryColor.withAlphaComponent(0.7)
                : focusDimColor.withAlphaComponent(0.7),
            .paragraphStyle: frontmatterParagraphStyle,
        ]
    }

    /// Insets the card's text clear of its rounded edge. Head indents only:
    /// paragraph spacing would change the block's height.
    var frontmatterParagraphStyle: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = 12
        style.headIndent = 12
        return style
    }

    /// The clickable "[ ]" / "[x]" checkbox token — sized up so the ○/●
    /// bubble glyph reads like the To-Do tab's check bubble.
    public func checkboxTokenAttributes(checked: Bool) -> [NSAttributedString.Key: Any] {
        [
            .font: PlatformFont.monospacedSystemFont(
                ofSize: (baseFontSize * 1.25).rounded(), weight: .semibold
            ),
            .foregroundColor: checked ? secondaryColor : accentColor,
        ]
    }

    public func attributes(for kind: MarkdownElementKind) -> [NSAttributedString.Key: Any] {
        switch kind {
        case let .heading(level):
            [.font: headingFont(level: level)]
        case .strong:
            [.font: designedFont(size: baseFontSize, bold: true)]
        case .emphasis:
            [.font: italicFont]
        case .strikethrough:
            [.strikethroughStyle: NSUnderlineStyle.single.rawValue,
             .foregroundColor: secondaryColor]
        case .inlineCode:
            [.font: monoFont, .backgroundColor: codeBackground]
        case .codeBlock:
            // The drawn card supplies the background; a per-run color on
            // top would double-tint.
            [.font: monoFont]
        case .link:
            [.foregroundColor: accentColor,
             .underlineStyle: NSUnderlineStyle.single.rawValue]
        case .blockQuote:
            [.foregroundColor: secondaryColor, .paragraphStyle: quoteParagraphStyle]
        case .taskCheckbox(checked: true):
            [.strikethroughStyle: NSUnderlineStyle.single.rawValue,
             .foregroundColor: secondaryColor]
        case .wikilink:
            [.foregroundColor: accentColor,
             .underlineStyle: NSUnderlineStyle.single.rawValue]
        case .highlightMark:
            [.backgroundColor: highlightBackground]
        case let .tag(name):
            // Pill background is DRAWN (TagChipLayoutFragment) — the
            // attribute version filled the whole line height with square
            // corners (user screenshot).
            [
                .foregroundColor: Self.tagColor(name),
                .font: designedFont(size: baseFontSize * 0.88, bold: true),
            ]
        case .mention:
            [
                .foregroundColor: Self.mentionColor,
                .font: designedFont(size: baseFontSize * 0.88, bold: true),
            ]
        case let .kindToken(kind):
            [
                .foregroundColor: Self.kindColor(kind),
                .font: designedFont(size: baseFontSize * 0.88, bold: true),
            ]
        case .listItem, .taskCheckbox, .thematicBreak, .table, .image:
            [:]
        }
    }

    // MARK: - Source

    /// Source: weight, slant and foreground colour only, always at
    /// `baseFontSize` in the theme's design, so a monospaced font lines up.
    public func sourceAttributes(for kind: MarkdownElementKind) -> [NSAttributedString.Key: Any] {
        switch kind {
        case .heading, .strong:
            [.font: designedFont(size: baseFontSize, bold: true)]
        case .emphasis:
            [.font: italicFont]
        case .strikethrough, .blockQuote, .taskCheckbox(checked: true):
            [.foregroundColor: secondaryColor]
        case .link, .wikilink:
            [.foregroundColor: accentColor]
        case let .tag(name):
            [.foregroundColor: Self.tagColor(name)]
        case .mention:
            [.foregroundColor: Self.mentionColor]
        case let .kindToken(kind):
            [.foregroundColor: Self.kindColor(kind)]
        case .inlineCode, .codeBlock, .highlightMark, .listItem, .taskCheckbox, .thematicBreak, .table, .image:
            [:]
        }
    }

    /// Source's clickable "[ ]" / "[x]": the characters as typed, in colour.
    public func sourceCheckboxTokenAttributes(checked: Bool) -> [NSAttributedString.Key: Any] {
        [.foregroundColor: checked ? secondaryColor : accentColor]
    }

    /// Source's frontmatter block, fences included: plain and dimmed.
    public var sourceFrontmatterAttributes: [NSAttributedString.Key: Any] {
        [.font: baseFont, .foregroundColor: focusDimColor]
    }

    /// The chip fragment sizes pills from these metrics so the pill hugs
    /// the glyphs evenly instead of filling the line box.
    public var tagChipFont: PlatformFont {
        designedFont(size: baseFontSize * 0.88, bold: true)
    }

    /// `@mention` text and pill: DesignKit's indigo, as Reading mode and
    /// the task chips use it.
    static var mentionColor: PlatformColor {
        DS.Hue.indigo.platformChipText
    }

    static func kindColor(_ kind: String) -> PlatformColor {
        DS.Palette.kind(kind).platformChipText
    }

    /// Overrides cached briefly: attributes(for:) runs per tag per restyle.
    private nonisolated(unsafe) static var overrideCache:
        (map: [String: Int], stamp: Date)?

    /// Per-tag colors matching the To-Do tab's label chips EXACTLY: same
    /// DesignKit palette and fold (`DS.Palette.labelHue`) and the same
    /// "labelColors" override store — pick a chip color anywhere, it
    /// applies everywhere.
    static func tagColor(_ name: String) -> PlatformColor {
        let now = Date()
        let overrides: [String: Int]
        if let cached = overrideCache, now.timeIntervalSince(cached.stamp) < 2 {
            overrides = cached.map
        } else {
            let raw = UserDefaults.standard.string(forKey: "labelColors") ?? "{}"
            overrides = (try? JSONDecoder().decode([String: Int].self, from: Data(raw.utf8))) ?? [:]
            overrideCache = (overrides, now)
        }
        return DS.Palette.labelHue(for: name, override: overrides[name]).platformChipText
    }

    /// Marker-pen tint for `==highlight==` runs; translucent so it adapts to
    /// both appearances.
    public var highlightBackground: PlatformColor {
        PlatformColor.systemYellow.withAlphaComponent(0.30)
    }

    // MARK: - Surface tokens

    /// The writing surface. Dark stays off pure black (halation guidance:
    /// ~#1C1C1E, matching system grouped backgrounds) and light stays paper
    /// white; both resolve dynamically with the appearance.
    public var editorBackground: PlatformColor {
        Self.dynamicColor(
            light: PlatformColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
            dark: PlatformColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1.0)
        )
    }

    /// Raised elements over the writing surface (cards, badges).
    public var surfaceBackground: PlatformColor {
        Self.dynamicColor(
            light: PlatformColor(red: 0.96, green: 0.96, blue: 0.97, alpha: 1.0),
            dark: PlatformColor(red: 0.17, green: 0.17, blue: 0.18, alpha: 1.0)
        )
    }

    /// Blockquote bar/tint token (consumed by the quote rendering pass).
    public var quoteAccent: PlatformColor {
        accentColor.withAlphaComponent(0.75)
    }

    /// Vertical room reserved under a standalone image line for its
    /// drawn thumbnail (thumbnail max height + gap). Large images cap here
    /// rather than blowing out the line — aspect ratio is preserved.
    public static let imageThumbnailHeight: CGFloat = 280
    public var imageParagraphStyle: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = Self.imageThumbnailHeight + 10
        return style
    }

    /// Live Preview's indent per list nesting level (`ListIndentLayout`):
    /// 22 pt at the default text size, scaling with zoom and Dynamic Type,
    /// so subtasks read as children (user request) however the file
    /// spells its nesting.
    public var listLevelIndent: CGFloat {
        (22 * baseFontSize / EditorFontPreferences.defaultSize).rounded()
    }

    /// Indents quote text clear of the drawn accent bar.
    var quoteParagraphStyle: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.firstLineHeadIndent = 14
        style.headIndent = 14
        return style
    }

    /// Focus mode: paragraphs away from the cursor recede to this color.
    public var focusDimColor: PlatformColor {
        #if canImport(AppKit)
            .tertiaryLabelColor
        #else
            .tertiaryLabel
        #endif
    }

    /// Selection tint derived from the accent so selected runs, the caret,
    /// and links all share one hue.
    public var selectionBackground: PlatformColor {
        accentColor.withAlphaComponent(0.25)
    }

    static func dynamicColor(light: PlatformColor, dark: PlatformColor) -> PlatformColor {
        #if canImport(AppKit)
            NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            }
        #else
            UIColor { traits in
                traits.userInterfaceStyle == .dark ? dark : light
            }
        #endif
    }

    private var italicFont: PlatformFont {
        #if canImport(AppKit)
            NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
        #else
            if let descriptor = baseFont.fontDescriptor.withSymbolicTraits(.traitItalic) {
                UIFont(descriptor: descriptor, size: baseFontSize)
            } else {
                baseFont
            }
        #endif
    }
}

private extension PlatformColor {
    static var labelColorCompat: PlatformColor {
        #if canImport(AppKit)
            .labelColor
        #else
            .label
        #endif
    }

    static var secondaryLabelColorCompat: PlatformColor {
        #if canImport(AppKit)
            .secondaryLabelColor
        #else
            .secondaryLabel
        #endif
    }

    static var tintColorCompat: PlatformColor {
        #if canImport(AppKit)
            .controlAccentColor
        #else
            .tintColor
        #endif
    }

    static var codeBackgroundCompat: PlatformColor {
        #if canImport(AppKit)
            NSColor.labelColor.withAlphaComponent(0.06)
        #else
            UIColor.label.withAlphaComponent(0.06)
        #endif
    }
}
