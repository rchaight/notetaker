@testable import EditorKit
import Foundation
import Testing

/// In-memory stand-in for UserDefaults so these tests never touch real
/// prefs and can construct any starting state precisely.
private final class DictionaryStore: EditorFontStore {
    var values: [String: Any] = [:]

    func get(_ key: String) -> Any? {
        values[key]
    }

    func set(_ key: String, _ value: Any) {
        values[key] = value
    }
}

struct EditorFontPreferencesTests {
    // MARK: - Keys per mode

    @Test func keysAreDistinctPerModeAndLiveKeepsTheLegacyNames() {
        #expect(EditorFontPreferences.keys(for: .source) == (design: "sourceFontDesign", size: "sourceFontSize"))
        #expect(EditorFontPreferences.keys(for: .live) == (design: "editorFontDesign", size: "editorFontSize"))
        #expect(EditorFontPreferences.keys(for: .reading) == (design: "readingFontDesign", size: "readingFontSize"))
    }

    // MARK: - Defaults + clamping

    @Test func resolveDefaultsWhenUnset() {
        let store = DictionaryStore()
        let resolved = EditorFontPreferences.resolve(mode: .reading, store: store)
        #expect(resolved.design == "system")
        #expect(resolved.size == EditorFontPreferences.defaultSize)
    }

    @Test func resolveClampsBelowTheMinimum() {
        let store = DictionaryStore()
        store.set("editorFontSize", 4.0)
        let resolved = EditorFontPreferences.resolve(mode: .live, store: store)
        #expect(resolved.size == EditorFontPreferences.minSize)
    }

    @Test func resolveClampsAboveTheMaximum() {
        let store = DictionaryStore()
        store.set("sourceFontSize", 99.0)
        let resolved = EditorFontPreferences.resolve(mode: .source, store: store)
        #expect(resolved.size == EditorFontPreferences.maxSize)
    }

    @Test func resolveFallsBackToSystemForAnUnknownDesignString() {
        let store = DictionaryStore()
        store.set("readingFontDesign", "comic-sans")
        let resolved = EditorFontPreferences.resolve(mode: .reading, store: store)
        #expect(resolved.design == "system")
    }

    // MARK: - Migration

    @Test func migrationSeedsSourceToMonoWhenLegacyToggleIsTrue() {
        let store = DictionaryStore()
        store.set("sourceModeMonospace", true)
        EditorFontPreferences.migrateIfNeeded(store: store)
        #expect(store.get("sourceFontDesign") as? String == "mono")
    }

    @Test func migrationSeedsSourceToMonoWhenLegacyToggleIsAbsent() {
        let store = DictionaryStore()
        EditorFontPreferences.migrateIfNeeded(store: store)
        #expect(store.get("sourceFontDesign") as? String == "mono")
    }

    @Test func migrationSeedsSourceToLivesDesignWhenLegacyToggleIsFalse() {
        let store = DictionaryStore()
        store.set("sourceModeMonospace", false)
        store.set("editorFontDesign", "serif")
        EditorFontPreferences.migrateIfNeeded(store: store)
        #expect(store.get("sourceFontDesign") as? String == "serif")
    }

    @Test func migrationCopiesSizesFromLive() {
        let store = DictionaryStore()
        store.set("editorFontSize", 20.0)
        store.set("editorFontDesign", "rounded")
        EditorFontPreferences.migrateIfNeeded(store: store)
        #expect(store.get("sourceFontSize") as? Double == 20.0)
        #expect(store.get("readingFontSize") as? Double == 20.0)
        #expect(store.get("readingFontDesign") as? String == "rounded")
    }

    @Test func migrationIsIdempotent() {
        let store = DictionaryStore()
        store.set("sourceModeMonospace", false)
        store.set("editorFontDesign", "serif")
        store.set("editorFontSize", 20.0)
        EditorFontPreferences.migrateIfNeeded(store: store)

        // Change what a second run would seed from — a real second run
        // must still be a no-op because sourceFontDesign is already set.
        store.set("editorFontDesign", "mono")
        store.set("editorFontSize", 12.0)
        EditorFontPreferences.migrateIfNeeded(store: store)

        #expect(store.get("sourceFontDesign") as? String == "serif")
        #expect(store.get("sourceFontSize") as? Double == 20.0)
        #expect(store.get("readingFontDesign") as? String == "serif")
        #expect(store.get("readingFontSize") as? Double == 20.0)
    }

    @Test func resolveAfterMigrationReturnsTheSeededValues() {
        let store = DictionaryStore()
        store.set("sourceModeMonospace", true)
        store.set("editorFontSize", 18.0)
        EditorFontPreferences.migrateIfNeeded(store: store)

        let source = EditorFontPreferences.resolve(mode: .source, store: store)
        #expect(source.design == "mono")
        #expect(source.size == 18)

        let reading = EditorFontPreferences.resolve(mode: .reading, store: store)
        #expect(reading.design == "system")
        #expect(reading.size == 18)
    }

    // MARK: - System sizes

    @Test func defaultsFollowTheSystemBodySize() {
        #expect(EditorFontPreferences.defaultSize == MarkdownTheme.systemBodySize)
        #expect(MarkdownTheme.default.baseFontSize == MarkdownTheme.systemBodySize)
    }

