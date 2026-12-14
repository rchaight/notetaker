# A1 — DesignKit: tokens, contrast-checked chips, `IconButton`, `UndoCenter`

Branch `ui/a1-designkit` · commit prefix `UI A1:` · wave 1 (alone) · model: sonnet.

## Scope

1. New package `Packages/DesignKit` (SwiftUI-only leaf, with a test target): `DS` tokens, `ChipView`, `IconLabel` / `IconButton` / `RowButton`, `UndoCenter` / `UndoToast`, one glass helper.
2. Adopt it where palettes are duplicated today: `TaskChips.swift`, `TodoView.priorityColor`, `MarkdownTheme` (EditorKit), the widget's "≤ 2 = red" rule, `Color.headerBackground`, the four selection-tint opacities.
3. Plant the `TodoView.deleteTasks(_:)` seam that A2 and A4 build on in wave 2.

Nothing else changes: no layout change, no new behaviour. `IconButton`, `RowButton` and `UndoToast` ship unused by the app in this spec (A2–A4 adopt them); their tests keep them honest.

## Verified findings (`main` @ `990f0f0`)

- **Chip contrast fails in light mode.** `PriorityChip`, `MeetingChip`, `LabelChips` draw the hue as text on a 16 % tint of the same hue at `caption2` (`App/Todo/TaskChips.swift:63-72`, `:85-99`, `:107-112`). Computed sRGB contrast of the system light colours on that tint over white: red 2.86, orange 1.93, green 1.95, teal 2.23, blue 3.26, indigo 4.51, purple 3.38, pink 2.91, brown 2.96, gray 2.78. Only indigo reaches 4.5:1. Dark mode over `#1C1C1E` is better (orange 6.10, green 6.21, teal 6.24) but blue 3.86, indigo 2.89, purple 3.95, pink 4.08, red 4.17, brown 4.35, gray 4.14 still fail.
- **Priority colours exist four times and disagree.** `TaskChipStyle.priorityColor` (`TaskChips.swift:12-19`) and a private copy `TodoView.priorityColor` (`TodoView.swift:836-843`, used at `:710`) say P1 red / P2 orange / P3 blue; the widget (`Widgets/TodayTasksWidget.swift:78`) and the project board (`ProjectBoardView.swift:91`) say "≤ 2 is red, else accent/secondary".
- **`?kind` colours exist twice.** `TaskChipStyle.kindColor` (`TaskChips.swift:24-33`: discuss teal, waiting orange, next green, someday gray, followup blue, none indigo) and `MarkdownTheme.kindColor` (`MarkdownTheme.swift:306-314`: same hues as `NSColor`/`UIColor`, unknown → teal). Mentions are `systemIndigo` (`MarkdownTheme.swift:284`). Meetings rows use a third scheme (`MeetingsView.swift:221-258`: accent / blue / orange / blue / secondary) — A2 changes those when it rewrites the rows.
- **Label palette exists twice**, same order and same hash: `TaskChipStyle.palette` + `labelColor` (`TaskChips.swift:9`, `:35-43`) and `MarkdownTheme.tagPalette` + `tagColor` (`MarkdownTheme.swift:316-340`). Both read the `labelColors` override JSON from `UserDefaults`. ReadingKit has no copy: the app hands it closures (`NotesView.swift:1837-1839`).
- **One semantic colour**, `Color.headerBackground`, defined at the bottom of `MeetingsView.swift:462-472` and used at `MeetingsView.swift:176`, `NotesView.swift:867`, `:931`, `:1013`, `:1135`, `CalendarView.swift:92`.
- **Selection tint at four opacities**: 0.18 (`TodoView.swift:337`, `:348`, `NotesView.swift:2337`, `MeetingsView.swift:89`), 0.14 (`TodoView.swift:741`), 0.22 (`NotesView.swift:2708`), 0.08 for the current calendar event (`CalendarView.swift:228`).
- **One `.glassEffect`** in the app: the word-count chip, `NotesView.swift:1643`.
- **CI tests every package directory** (`.github/workflows/ci.yml` "Package tests" loops `Packages/*/` and runs `swift test`; `scripts/verify.sh` does the same and requires the last line to contain " passed"). A package with no test target fails both. DesignKit is not added to `linux-packages` (SwiftUI does not exist on Linux).
- **Tests use Swift Testing** (`import Testing`, `@Test`, `#expect`), e.g. `Packages/TaskEngine/Tests/TaskEngineTests/SmartBucketTests.swift`.
- **The widget target has no package dependencies today** (`project.yml`, `NotetakerWidgets`), and `EditorKit` depends on `MarkdownKit` and `TaskEngine` only (`Packages/EditorKit/Package.swift`).
- **`deleteTask` is called from exactly three places**, all in `TodoView.swift`: `:496` (batch bar), `:767` (context menu), `:780` (swipe).

