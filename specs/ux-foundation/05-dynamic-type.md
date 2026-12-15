# A5 — Dynamic Type: the editor follows the system text size

Branch `ui/a5-dynamic-type` · commit prefix `UI A5:` · wave 2 (parallel with A2, A4) · depends on A1 (merged first; uses nothing from it) · model: sonnet.

## Scope

1. Source, Live Preview and Reading text scale with the iOS text-size setting, live, up to the accessibility sizes. The 28 pt cap goes.
2. The user's own size preference keeps working and composes with the system setting.
3. Three fixed layouts that break at large sizes are fixed: the Quick Add sheet's 200 pt detent, the Calendar time column, the link sheet's fixed width.
4. The Mac is unchanged at default settings (it has no Dynamic Type); its stored-size ceiling rises with everyone else's.

Adjusted from the roadmap, with reasons:

- **`.font(.system(size:))` removal moves to A3.** All 11 remaining sites in `App/` (`AppShell.swift:480`, `:497`; `TodoView.swift:264`, `:282`; `NotesView.swift:451`, `:523`, `:547`, `:1094`, `:1199`, `:1292`, `:1539`) are inside the icon helpers and menu labels A3 rewrites; the twelfth (`TaskChips.swift:90`) goes in A1. Doing them here would put two specs on the same lines.
- **`editorPane`'s `minWidth: 380` (`NotesView.swift:954`) stays with Track B spec 02**, which already owns the iPhone editor layout.

## Verified findings (`main` @ `990f0f0`)

- **The size is an absolute point value.** `NotesView` reads three `@AppStorage` doubles (`NotesView.swift:44-55`), and builds the editor theme and the Reading style straight from them: `editorTheme` → `MarkdownTheme.default.customized(baseFontSize: CGFloat(size), …)` (`:1817-1827`), `readingStyle` → `ReadingStyle(baseFontSize: CGFloat(readingFontSize), …)` (`:1832-1841`).
- **Everything else in both renderers is a multiple of that one number.** `MarkdownTheme`: headings `baseFontSize * scale` (`MarkdownTheme.swift:140-143`), code `* 0.93` (`:150`, `:165`), small labels `* 0.8` (`:185`, `:191`), tag/mention/kind text `* 0.88` (`:280-303`). `ReadingStyle` / `ReadingBlockViews`: `baseFontSize`, `* 0.93`, `* 0.78`, `* 0.95`, `* 0.88`, `* 0.82`, `* 0.85` (`ReadingStyle.swift:102-115`, `ReadingBlockViews.swift:120-455`). So scaling `baseFontSize` scales the whole document.
- **The editor already restyles when `baseFontSize` changes.** Both representables compare it in their update pass: `updateNSView` (`MarkdownEditor.swift:251-255`) and `updateUIView` (`:1351-1354`) set `modeChanged` when `coordinator.theme.baseFontSize != theme.baseFontSize`. That is how ⌘= / ⌘− work today. Nothing new is needed inside the text views; the app only has to hand in a different number when the system size changes.
- **The system size is read once, at launch.** `MarkdownTheme.systemBodySize` is a `static let` (`MarkdownTheme.swift:36`); `ReadingStyle.systemBodySize` likewise (`ReadingStyle.swift:52`). `EditorFontPreferences.defaultSize` is that launch-time value (`EditorFontPreferences.swift:31`).
- **The default is written into the store**, so it never tracks anything: `migrateLegacyKeys` writes Source and Reading sizes (`:99-115`) and `migrateToSystemSizes` replaces a stored 16 with `Double(defaultSize)` (`:88-97`). On a phone that was at the standard text size on that launch, all three keys hold `17.0`.
- **The cap.** `maxSize = 28` (`:29`), enforced by `clamp` (`:60-62`), `resolve` (`:71`), the Settings stepper (`SettingsView.swift:434`) and zoom (`NotesView.swift:1849`). iOS body is 28 pt at AX1 and 53 pt at AX5, so no accessibility size is reachable.
- **A latent bug at large sizes.** On iOS the H1 multiplier is `18 / systemBodySize` (`MarkdownTheme.swift:136`, `ReadingStyle.swift:41`). Launched at AX3 (body 40) that is 0.45: H1 would be smaller than body. The comment says "kept as a ratio so it follows the Dynamic Type body size"; it follows the launch value only.
- **Fixed layouts.** Quick Add: `.presentationDetents([.height(200)])` (`TodoView.swift:590`). Calendar row: time column `.frame(width: 96, alignment: .trailing)` (`CalendarView.swift:194`) and a matching magic indent `.padding(.leading, 119)` (`:218`; 119 = 3 bar + 10 + 96 + 10). Link sheet: `.frame(width: 260)` (`NotesView.swift:1478`), presented by `.sheet` at `:1437` — the one sheet not on `.sheetFrame` (`App/Shell/SheetFrame.swift`).
- **Where this compiles and where it is tested.** EditorKit's package tests run on macOS only (`ci.yml` "Package tests"; EditorKit is not in `linux-packages`), so any `#if canImport(UIKit)` branch is compiled only by the app's iOS Simulator build and has no unit test. The design below keeps the iOS path free of UIKit calls so the maths is testable on macOS.
- Existing tests that pin current behaviour: `EditorFontPreferencesTests.swift` — `resolveClampsAboveTheMaximum` uses the symbol `maxSize` (not 28); `defaultsFollowTheSystemBodySize` (`:127-130`) asserts `defaultSize == MarkdownTheme.systemBodySize`, true on macOS before and after.