    @Test func headingsUseTheSystemLadderAndNeverShrinkBelowBody() {
        let theme = MarkdownTheme.default
        let sizes = (1 ... 6).map { theme.headingFont(level: $0).pointSize }
        #expect(sizes == sizes.sorted(by: >), "H1 is the biggest and sizes never grow with depth")
        #expect(sizes[0] > theme.baseFontSize, "H1 is bigger than body")
        #expect(sizes[5] == theme.baseFontSize.rounded(), "H6 is body size")
        // Smaller than the old 1.6x ladder (which made H1 26 pt at a 16 pt body).
        #expect(sizes[0] < (theme.baseFontSize * 1.6).rounded())
    }

    @Test func migrationResetsAStoredOldDefaultToTheSystemSizeOnce() {
        let store = DictionaryStore()
        store.set("sourceFontDesign", "mono") // already past the legacy migration
        store.set("editorFontSize", 16.0)
        store.set("sourceFontSize", 16.0)
        store.set("readingFontSize", 22.0) // a deliberate choice: kept
        EditorFontPreferences.migrateIfNeeded(store: store)
        #expect(store.get("editorFontSize") as? Double == Double(EditorFontPreferences.defaultSize))
        #expect(store.get("sourceFontSize") as? Double == Double(EditorFontPreferences.defaultSize))
        #expect(store.get("readingFontSize") as? Double == 22.0)

        // A later explicit 16 is the user's own and must survive subsequent launches.
        store.set("editorFontSize", 16.0)
        EditorFontPreferences.migrateIfNeeded(store: store)
        #expect(store.get("editorFontSize") as? Double == 16.0)
    }

    // MARK: - Reset design

    @Test func resetDesignIsMonospacedForSourceAndSystemElsewhere() {
        #expect(EditorFontPreferences.resetDesign(for: .source) == "mono")
        #expect(EditorFontPreferences.resetDesign(for: .live) == "system")
        #expect(EditorFontPreferences.resetDesign(for: .reading) == "system")
    }

    // MARK: - Text-size relative sizes (spec ux-foundation/05)

    @Test func maximumIsForty() {
        #expect(EditorFontPreferences.maxSize == 40)
        #expect(EditorFontPreferences.clamp(99) == 40)
        #expect(EditorFontPreferences.clamp(36) == 36)
    }

    private func textSizeStore(reading: Double = 19.0) -> DictionaryStore {
        let store = DictionaryStore()
        store.set("sourceFontDesign", "mono")
        store.set("fontSizesMigratedToSystemV1", true)
        store.set("sourceFontSize", 19.0)
        store.set("editorFontSize", 19.0)
        store.set("readingFontSize", reading)
        return store
    }

    @Test func textSizeMigrationResetsAnUntouchedLaunchDefault() {
        let store = textSizeStore()
        EditorFontPreferences.migrateIfNeeded(store: store, systemBodySize: 19, referenceBodySize: 17)
        #expect(store.get("sourceFontSize") as? Double == 17.0)
        #expect(store.get("editorFontSize") as? Double == 17.0)
        #expect(store.get("readingFontSize") as? Double == 17.0)
    }

    @Test func textSizeMigrationConvertsChosenSizesSoTheyLookTheSame() {
        let store = textSizeStore(reading: 22.0)
        EditorFontPreferences.migrateIfNeeded(store: store, systemBodySize: 19, referenceBodySize: 17)
        #expect(store.get("sourceFontSize") as? Double == 17.0)
        // 22 × 17 ÷ 19 = 19.7 → 20, which displays as round(20 × 19 ÷ 17) = 22 again.
        #expect(store.get("readingFontSize") as? Double == 20.0)
        #expect(EditorTextScaling.effectiveSize(stored: 20, bodySize: 19, referenceBodySize: 17) == 22)
    }

    @Test func textSizeMigrationConvertsAChosenSizeBelowTheStandardTextSize() {
        let store = textSizeStore(reading: 18.0)
        EditorFontPreferences.migrateIfNeeded(store: store, systemBodySize: 15, referenceBodySize: 17)
        // 18 × 17 ÷ 15 = 20.4 → 20, displayed as round(20 × 15 ÷ 17) = 18.
        #expect(store.get("readingFontSize") as? Double == 20.0)
        #expect(EditorTextScaling.effectiveSize(stored: 20, bodySize: 15, referenceBodySize: 17) == 18)
    }

    @Test func textSizeMigrationNeverEnlargesASmallSize() {
        let store = textSizeStore(reading: 11.0)
        EditorFontPreferences.migrateIfNeeded(store: store, systemBodySize: 23, referenceBodySize: 17)
        // 11 × 17 ÷ 23 = 8.1 → 8, below minSize on purpose; it displays as round(8 × 23 ÷ 17) = 11.
        #expect(store.get("readingFontSize") as? Double == 8.0)
        #expect(EditorTextScaling.effectiveSize(stored: 8, bodySize: 23, referenceBodySize: 17) == 11)
    }