## Design

### Package

```
Packages/DesignKit/
  Package.swift
  Sources/DesignKit/
    DS.swift            // namespace, Spacing, Radius, HitTarget, Typography
    DSColor.swift       // DS.RGB + contrast maths, light/dark Color bridge
    DSPalette.swift     // DS.Hue, DS.Palette, DS.Colors
    ChipView.swift
    IconButton.swift    // IconLabel, IconButton, RowButton
    UndoCenter.swift
    UndoToast.swift
    Glass.swift
  Tests/DesignKitTests/
    ContrastTests.swift
    PaletteTests.swift
    UndoCenterTests.swift
```

`Package.swift` (copy of `Packages/CalendarKit/Package.swift` with the name changed):

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DesignKit",
    platforms: [.macOS("26.0"), .iOS("26.0")],
    products: [.library(name: "DesignKit", targets: ["DesignKit"])],
    targets: [
        .target(name: "DesignKit"),
        .testTarget(name: "DesignKitTests", dependencies: ["DesignKit"]),
    ]
)
```

The declarations below are signatures: `{ get }` marks a computed property whose body you write, and a declaration without a body needs one. Members of nested types need their own `public` (only the extension's direct members inherit it).

Rules for every file in the package: `import SwiftUI` (plus `AppKit`/`UIKit` behind `#if canImport` in `DSColor.swift` and `DSPalette.swift` only); no `UserDefaults`, no file or network access; fonts and colours are exposed as **computed** `static var`s (no stored statics of SwiftUI types, so Swift 6 never asks whether they are `Sendable`).

### `DS` tokens (`DS.swift`)

```swift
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
        public static let marker: CGFloat = 1.5   // calendar colour bar
        public static let control: CGFloat = 6    // fields
        public static let card: CGFloat = 8       // task cards, toasts
        public static let panel: CGFloat = 10     // board columns, matrix quadrants
    }

    public enum HitTarget {
        /// 44 pt on iOS; 24 pt on the Mac (pointer).
        public static var minimum: CGFloat { get }
    }

    public enum Typography {
        public static var pageTitle: Font { get }      // .title2.weight(.semibold)
        public static var sheetTitle: Font { get }     // .headline
        public static var sectionHeader: Font { get }  // .subheadline.weight(.semibold)
        public static var rowTitle: Font { get }       // .body
        public static var rowTitleCompact: Font { get } // .callout
        public static var rowMeta: Font { get }        // .caption
        public static var chip: Font { get }           // .caption2.weight(.semibold)
        public static var footnote: Font { get }       // .caption
    }
}
```

`HitTarget.minimum` uses `#if os(iOS)` / `#else`. These are the values the code already uses (audit §5.1–5.4): 16/10 header padding, 20 sheet padding, radii 6/8/10, `caption2` chips.

### Colour maths (`DSColor.swift`)

```swift
public extension DS {
    /// An sRGB colour as plain numbers, so contrast can be computed and unit tested.
    struct RGB: Equatable, Sendable {
        public let red: Double
        public let green: Double
        public let blue: Double

        public init(red: Double, green: Double, blue: Double)
        /// 0xRRGGBB.
        public init(hex: UInt32)

        /// WCAG 2.x relative luminance.
        public var relativeLuminance: Double { get }
        /// WCAG 2.x contrast ratio, 1...21, order-independent.
        public func contrastRatio(against other: RGB) -> Double
        /// This colour at `alpha` over an opaque `base`.
        public func composited(over base: RGB, alpha: Double) -> RGB
        public var color: Color { get }   // Color(.sRGB, red:green:blue:opacity: 1)
    }
}

#if canImport(AppKit)
    public typealias DSPlatformColor = NSColor
#else
    public typealias DSPlatformColor = UIColor
#endif

public extension DS {
    /// A colour that resolves per appearance (no asset catalog needed).
    static func dynamicPlatformColor(light: RGB, dark: RGB) -> DSPlatformColor
    static func dynamicColor(light: RGB, dark: RGB) -> Color
}
```

