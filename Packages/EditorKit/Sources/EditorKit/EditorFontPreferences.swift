import Foundation

/// Small abstraction over UserDefaults so `EditorFontPreferences` can be
/// unit tested against a plain dictionary instead of real UserDefaults. The
/// app passes `UserDefaults.standard`.
public protocol EditorFontStore {
    func get(_ key: String) -> Any?
    func set(_ key: String, _ value: Any)
}

extension UserDefaults: EditorFontStore {
    public func get(_ key: String) -> Any? {
        object(forKey: key)
    }

    public func set(_ key: String, _ value: Any) {
        set(value, forKey: key)
    }
}

/// Per-mode font design + size (Source / Live Preview / Reading — spec 04).
/// Live keeps the pre-existing keys (`editorFontDesign` / `editorFontSize`)
/// because Live is what those always applied to; Source and Reading get
/// their own so all three can diverge. A one-time migration seeds
/// Source/Reading from the legacy shared size and the old
/// `sourceModeMonospace` toggle, then that toggle is never read again.
public enum EditorFontPreferences {
    public static let minSize: CGFloat = 11
    public static let maxSize: CGFloat = 40
    /// The body size at the standard text size (`EditorTextScaling.referenceBodySize`): sizes are
    /// stored relative to it and multiplied by the system text-size ratio at display time.
    public static let defaultSize: CGFloat = EditorTextScaling.referenceBodySize
    public static let defaultDesign = "system"

    /// "system" | "serif" | "rounded" | "mono" — the vocabulary
    /// `MarkdownTheme.systemDesign` and `ReadingStyle`'s design mapping
    /// both switch on. Anything else falls back to `defaultDesign`.
    private static let validDesigns: Set<String> = ["system", "serif", "rounded", "mono"]

    /// The legacy shared toggle — read only by `migrateIfNeeded`, never by
    /// `resolve`. Left in the store untouched after migration runs.
    private static let legacyMonospaceKey = "sourceModeMonospace"

    /// UserDefaults key names, not @AppStorage bindings — callers bind with
    /// `@AppStorage(EditorFontPreferences.keys(for: .source).design)`.
    public static func keys(for mode: EditorMode) -> (design: String, size: String) {
        switch mode {
        case .source: ("sourceFontDesign", "sourceFontSize")
        case .live: ("editorFontDesign", "editorFontSize")
        case .reading: ("readingFontDesign", "readingFontSize")
        }
    }

    /// The design a per-row Reset restores. Source resets to the legacy
    /// monospace default (matching `migrateIfNeeded`'s true/absent case);
    /// Live and Reading reset to the shared default.
    public static func resetDesign(for mode: EditorMode) -> String {
        mode == .source ? "mono" : defaultDesign
    }

    public static func clamp(_ size: CGFloat) -> CGFloat {
        min(max(size, minSize), maxSize)
    }

    /// One ⌘= / ⌘− step. Never moves against `delta`: a stored size outside
    /// `minSize ... maxSize` (the text-size conversion can store one below
    /// `minSize`) steps by `delta` or stays put, instead of jumping to the
    /// range's edge.
    public static func stepped(_ size: CGFloat, by delta: CGFloat) -> CGFloat {
        min(max(size + delta, min(minSize, size)), max(maxSize, size))
    }

    /// Reads a mode's current design + size, clamping the size and falling
    /// back to defaults for anything unset or unrecognized.
    public static func resolve(mode: EditorMode, store: EditorFontStore) -> (design: String, size: CGFloat) {
        let (designKey, sizeKey) = keys(for: mode)
        let rawDesign = store.get(designKey) as? String ?? defaultDesign
        let design = validDesigns.contains(rawDesign) ? rawDesign : defaultDesign
        let rawSize = store.get(sizeKey) as? Double ?? Double(defaultSize)
        return (design, clamp(CGFloat(rawSize)))
    }

    /// Safe to call on every launch: each step is guarded by its own flag or
    /// key, so a second run changes nothing. The text-size conversion runs
    /// first, on the sizes stored before this launch, so the two older steps
    /// only ever write values that are already relative to the reference.
    public static func migrateIfNeeded(
        store: EditorFontStore,
        systemBodySize: CGFloat = MarkdownTheme.systemBodySize,
        referenceBodySize: CGFloat = EditorTextScaling.referenceBodySize
    ) {
        migrateToTextSizeRelative(store: store, systemBodySize: systemBodySize, referenceBodySize: referenceBodySize)
        migrateLegacyKeys(store: store)
        migrateToSystemSizes(store: store)
    }