## Design

### The model

> effective size = stored size × (current system body size ÷ reference body size), rounded, clamped to 9 … 120 pt.

- **Stored size** (the three existing keys, unchanged names and type) now means "points at the standard text size". Range 11 … **40** (was 28). Settings steppers and ⌘= / ⌘− / ⌘0 edit it exactly as today.
- **Reference body size**: 17 on iOS (body at the standard "Large" setting); on the Mac, `NSFont.preferredFont(forTextStyle: .body).pointSize` (13).
- **Current system body size**: on iOS, Apple's body size for the current `DynamicTypeSize` (table below), read from `@Environment(\.dynamicTypeSize)` so SwiftUI re-evaluates when the user changes it. On the Mac it equals the reference, so the ratio is 1 and nothing changes: **the Mac has no Dynamic Type; its controls are ⌘= / ⌘− / ⌘0 and Settings › Editor.**

| `DynamicTypeSize` | body pt | | `DynamicTypeSize` | body pt |
|---|---|---|---|---|
| `.xSmall` | 14 | | `.xxxLarge` | 23 |
| `.small` | 15 | | `.accessibility1` | 28 |
| `.medium` | 16 | | `.accessibility2` | 33 |
| `.large` | 17 | | `.accessibility3` | 40 |
| `.xLarge` | 19 | | `.accessibility4` | 47 |
| `.xxLarge` | 21 | | `.accessibility5` | 53 |

A table instead of `UIFontMetrics`, deliberately: it is the same data, it is pure (`DynamicTypeSize` exists on macOS too, so the macOS test run covers it), and it reads the SwiftUI environment rather than a UIKit global that may lag a frame behind.

Composition examples (iOS): stored 17 at Large → 17; stored 17 at AX3 → 40; stored 20 at xLarge → 22; stored 40 at AX5 → 125 → clamped 120; stored 11 at xSmall → 9.

### New file `Packages/EditorKit/Sources/EditorKit/EditorTextScaling.swift`

```swift
import SwiftUI
#if canImport(AppKit)
    import AppKit
#endif

/// How a stored editor size and the system text size combine (spec ux-foundation/05).
public enum EditorTextScaling {
    /// Body size at the standard text size: 17 pt on iOS; the system body size on the Mac.
    public static let referenceBodySize: CGFloat = {
        #if canImport(AppKit)
            NSFont.preferredFont(forTextStyle: .body).pointSize
        #else
            17
        #endif
    }()

    public static let minEffectiveSize: CGFloat = 9
    public static let maxEffectiveSize: CGFloat = 120

    /// Apple's body point size for each Dynamic Type size (iOS). Pure.
    public static func iOSBodySize(for size: DynamicTypeSize) -> CGFloat

    /// The body size to scale against right now: the table on iOS, the reference on the Mac
    /// (which has no Dynamic Type, so the ratio is always 1 there).
    public static func bodySize(for size: DynamicTypeSize) -> CGFloat

    /// stored × bodySize ÷ reference, rounded to a whole point, clamped to min/max.
    public static func effectiveSize(
        stored: CGFloat, bodySize: CGFloat, referenceBodySize: CGFloat = EditorTextScaling.referenceBodySize
    ) -> CGFloat
}
```

- `iOSBodySize`: a `switch` over the twelve cases with the table's values and `@unknown default: 17`.
- `bodySize`: `#if canImport(AppKit)` → `referenceBodySize`; `#else` → `iOSBodySize(for: size)`.
- `effectiveSize`: `guard referenceBodySize > 0 else { return stored }`; `min(max((stored * bodySize / referenceBodySize).rounded(), minEffectiveSize), maxEffectiveSize)`.