Formulas (implement exactly; the tests pin them):

- channel linearisation: `c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)`
- `relativeLuminance = 0.2126 * R + 0.7152 * G + 0.0722 * B` (linearised channels)
- `contrastRatio = (max(L1, L2) + 0.05) / (min(L1, L2) + 0.05)`
- `composited`: per channel `self * alpha + base * (1 - alpha)`

`dynamicPlatformColor`:

```swift
#if canImport(AppKit)
    NSColor(name: nil) { appearance in
        let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let rgb = isDark ? dark : light
        return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }
#else
    UIColor { traits in
        let rgb = traits.userInterfaceStyle == .dark ? dark : light
        return UIColor(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }
#endif
```

`dynamicColor` wraps it: `Color(nsColor:)` / `Color(uiColor:)`.

### Palette (`DSPalette.swift`)

```swift
public extension DS {
    enum Hue: String, CaseIterable, Sendable {
        case red, orange, green, teal, blue, indigo, purple, pink, brown, gray

        /// The system colour, for glyphs, dots and bars (never for caption-size text).
        public var fill: Color { get }
        public func chipText(dark: Bool) -> RGB
        public func chipBackground(dark: Bool) -> RGB
        public var chipText: Color { get }                    // dynamic
        public var chipBackground: Color { get }              // dynamic, opaque
        public var platformChipText: DSPlatformColor { get }  // for TextKit (EditorKit)
    }

    enum Palette {
        /// P1 red, P2 orange, P3 blue, P4 / nil / anything else gray.
        public static func priority(_ priority: Int?) -> Hue
        /// discuss teal, waiting orange, next green, someday gray, followup blue;
        /// nil or unknown = indigo (a bare @person item reads as delegated).
        public static func kind(_ kind: String?) -> Hue
        /// The 8 label hues in their stored order (override indexes point into it).
        public static let labels: [Hue] = [.blue, .green, .orange, .purple, .pink, .teal, .indigo, .brown]
        /// `override` (an index into `labels`) wins when valid; otherwise the label's
        /// unicode scalars are folded: reduce(5381) { ($0 << 5) &+ $0 &+ Int(scalar.value) },
        /// then labels[abs(result) % labels.count].
        public static func labelHue(for label: String, override: Int? = nil) -> Hue
    }

    enum Colors {
        public static var surfaceHeader: Color { get }  // NSColor.windowBackgroundColor / UIColor.systemBackground
        public static var selectedFill: Color { get }   // Color.accentColor.opacity(0.18)
        public static var currentFill: Color { get }    // Color.accentColor.opacity(0.08)
        public static var dangerText: Color { get }     // Hue.red.chipText
        public static var warningText: Color { get }    // Hue.orange.chipText
        public static var successText: Color { get }    // Hue.green.chipText
    }
}
```

`Hue.fill`: `.red`, `.orange`, `.green`, `.teal`, `.blue`, `.indigo`, `.purple`, `.pink`, `.brown`; gray → `Color.secondary` (what the code uses for "no priority" today).

`labelHue` must reproduce today's result bit for bit (`TaskChips.swift:41-42`), or every label changes colour.

#### Chip colours (the values to type in)

Chip text on an **opaque** chip background. Opaque, so the ratio does not depend on what is behind the chip (white list row, grey board column, a selected row). Backgrounds are the system hue mixed 16 % into white (light) and 24 % into `#1C1C1E` (dark), baked to a fixed value; text is the same hue darkened (light) or lightened (dark) until the pair reaches ≥ 5.0:1.