    @Test func convertedSizesNeverDisplayLarger() {
        let bodies: [CGFloat] = [14, 15, 16, 17, 19, 21, 23, 28, 33, 40, 47, 53]
        for body in bodies {
            for stored in 11 ... 28 {
                let size = EditorFontPreferences.relativeSize(
                    forAbsolute: Double(stored), systemBodySize: body, referenceBodySize: 17
                )
                let shown = EditorTextScaling.effectiveSize(
                    stored: CGFloat(size),
                    bodySize: body,
                    referenceBodySize: 17
                )
                #expect(shown <= CGFloat(stored), "\(stored) pt at body \(body) grew to \(shown)")
                #expect(shown >= CGFloat(stored) - 3, "\(stored) pt at body \(body) shrank to \(shown)")
            }
        }
    }

    @Test func roundingThatWouldGrowStepsDown() {
        // 14 × 17 ÷ 19 = 12.5 → 13 would display 15; the loop steps down to 12, which displays 13.
        #expect(
            EditorFontPreferences.relativeSize(forAbsolute: 14, systemBodySize: 19, referenceBodySize: 17) == 12
        )
        #expect(EditorTextScaling.effectiveSize(stored: 13, bodySize: 19, referenceBodySize: 17) == 15)
    }

    @Test func oldDefaultResetBeforeConversionOnAVeryOldInstall() {
        let store = DictionaryStore()
        store.set("sourceFontDesign", "mono")
        store.set("sourceFontSize", 16.0)
        store.set("editorFontSize", 18.0)
        store.set("readingFontSize", 18.0)
        EditorFontPreferences.migrateIfNeeded(store: store, systemBodySize: 19, referenceBodySize: 17)
        // 16 is the old fixed default → the reference; 18 is chosen → 16, which must stay 16.
        #expect(store.get("sourceFontSize") as? Double == 17.0)
        #expect(store.get("editorFontSize") as? Double == 16.0)
        #expect(store.get("readingFontSize") as? Double == 16.0)
        #expect(store.get("fontSizesMigratedToSystemV1") as? Bool == true)
    }

    @Test func textSizeMigrationConvertsLiveBeforeTheLegacyCopy() {
        let store = DictionaryStore()
        store.set("editorFontSize", 19.0)
        EditorFontPreferences.migrateIfNeeded(store: store, systemBodySize: 19, referenceBodySize: 17)
        #expect(store.get("editorFontSize") as? Double == 17.0)
        #expect(store.get("sourceFontSize") as? Double == 17.0)
        #expect(store.get("readingFontSize") as? Double == 17.0)
    }

    @Test func textSizeMigrationLeavesAFreshInstallAtTheReference() {
        let store = DictionaryStore()
        EditorFontPreferences.migrateIfNeeded(store: store, systemBodySize: 19, referenceBodySize: 17)
        #expect(EditorFontPreferences.resolve(mode: .live, store: store).size == EditorFontPreferences.defaultSize)
        #expect(store.get("fontSizesRelativeToTextSizeV1") as? Bool == true)
    }

    @Test func textSizeMigrationRunsOnce() {
        let store = textSizeStore()
        EditorFontPreferences.migrateIfNeeded(store: store, systemBodySize: 19, referenceBodySize: 17)
        store.set("editorFontSize", 19.0)
        EditorFontPreferences.migrateIfNeeded(store: store, systemBodySize: 19, referenceBodySize: 17)
        #expect(store.get("editorFontSize") as? Double == 19.0)
    }

    @Test func textSizeMigrationIsANoOpWhenSizesMatch() {
        let store = textSizeStore()
        for key in ["sourceFontSize", "editorFontSize", "readingFontSize"] {
            store.set(key, 13.0)
        }
        EditorFontPreferences.migrateIfNeeded(store: store, systemBodySize: 13, referenceBodySize: 13)
        #expect(store.get("sourceFontSize") as? Double == 13.0)
        #expect(store.get("editorFontSize") as? Double == 13.0)
        #expect(store.get("readingFontSize") as? Double == 13.0)
        #expect(store.get("fontSizesRelativeToTextSizeV1") as? Bool == true)
    }

    /// ⌘= / ⌘− move one point in the pressed direction or stay put; a
    /// converted size below the minimum never jumps up to it.
    @Test func zoomStepNeverMovesAgainstTheKeyPressed() {
        let minSize = EditorFontPreferences.minSize
        let maxSize = EditorFontPreferences.maxSize
        #expect(EditorFontPreferences.stepped(8, by: -1) == 8)
        #expect(EditorFontPreferences.stepped(8, by: 1) == 9)
        #expect(EditorFontPreferences.stepped(20, by: 1) == 21)
        #expect(EditorFontPreferences.stepped(20, by: -1) == 19)
        #expect(EditorFontPreferences.stepped(minSize, by: -1) == minSize)
        #expect(EditorFontPreferences.stepped(maxSize, by: 1) == maxSize)
        for size in stride(from: CGFloat(1), through: maxSize, by: 1) {
            #expect(EditorFontPreferences.stepped(size, by: -1) <= size)
            #expect(EditorFontPreferences.stepped(size, by: 1) >= size)
        }
    }
}
