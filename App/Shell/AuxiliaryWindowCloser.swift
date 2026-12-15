#if os(macOS)
    import AppKit

    /// Closes the windows the app lock does not cover: every Task window
    /// (`WindowGroup("Task", id: "task-detail", for: String.self)` in
    /// `NotetakerApp.swift`) and the Settings window (`Settings {}`).
    @MainActor
    enum AuxiliaryWindowCloser {
        static func closeAll() {
            // No `isVisible` filter: a minimised window, and every window while
            // the app is hidden (⌘H), reports false, and would survive the lock
            // with live task content one Dock click away.
            for window in NSApp.windows {
                #if DEBUG
                    NSLog(
                        "AuxiliaryWindowCloser: window id=%@ title=%@",
                        window.identifier?.rawValue ?? "nil",
                        window.title
                    )
                #endif
                if shouldClose(window) {
                    window.close()
                }
            }
        }

        static func shouldClose(_ window: NSWindow) -> Bool {
            let id = window.identifier?.rawValue ?? ""
            return id.hasPrefix("task-detail") || id == "com_apple_SwiftUI_Settings_window"
        }
    }
#endif