| hue | light background | light text | ratio | dark background | dark text | ratio |
|---|---|---|---|---|---|---|
| red | `0xFFE0DE` | `0xC40A00` | 5.00 | `0x522625` | `0xFF7C75` | 5.05 |
| orange | `0xFFEED6` | `0x945600` | 5.14 | `0x523B19` | `0xFF9F0A` | 5.11 |
| green | `0xDFF6E4` | `0x1E7434` | 5.12 | `0x21472C` | `0x30D158` | 5.19 |
| teal | `0xDEF2F6` | `0x1E6F7D` | 5.00 | `0x25454D` | `0x40C8E0` | 5.18 |
| blue | `0xD6EAFF` | `0x005EC4` | 5.02 | `0x183554` | `0x51A8FF` | 5.01 |
| indigo | `0xE4E4F8` | `0x4E4CD4` | 5.06 | `0x2C2B4E` | `0x9795EF` | 5.03 |
| purple | `0xF2E3FA` | `0x9326CA` | 5.09 | `0x432B51` | `0xD189F6` | 5.06 |
| pink | `0xFFDDE4` | `0xC10025` | 5.07 | `0x52222E` | `0xFF7490` | 5.01 |
| brown | `0xF0EBE5` | `0x755F44` | 5.10 | `0x3F3730` | `0xBEA789` | 5.04 |
| gray | `0xEDEDEE` | `0x646469` | 5.03 | `0x37373A` | `0xA8A8AC` | 5.01 |

What each token becomes:

| token | hue | was (light, on 16 % tint over white) | now (light / dark) |
|---|---|---|---|
| `!p1` | red | 2.86 | 5.00 / 5.05 |
| `!p2` | orange | 1.93 | 5.14 / 5.11 |
| `!p3` | blue | 3.26 | 5.02 / 5.01 |
| `!p4`, none | gray | 2.78 | 5.03 / 5.01 |
| `?discuss` | teal | 2.23 | 5.00 / 5.18 |
| `?waiting` | orange | 1.93 | 5.14 / 5.11 |
| `?next` | green | 1.95 | 5.12 / 5.19 |
| `?someday` | gray | 2.78 | 5.03 / 5.01 |
| `?followup` | blue | 3.26 | 5.02 / 5.01 |
| `@person` only (delegated) | indigo | 4.51 | 5.06 / 5.03 |
| labels | blue, green, orange, purple, pink, teal, indigo, brown | 1.93–4.51 | 5.00–5.14 / 5.01–5.19 |