    /// Sizes used to be absolute points; they are now relative to the standard text size and
    /// scaled by the system text-size ratio at display time. Once, convert every stored size
    /// to the largest whole size whose display is no larger than before (Robert, 2026-12-15:
    /// nothing grows). Most sizes look exactly the same; rounding can make a few 1 pt smaller.
    /// The result may be below `minSize`: the display path does not clamp stored sizes, and
    /// clamping here would enlarge a small size at a large text size.
    private static let textSizeRelativeMigrationKey = "fontSizesRelativeToTextSizeV1"
    static let minStoredSize = 1.0

    private static func migrateToTextSizeRelative(
        store: EditorFontStore,
        systemBodySize: CGFloat,
        referenceBodySize: CGFloat
    ) {
        guard store.get(textSizeRelativeMigrationKey) == nil else { return }
        if systemBodySize != referenceBodySize, systemBodySize > 0 {
            // On an install that never ran the system-sizes step, an exact 16 is the old fixed
            // default: reset it here, before converting, so that step cannot later mistake a
            // converted chosen size that happens to be 16 for that default.
            let resetsOldDefault = store.get(systemSizesMigrationKey) == nil
            for mode in [EditorMode.source, .live, .reading] {
                let sizeKey = keys(for: mode).size
                guard let stored = store.get(sizeKey) as? Double else { continue }
                if resetsOldDefault, stored == previousDefaultSize {
                    store.set(sizeKey, Double(referenceBodySize))
                } else {
                    store.set(
                        sizeKey,
                        relativeSize(
                            forAbsolute: stored, systemBodySize: systemBodySize, referenceBodySize: referenceBodySize
                        )
                    )
                }
            }
            if resetsOldDefault {
                store.set(systemSizesMigrationKey, true)
            }
        }
        store.set(textSizeRelativeMigrationKey, true)
    }

    /// The largest whole size, at most `maxSize`, that displays no larger than `stored` did.
    static func relativeSize(
        forAbsolute stored: Double, systemBodySize: CGFloat, referenceBodySize: CGFloat
    ) -> Double {
        var size = min(
            max((stored * Double(referenceBodySize) / Double(systemBodySize)).rounded(), minStoredSize),
            Double(maxSize)
        )
        while size > minStoredSize, displayed(size, systemBodySize, referenceBodySize) > stored {
            size -= 1
        }
        return size
    }

    private static func displayed(_ size: Double, _ body: CGFloat, _ reference: CGFloat) -> Double {
        Double(EditorTextScaling.effectiveSize(stored: CGFloat(size), bodySize: body, referenceBodySize: reference))
    }

    /// The default used to be a fixed 16 pt and the legacy migration above wrote it into
    /// every mode, so an untouched install has `16.0` stored and would never pick up the
    /// system sizes. Once, reset exactly-16 values to the new default; anything the user
    /// changed (any other size) is theirs and stays.
    private static let systemSizesMigrationKey = "fontSizesMigratedToSystemV1"
    private static let previousDefaultSize = 16.0

    private static func migrateToSystemSizes(store: EditorFontStore) {
        guard store.get(systemSizesMigrationKey) == nil else { return }
        for mode in [EditorMode.source, .live, .reading] {
            let sizeKey = keys(for: mode).size
            if let stored = store.get(sizeKey) as? Double, stored == previousDefaultSize {
                store.set(sizeKey, Double(defaultSize))
            }
        }
        store.set(systemSizesMigrationKey, true)
    }

    private static func migrateLegacyKeys(store: EditorFontStore) {
        let sourceKeys = keys(for: .source)
        guard store.get(sourceKeys.design) == nil else { return }

        let liveKeys = keys(for: .live)
        let liveDesign = store.get(liveKeys.design) as? String ?? defaultDesign
        let liveSize = store.get(liveKeys.size) as? Double ?? Double(defaultSize)

        // true or absent (nil) -> mono; explicit false -> Live's design.
        let monospaceToggle = store.get(legacyMonospaceKey) as? Bool ?? true
        store.set(sourceKeys.design, monospaceToggle ? "mono" : liveDesign)
        store.set(sourceKeys.size, liveSize)

        let readingKeys = keys(for: .reading)
        store.set(readingKeys.design, liveDesign)
        store.set(readingKeys.size, liveSize)
    }
}