### `EditorFontPreferences.swift`

- `maxSize` (`:29`): 28 → **40**.
- `defaultSize` (`:31`): `EditorTextScaling.referenceBodySize` (same value as before on the Mac; on iOS a constant 17 instead of the launch-time body size). Update its doc comment.
- `migrateIfNeeded` gains two defaulted parameters (existing call sites and tests compile unchanged) and a third step:

  ```swift
  public static func migrateIfNeeded(
      store: EditorFontStore,
      systemBodySize: CGFloat = MarkdownTheme.systemBodySize,
      referenceBodySize: CGFloat = EditorTextScaling.referenceBodySize
  ) {
      migrateLegacyKeys(store: store)
      migrateToSystemSizes(store: store)
      migrateToTextSizeRelative(store: store, systemBodySize: systemBodySize, referenceBodySize: referenceBodySize)
  }
  ```

  `migrateToTextSizeRelative` runs once (flag key `fontSizesRelativeToTextSizeV1`, set to `true` at the end like `systemSizesMigrationKey`) and **first**, before the two older steps, so they only write values already relative to the reference. When `systemBodySize != referenceBodySize`, every stored size of the three modes becomes the largest whole size (from `round(stored × referenceBodySize ÷ systemBodySize)` downwards, at most `maxSize`, at least 1) whose displayed size is no larger than `stored`; it may fall below `minSize`, because the display path does not clamp stored sizes and clamping would enlarge a small size at a large text size. On an install that never ran the system-sizes step, an exact 16 is the old fixed default and is reset to the reference first (and that step's flag set), so a chosen size that converts to 16 is not later mistaken for it. The flag key stays `fontSizesRelativeToTextSizeV1`: A5 never reached `main` or a device, so no install has it from the first version. Why: sizes used to be absolute points, and under the new model a stored size is scaled again at display time. Converting every value keeps what the user sees: an untouched launch default (19 at xLarge) becomes the reference, and a chosen size (22 at xLarge) becomes 20, which displays as 22. *Amended 2026-12-15 by Robert's decision: the first version reset only untouched defaults, so chosen sizes grew after the update.* On the Mac the two sizes are equal and nothing is written except the flag.

### `MarkdownTheme.swift` and `ReadingStyle.swift`

- `MarkdownTheme.swift:136`: `18 / systemBodySize` → `18 / EditorTextScaling.referenceBodySize` (18/17, a real ratio now). Fix the comment at `:125-128`; amend the comment at `:34-35` to say `systemBodySize` is the launch-time value and is no longer used for scaling.
- `ReadingStyle.swift:41`: `18 / systemBodySize` → `18.0 / 17.0`, with a comment that 17 is the iOS reference body size from `EditorTextScaling` (ReadingKit cannot import EditorKit) and the two must stay in step, as the existing comment at `:35-37` already says of the ladder.
- The Mac branches (`MarkdownTheme.swift:130-134`, `ReadingStyle.swift:42-47`) are not touched.

### `NotesView.swift`

Add `@Environment(\.dynamicTypeSize) private var dynamicTypeSize` beside the other environment values, and one helper next to `editorTheme`:

```swift
/// A stored per-mode size at the current system text size (spec ux-foundation/05).
/// Reading the environment here is what makes the editor follow a live change.
private func effectiveFontSize(_ stored: Double) -> CGFloat {
    EditorTextScaling.effectiveSize(
        stored: CGFloat(stored), bodySize: EditorTextScaling.bodySize(for: dynamicTypeSize)
    )
}
```

`editorTheme` (`:1821-1822`): `baseFontSize: effectiveFontSize(size)`. `readingStyle` (`:1834`): `baseFontSize: effectiveFontSize(readingFontSize)`. Nothing else in `:1843-1871` changes: zoom keeps stepping and clamping the **stored** value (`EditorFontPreferences.clamp`, now to 40), and ⌘0 keeps resetting to `EditorFontPreferences.defaultSize`.

Link sheet (`:1478`): `.frame(width: 260)` → `.sheetFrame(width: 260)` (260 pt on the Mac as today; fills the sheet on iOS).

### `SettingsView.swift`

- `fontRow` (`:420-447`): no code change is needed for the new ceiling (the stepper reads `EditorFontPreferences.maxSize`). Leave the label "Size: N pt".
- `editorPane` (`:370-374`): after the existing caption add, under `#if os(iOS)`, a second caption in the same style: `Text("Sizes are for the standard text size. They grow and shrink with the system setting in Settings › Display & Brightness › Text Size (or Accessibility › Larger Text).")`.

### `TodoView.swift` — one line

`:590`: `.presentationDetents([.height(200)])` → `.presentationDetents([.medium, .large])`. The sheet opens at half height and can be pulled up when the text is large. Edit nothing else in this file.

### `CalendarView.swift` — `row(_:day:now:)` (`:182-220`)

Add to the view's properties:

```swift
@Environment(\.dynamicTypeSize) private var dynamicTypeSize
@ScaledMetric(relativeTo: .callout) private var timeColumnWidth: CGFloat = 96
```

In `row`: `let stacked = dynamicTypeSize.isAccessibilitySize` and `let time = Text(timeText(e)).font(.callout).monospacedDigit().foregroundStyle(.secondary)`. Then:

- the inner `HStack` (`:186-204`): the colour bar; `if !stacked { time.frame(width: timeColumnWidth, alignment: .trailing) }`; the title `VStack` gains `if stacked { time }` as its first child; the `Spacer` stays.
- the expanded details (`:218`): `.padding(.leading, stacked ? 13 : timeColumnWidth + 23)`.

On the Mac `@ScaledMetric` stays 96 and `isAccessibilitySize` is false, so the Mac layout is identical. Do not touch `header` or the `.onTapGesture` at `:223` (A3).

## Step-by-step changes

1. EditorKit: add `EditorTextScaling.swift`; edit `EditorFontPreferences.swift` (`maxSize`, `defaultSize`, migration); edit `MarkdownTheme.swift` (`:34-36` comment, `:125-138`).
2. ReadingKit: `ReadingStyle.swift:35-48`.
3. EditorKit tests (below).
4. `NotesView.swift`: environment value, `effectiveFontSize`, two call sites, the link sheet frame.
5. `SettingsView.swift`: the iOS caption.
6. `TodoView.swift:590`; `CalendarView.swift` row.
7. PROGRESS.md: one row.

## Tests

New `Packages/EditorKit/Tests/EditorKitTests/EditorTextScalingTests.swift` (Swift Testing; `@testable import EditorKit`, `import SwiftUI`, `import Testing`):

| test | case → expected |
|---|---|
| `bodySizeTable` | `iOSBodySize(for:)`: `.xSmall` 14, `.small` 15, `.medium` 16, `.large` 17, `.xLarge` 19, `.xxLarge` 21, `.xxxLarge` 23, `.accessibility1` 28, `.accessibility2` 33, `.accessibility3` 40, `.accessibility4` 47, `.accessibility5` 53 |
| `tableIsMonotonic` | over `DynamicTypeSize.allCases` the sizes strictly increase |
| `standardSizeIsIdentity` | `effectiveSize(stored: 17, bodySize: 17, referenceBodySize: 17) == 17`; `stored: 22` → 22 |
| `scalesWithTheSystemSize` | reference 17: stored 17, body 40 → 40; stored 17, body 53 → 53; stored 20, body 19 → 22; stored 17, body 14 → 14 |
| `preferenceAndSystemCompose` | reference 17: stored 34, body 28 → 56 |
| `clampsToTheEffectiveRange` | reference 17: stored 40, body 53 → 120; stored 11, body 14 → 9; stored 5, body 14 → 9 |
| `zeroReferenceIsSafe` | `effectiveSize(stored: 17, bodySize: 17, referenceBodySize: 0) == 17` |
| `macHasNoDynamicType` | `#if canImport(AppKit)`: `bodySize(for: .accessibility3) == EditorTextScaling.referenceBodySize` |
| `accessibilitySizesAreReachable` | `effectiveSize(stored: EditorFontPreferences.defaultSize, bodySize: iOSBodySize(for: .accessibility5), referenceBodySize: 17) > 28` |

Add to `EditorFontPreferencesTests.swift` (reuse its `DictionaryStore`):

| test | case → expected |
|---|---|
| `maximumIsForty` | `EditorFontPreferences.maxSize == 40`; `clamp(99) == 40`; `clamp(36) == 36` |
| `textSizeMigrationResetsAnUntouchedLaunchDefault` | store: `sourceFontDesign` "mono", `fontSizesMigratedToSystemV1` true, all three sizes 19.0; `migrateIfNeeded(store:, systemBodySize: 19, referenceBodySize: 17)` → all three 17.0 |
| `textSizeMigrationConvertsChosenSizesSoTheyLookTheSame` | same but `readingFontSize` 22.0 → 20.0, and `effectiveSize(stored: 20, bodySize: 19, referenceBodySize: 17) == 22` |
| `textSizeMigrationConvertsAChosenSizeBelowTheStandardTextSize` | `readingFontSize` 18.0, `systemBodySize: 15` → 20.0, displayed as 18 |
| `textSizeMigrationNeverEnlargesASmallSize` | `readingFontSize` 11.0, `systemBodySize: 23` → 8.0, displayed as 11 |
| `convertedSizesNeverDisplayLarger` | stored 11…28 × bodies 14…53: displayed ≤ stored and ≥ stored − 3 |
| `roundingThatWouldGrowStepsDown` | `relativeSize(forAbsolute: 14, systemBodySize: 19, referenceBodySize: 17)` == 12 (rounding gives 13, which displays 15) |
| `oldDefaultResetBeforeConversionOnAVeryOldInstall` | no system-sizes flag, sizes 16/18/18 at 19/17 → 17/16/16, flag set |
| `textSizeMigrationConvertsLiveBeforeTheLegacyCopy` | empty store but `editorFontSize` 19.0, `19 / 17` → Live, Source and Reading all 17.0 |
| `textSizeMigrationLeavesAFreshInstallAtTheReference` | empty store → Live resolves to `defaultSize`, flag set |
| `textSizeMigrationRunsOnce` | after the first run set `editorFontSize` 19.0 and run again with the same arguments → stays 19.0 |
| `textSizeMigrationIsANoOpWhenSizesMatch` | sizes 13.0, `systemBodySize: 13, referenceBodySize: 13` → unchanged, flag `fontSizesRelativeToTextSizeV1` set |

The existing tests must pass unmodified (on the macOS runner `defaultSize`, `MarkdownTheme.systemBodySize` and the reference are all 13).

## Acceptance criteria

```
gh pr checks                                                       # all three jobs pass
grep -n "maxSize: CGFloat = 40" Packages/EditorKit/Sources/EditorKit/EditorFontPreferences.swift   # one hit
grep -rn "18 / systemBodySize" Packages                            # no output
grep -n "effectiveFontSize(" App/Notes/NotesView.swift | wc -l     # 3 (definition + 2 uses)
grep -n "dynamicTypeSize" App/Notes/NotesView.swift App/Calendar/CalendarView.swift   # at least one hit in each
grep -rn "height(200)" App                                         # no output
grep -n "frame(width: 96\|leading, 119" App/Calendar/CalendarView.swift               # no output
grep -n "frame(width: 260)" App/Notes/NotesView.swift              # no output
grep -rn "UIFontMetrics\|UIContentSizeCategory" App Packages       # no output (the table replaces them)
grep -c "@Test" Packages/EditorKit/Tests/EditorKitTests/EditorTextScalingTests.swift  # 9
```

Device checklist for Robert:

- [ ] Mac, default settings: Source, Live and Reading text are the same size as before the change; ⌘= steps up to 40 pt now, ⌘− down to 11, ⌘0 returns to 13; Settings › Editor steppers reach 40.
- [ ] iPhone, text size at the default: a note looks as it did.
- [ ] iPhone: open a note in Live mode, open Control Centre › Text Size and drag it: body, headings, code, tag pills and checkboxes resize while the note is on screen, without reopening it. Same in Source and Reading.
- [ ] iPhone, Settings › Accessibility › Display & Text Size › Larger Text at AX3: the note is readable and scrolls; H1 is larger than body; typing still works and the caret stays in view.
- [ ] iPhone at AX3: Settings › Editor shows the stored size (e.g. 17 pt) and the new caption; stepping it changes the note.
- [ ] iPhone, if the text size was not the default before updating: after the update the note is the same size as before (migration), not larger — including a size you had picked yourself.
- [ ] iPhone at AX3: Quick Add shows the field, the destination picker and both buttons (pull the sheet up if needed).
- [ ] iPhone at AX3: Calendar rows put the time above the title and nothing is clipped; at the default size the row looks as before. Expanded details line up with the title.
- [ ] Editing a link on iPhone: the sheet fills its width; on the Mac it is still 260 pt wide.

## Non-goals

A relative "zoom ×" preference in place of points; scaling the editor on the Mac from any system setting; `.system(size:)` removal in `App/` (A3); `minWidth: 380` (Track B 02); the calendar header's width on a phone (audit C1, Track B 01); image and table metrics inside the editor; a live preview line in Settings (audit G4); sheet minimum sizes on the Mac.

## Model

sonnet. The riskiest part is that the visible feature (live resize on iPhone) rests on an existing path this spec does not change (`updateUIView` restyling when `baseFontSize` differs) and cannot be unit tested: if the device check shows the text only resizing after the note is reopened, the fix is in the restyle path of `MarkdownEditor.swift` (`:1351-1355` and whatever it calls), which is a follow-up, not something to guess at here.