The same text colours are also used **without** a chip (section headers, "overdue" text, the editor's tag and `?kind` text). Lowest ratio of any chip-text colour on plain surfaces: light on white 5.79 (teal), on `#F2F2F7` 5.19, on the Mac window `#ECECEC` 4.90; dark on black 7.86 (indigo), on `#1C1C1E` 6.37, on `#323232` 4.80. The editor keeps drawing its tag pill as the text colour at 16 % over the text background (`QuoteLayoutFragment.swift:90`, not edited); with the new text colours that pair is ≥ 4.62 on white and ≥ 4.78 on `#1E1E1E`.

### `ChipView` (`ChipView.swift`)

```swift
public struct ChipView: View {
    public init(_ text: String, hue: DS.Hue, systemImage: String? = nil)
    public var body: some View
}
```

Body: `HStack(spacing: 3) { optional Image(systemName:).imageScale(.small); Text(text) }` with `.font(DS.Typography.chip)`, `.lineLimit(1)`, `.padding(.horizontal, 6)`, `.padding(.vertical, 2)`, `.foregroundStyle(increasedContrast ? Color.primary : hue.chipText)`, `.background(hue.chipBackground, in: Capsule())`. `increasedContrast` is `@Environment(\.colorSchemeContrast) == .increased`. Note both sides of that ternary are `Color` (`Color.primary`, not `.primary`): mixing `Color` with a hierarchical style does not compile.

### `IconLabel`, `IconButton`, `RowButton` (`IconButton.swift`)

```swift
/// The label of an icon-only control: a real title for VoiceOver, the glyph on screen,
/// and the platform's minimum hit area. Use it directly as a `Menu` label.
public struct IconLabel: View {
    public enum Size: Sendable { case small, regular, large }
    public enum Density: Sendable {
        case standard   // 44 pt on iOS
        case dense      // the Mac size on iOS too — only for strips a later spec restructures
    }

    public init(_ title: String, systemImage: String, size: Size = .regular, density: Density = .standard)
    public var body: some View
}

public struct IconButton: View {
    public init(
        _ title: String, systemImage: String, help: String? = nil,
        size: IconLabel.Size = .regular, density: IconLabel.Density = .standard,
        tint: Color? = nil, action: @escaping @MainActor () -> Void
    )
    public var body: some View
}

/// A full-width plain button for list rows that used `.onTapGesture`.
public struct RowButton<Content: View>: View {
    public init(isSelected: Bool = false, action: @escaping @MainActor () -> Void, @ViewBuilder label: () -> Content)
    public var body: some View
}
```

- `IconLabel.body`: `Label(title, systemImage: systemImage).labelStyle(.iconOnly).font(font).frame(minWidth: side, minHeight: side).contentShape(Rectangle())`. `font`: small `.caption`, regular `.body`, large `.title3` (on the Mac these are 10 / 13 / 15 pt — the sizes the code hard-codes today as `.system(size: 9 | 13 | 15)`). Mac `side`: 20 / 24 / 28. iOS `side`: `density == .dense` ? the Mac value : 44.
- `IconButton.body`: `Button(action: action) { IconLabel(…).foregroundStyle(tint ?? Color.secondary) }.buttonStyle(.plain).help(help ?? title)`.
- `RowButton.body`: `Button(action: action) { content.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : [])`. Store `content` by calling `label()` in `init`.

### `UndoCenter` and `UndoToast`

```swift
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

    public init()

    /// Replaces any toast on screen (its action is dropped) and restarts the timer.
    public func show(
        _ message: String, systemImage: String = "info.circle", actionTitle: String? = nil,
        isError: Bool = false, action: (@MainActor () async -> Void)? = nil
    )
    /// Runs the current action once and clears the toast first, so a double tap cannot run it twice.
    public func performAction() async
    public func dismiss()
    /// The timer's dismiss: ignored if a newer toast has replaced `id`.
    public func dismiss(id: UUID)
}
```

Implementation notes: keep `action` and the timer `Task<Void, Never>?` in `@ObservationIgnored private var`s. `show` cancels the old timer, sets `current`, stores `action`, and starts `Task { [weak self] in try? await Task.sleep(for: delay); guard !Task.isCancelled else { return }; self?.dismiss(id: toast.id) }`. `performAction` copies the action to a local, calls `dismiss()`, then awaits the local. `import Observation` and `import SwiftUI`.

```swift
public struct UndoToast: View {
    public init(center: UndoCenter)
    public var body: some View
}

public extension View {
    /// Hosts the centre's toast at the bottom of this view.
    func undoToast(_ center: UndoCenter) -> some View   // overlay(alignment: .bottom) { UndoToast(center: center) }
}
```

`UndoToast.body`: when `center.current` is non-nil, an `HStack(spacing: DS.Spacing.s)` of: the toast's symbol (`.accessibilityHidden(true)`, `foregroundStyle(toast.isError ? DS.Colors.dangerText : Color.secondary)`), `Text(message).lineLimit(2)`, `Spacer(minLength: DS.Spacing.xs)`, the action `Button(title) { Task { await center.performAction() } }.buttonStyle(.borderless).fontWeight(.semibold)` when `actionTitle != nil`, and a dismiss button `Button { center.dismiss() } label: { Label("Dismiss", systemImage: "xmark").labelStyle(.iconOnly) }.buttonStyle(.borderless)`. Then `.font(.callout)`, `.padding(.horizontal, DS.Spacing.m)`, `.padding(.vertical, DS.Spacing.s)`, `.background(DS.Colors.surfaceHeader, in: RoundedRectangle(cornerRadius: DS.Radius.card))`, `.overlay(RoundedRectangle(cornerRadius: DS.Radius.card).strokeBorder(.quaternary))`, `.frame(maxWidth: 520)`, `.padding(.horizontal, DS.Spacing.m)`, `.padding(.bottom, DS.Spacing.s)`. The background is opaque on purpose (a translucent material over a Mac list misrenders — same rule as the existing trash toast, `NotesView.swift:908-909`).

On the wrapping `Group`: `.onChange(of: voiceOverEnabled, initial: true) { center.prefersExtendedDuration = voiceOverEnabled }` with `@Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled`, and `.onChange(of: center.current?.id) { if let toast = center.current { AccessibilityNotification.Announcement(toast.actionTitle.map { "\(toast.message). \($0) available." } ?? toast.message).post() } }`.

### Glass (`Glass.swift`)

```swift
public extension View {
    /// The one sanctioned glass use: a small floating chip over content. Falls back to an
    /// opaque capsule when Reduce Transparency is on. Never on Mac headers (CLAUDE.md trap).
    func dsFloatingGlass() -> some View
}
```

A private `ViewModifier` reading `@Environment(\.accessibilityReduceTransparency)`: when true `content.background(DS.Colors.surfaceHeader, in: Capsule())`, else `content.glassEffect(.regular, in: .capsule)` (the exact call at `NotesView.swift:1643`).

## Step-by-step changes

1. **Create the package** as designed. Add the three test files (below).
2. **`project.yml`**: add `DesignKit: { path: Packages/DesignKit }` under `packages:`; add `- package: DesignKit` to the `Notetaker` target's `dependencies`; give `NotetakerWidgets` a `dependencies:` list with `- package: DesignKit` and `- package: TaskEngine` (TaskEngine is unused by the widget until a later spec uses `DueDateText` there; adding it now means no later spec edits `project.yml`). Do not touch `Notetaker.xcodeproj`.
3. **`CLAUDE.md`**: add one bullet to the Packages list, after `SecurityKit`: `- \`Packages/DesignKit\` — design tokens (\`DS\`: type roles, spacing, radii, semantic colours, priority / ?kind / label palettes with AA-contrast chip colours), \`ChipView\`, \`IconButton\`, \`UndoCenter\`/\`UndoToast\`. SwiftUI-only leaf: no I/O, no other package deps; the app, EditorKit and the widget import it.`
4. **`App/Todo/TaskChips.swift`** (`import DesignKit`):
   - `TaskChipStyle`: delete `palette` (`:9`). `priorityColor(_:)` returns `DS.Palette.priority(priority).chipText`; `kindColor(_:)` returns `DS.Palette.kind(kind).chipText`; add `static func labelHue(_ label: String) -> DS.Hue { DS.Palette.labelHue(for: label, override: overrides()[label]) }`; `labelColor(_:)` returns `labelHue(label).chipText`. Keep `setLabelColor` and `overrides()` as they are. The three function names stay because `NotesView.swift:1837-1839` passes them to ReadingKit; that call site needs no edit and Reading mode picks up the new text colours.
   - `PriorityChip.body`: `if let priority { ChipView("P\(priority)", hue: DS.Palette.priority(priority)).accessibilityLabel("Priority \(priority)") }`.
   - `MeetingChip.body`: `ChipView(assignee.map { "@" + $0 } ?? (kind ?? ""), hue: DS.Palette.kind(kind), systemImage: "person.3").help(helpText)` inside the existing `if assignee != nil || kind != nil`. Delete the private `tint`. This removes the `.font(.system(size: 8))` at `:90`.
   - `LabelChips.body`: `ChipView("#" + label, hue: TaskChipStyle.labelHue(label))` keeping the existing `.contextMenu`; the picker's `ForEach(0 ..< TaskChipStyle.palette.count, …)` becomes `ForEach(0 ..< DS.Palette.labels.count, …)`.
5. **`App/Todo/TodoView.swift`** (`import DesignKit`): delete `priorityColor` (`:836-843`); at `:710` use `DS.Palette.priority(task.priority).fill`; `:337`, `:348`, `:741` use `DS.Colors.selectedFill`.
6. **Other adoption sites** (each file gets `import DesignKit`):
   - `MeetingsView.swift`: delete the `extension Color` (`:462-472`); `:176` → `DS.Colors.surfaceHeader`; badge `:89-90` → `.background(DS.Colors.selectedFill, in: Capsule())` and `.foregroundStyle(.primary)`.
   - `NotesView.swift`: `:867`, `:931`, `:1013`, `:1135` → `DS.Colors.surfaceHeader`; `:2337`, `:2708` → `DS.Colors.selectedFill`; `:1643` → `.dsFloatingGlass()`.
   - `CalendarView.swift`: `:92` → `DS.Colors.surfaceHeader`; `:228` → `DS.Colors.currentFill`.
   - `TaskAlternateViews.swift:48`: `bucket == .overdue ? .red : .secondary` → `bucket == .overdue ? DS.Colors.dangerText : Color.secondary`.
   - `Widgets/TodayTasksWidget.swift:78`: `.foregroundStyle(item.priority.map { DS.Palette.priority($0).fill } ?? Color.accentColor)`.
7. **The delete seam** in `TodoView.swift`. Add directly after `batch(_:)` (`:509-517`):

   ```swift
   /// The one way tasks are deleted from this view (row menu, swipe, batch bar).
   private func deleteTasks(_ tasks: [TaskRecord]) {
       Task {
           for task in tasks {
               await service.deleteTask(task)
           }
       }
   }
   ```

   `:767` and `:780` become `deleteTasks([task])`. The batch bar's Delete action (`:495-497`) becomes:

   ```swift
   Button("Delete", systemImage: "trash", role: .destructive) {
       let targets = batchableTasks.filter { selectedTaskIds.contains($0.id) }
       selectedTaskIds = []
       deleteTasks(targets)
   }
   ```

   Behaviour is identical to today's.
8. **EditorKit.** `Package.swift`: add `.package(path: "../DesignKit")` and `"DesignKit"` to the `EditorKit` target's dependencies. `MarkdownTheme.swift` (`import DesignKit`):
   - `kindColor(_:)` (`:306-314`) → `DS.Palette.kind(kind).platformChipText`.
   - delete `tagPalette` (`:316-319`); in `tagColor(_:)` replace the last four lines (`:335-339`) with `return DS.Palette.labelHue(for: name, override: overrides[name]).platformChipText`. Keep the override cache.
   - mention colour (`:284`): `DS.Hue.indigo.platformChipText`.
9. **PROGRESS.md**: one row.

## Tests (`Packages/DesignKit/Tests/DesignKitTests/`, Swift Testing)

`ContrastTests.swift`
- `blackOnWhiteIs21`: `RGB(hex: 0x000000).contrastRatio(against: RGB(hex: 0xFFFFFF))` within 0.01 of 21; same with the arguments swapped.
- `knownGreys`: `0x777777` on white is 4.48 (±0.01) — fails AA; `0x767676` on white is 4.54 (±0.01) — passes.
- `compositing`: `RGB(hex: 0xFF0000).composited(over: RGB(hex: 0xFFFFFF), alpha: 0.5)` equals red 1.0, green 0.5, blue 0.5 (±0.001).
- `everyChipPairMeetsAA`: for every `DS.Hue` and both `dark` values, `chipText(dark:).contrastRatio(against: chipBackground(dark:)) >= 4.5`.
- `chipTextOnPlainSurfaces`: for every hue, light text ≥ 4.5 against `0xFFFFFF`, `0xF2F2F7`, `0xECECEC`; dark text ≥ 4.5 against `0x000000`, `0x1C1C1E`, `0x323232`.
- `tableValues`: spot-check three rows of the table by hex (red light text `0xC40A00`, orange dark background `0x523B19`, gray light background `0xEDEDEE`), so a typo cannot hide behind a still-passing ratio.

`PaletteTests.swift`
- `priorityHues`: 1 → red, 2 → orange, 3 → blue, 4 → gray, nil → gray, 9 → gray.
- `kindHues`: discuss → teal, waiting → orange, next → green, someday → gray, followup → blue, nil → indigo, "bogus" → indigo.
- `labelHashIsStable`: `labelHue(for:)` gives "admin" → indigo, "api" → brown, "milestone" → teal, "work" → blue, "a" → indigo (these are today's results; the fold values are 210706300046, 193486431, 249898114614699509, 6385842152, 177670).
- `labelOverride`: `labelHue(for: "admin", override: 2)` → orange; `override: 99` and `override: -1` fall back to the hash (indigo).
- `labelsOrder`: `DS.Palette.labels == [.blue, .green, .orange, .purple, .pink, .teal, .indigo, .brown]`.

`UndoCenterTests.swift` (`@MainActor` test struct)
- `showSetsCurrent`: after `show("Deleted", actionTitle: "Undo")`, `current?.message == "Deleted"` and `current?.actionTitle == "Undo"`.
- `performActionRunsOnce`: an action that increments a counter; `await performAction()` twice → counter is 1 and `current == nil`.
- `newToastReplacesOld`: `show("a", action: A)`, `show("b", action: B)`, `await performAction()` → only B ran.
- `staleTimerDoesNotDismissNewToast`: capture the first toast's id, `show("b")`, `dismiss(id: firstId)` → `current?.message == "b"`.
- `dismissDropsAction`: `show("a", action: A)`, `dismiss()`, `await performAction()` → A did not run.

Do not add EditorKit tests; the existing suite must stay green (`grep -rn "tagPalette\|kindColor\|tagColor" Packages/EditorKit/Tests` is empty today).

## Acceptance criteria

Machine-checkable (paste the output in the PR):

```
gh pr checks                                             # build-and-test, format, linux-packages all pass
grep -rn "headerBackground" App Widgets                  # no output
grep -rn "func priorityColor" App                        # exactly one hit: App/Todo/TaskChips.swift
grep -rn "tagPalette" Packages App                       # no output
grep -rn "accentColor.opacity(0\.\(08\|14\|18\|22\))" App  # no output
grep -rn "service.deleteTask" App/Todo/TodoView.swift    # exactly one hit, inside deleteTasks
grep -rn "glassEffect" App                               # no output (the call lives in DesignKit)
grep -rn "import DesignKit" App Widgets Packages/EditorKit/Sources | wc -l   # >= 8
grep -c "@Test" Packages/DesignKit/Tests/DesignKitTests/*.swift               # 6, 5, 5
grep -rn "UserDefaults\|FileManager\|URLSession" Packages/DesignKit/Sources  # no output
```

Device checklist for Robert:

- [ ] `scripts/verify.sh 3 --install` passes (it regenerates `Notetaker.xcodeproj`; commit the regenerated project).
- [ ] To-Do list, Board, Matrix: P1–P4, `#label`, `@person` / `?kind` chips are readable in light and dark; hues are the ones they had (P1 red, P2 orange, P3 blue; `?waiting` orange, `?discuss` teal).
- [ ] A label keeps the colour it had before the change (pick three you know), and "Color N" in the chip's context menu still recolours it in the list, the editor and Reading mode.
- [ ] Editor (Live): `#tag`, `@mention` and `?kind` text is darker than before in light mode and still sits on its pill.
- [ ] System Settings › Accessibility › Display › Increase Contrast: chip text turns black/white.
- [ ] Notes word-count chip still has its glass capsule; with Reduce Transparency it becomes an opaque capsule.
- [ ] Meetings, Calendar and editor headers look the same as before; selected rows in To-Do sidebar, Notes tag rows and Favorites are tinted as before (0.14 and 0.22 became 0.18).
- [ ] Today's Tasks widget: P1 circle red, P2 orange, P3 blue.
- [ ] Deleting a task by swipe, context menu and batch bar behaves exactly as before.

## Non-goals

Using `IconButton`, `RowButton`, `UndoToast` in the app (A2–A4); Meetings row accents and the project board's priority text (A2 rewrites those rows); spacing/radius sweeps across existing views (adopt tokens when a view is touched, not as a sweep); asset-catalog colours; ReadingKit code changes; status-colour tokens for projects (audit P5); icon remapping (audit §3.2).

## Model

sonnet. The riskiest part is the EditorKit hunk: it is the only package edit, a wrong `labelHue` hash recolours every tag, and `DSPlatformColor` must be the same type as EditorKit's `PlatformColor` on each platform (it is: `NSColor` under `canImport(AppKit)`, else `UIColor`).
