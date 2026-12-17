#if canImport(AppKit)
    import AppKit
    @testable import EditorKit
    import MarkdownKit
    import SwiftUI
    import Testing

    /// Throwaway measurement (never merged): the owner's reports, driven
    /// through the real editor in a window.
    @MainActor
    @Suite(.serialized)
    struct OwnerProbeTests {
        @Observable
        final class Model {
            var text = ""
            var live = true
            var opened: [String] = []
        }

        struct Host: View {
            @Bindable var model: Model
            var body: some View {
                MarkdownEditor(
                    text: Binding(get: { model.text }, set: { model.text = $0 }),
                    livePreview: model.live,
                    onOpenWikilink: { model.opened.append($0.target) },
                    maxTextWidth: 720
                )
                .overlay(alignment: .bottomTrailing) { Text("12 words").padding() }
            }
        }

        private func spin(_ seconds: TimeInterval) async {
            try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
        }

        private func find(_ view: NSView) -> MarkdownTextView? {
            if let found = view as? MarkdownTextView {
                return found
            }
            for sub in view.subviews {
                if let found = find(sub) {
                    return found
                }
            }
            return nil
        }

        private func makeWindow(_ model: Model) async throws -> (NSWindow, MarkdownTextView) {
            _ = NSApplication.shared
            let window = NSWindow(
                contentRect: NSRect(x: 50, y: 50, width: 900, height: 700),
                styleMask: [.titled, .resizable], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: Host(model: model))
            window.makeKeyAndOrderFront(nil)
            await spin(0.3)
            let root = try #require(window.contentView)
            let view = try #require(find(root))
            window.makeFirstResponder(view)
            return (window, view)
        }

        private func weight(_ offset: Int, _ view: MarkdownTextView) -> String {
            guard let storage = view.textStorage, offset >= 0, offset < storage.length,
                  let font = storage.attribute(.font, at: offset, effectiveRange: nil) as? NSFont
            else { return "?" }
            let bold = font.fontDescriptor.symbolicTraits.contains(.bold)
            return "\(bold ? "BOLD" : "n")\(Int(font.pointSize.rounded()))"
        }

        private func collapse(_ values: [String]) -> String {
            var out: [String] = []
            for value in values where out.last != value {
                out.append(value)
            }
            return out.joined(separator: ">")
        }

        private func press(_ key: String, _ view: MarkdownTextView) {
            switch key {
            case "RET": view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
            case "TAB": view.doCommand(by: #selector(NSResponder.insertTab(_:)))
            case "BACK": view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
            default: view.insertText(key, replacementRange: view.selectedRange())
            }
        }

        private func printable(_ text: String) -> String {
            text.replacingOccurrences(of: "\t", with: "\\t").replacingOccurrences(of: "\n", with: "\\n")
        }

        private func headings(_ ranges: [StyledRange], _ text: String) -> String {
            let ns = text as NSString
            return ranges.filter { if case .heading = $0.kind { true } else { false } }.map { item in
                let safe = NSMaxRange(item.range) <= ns.length
                    ? printable(ns.substring(with: item.range)) : "OUT OF RANGE"
                return "\(item.kind)@\(item.range.location)+\(item.range.length)\"\(safe)\""
            }.joined(separator: ", ")
        }

        @Test func variants() {
            let texts = [
                "- testing\n  - testing\n    - ",
                "- testing\n  - testing\n    -",
                "- testing\n  - testing\n    - \n",
                "- testing\n\t- testing\n\t\t- ",
                "- testing\n    - testing\n        - ",
                "* testing\n  * testing\n    * ",
                "1. testing\n   - testing\n     - ",
                "- [ ] testing\n  - [ ] testing\n    - ",
                "testing\n- testing\n  - ",
                "# Note\n\n- testing\n  - testing\n    - \n",
                "- testing\n  - testing\n    - \n- next\n",
                "- a\n  - b\n    - c\n      - ",
            ]
            for text in texts {
                let raw = MarkdownStyler.styleRanges(in: text)
                let kept = MarkdownHighlighter.parse(text)
                print("PROBE \"\(printable(text))\"")
                print("PROBE    raw: \(headings(raw, text))")
                print("PROBE    kept: \(headings(kept, text))")
            }
        }

        @Test func keys() async throws {
            let model = Model()
            let (_, view) = try await makeWindow(model)
            var lines: [String] = []
            for live in [false, true] {
                model.live = live
                model.text = "# Meeting\n\n"
                await spin(0.3)
                view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
                lines.append("== \(live ? "live" : "source")")
                for key in ["- ", "testing", "RET", "TAB", "testing", "RET", "TAB", "x", "BACK"] {
                    press(key, view)
                    await spin(0.4)
                    let ns = view.string as NSString
                    let secondFound = ns.range(of: "testing", options: .backwards).location
                    let firstFound = ns.range(of: "testing").location
                    let second = secondFound == NSNotFound ? -10 : secondFound
                    let first = firstFound == NSNotFound ? -10 : firstFound
                    let parsed = MarkdownHighlighter.parse(view.string)
                    lines.append(" \(key): first \(weight(first + 2, view)) second \(weight(second + 2, view)) text=\"\(printable(ns.substring(from: 11)))\"")
                    lines.append("    raw: \(headings(MarkdownStyler.styleRanges(in: view.string), view.string))")
                    lines.append("    kept: \(headings(parsed, view.string))")
                }
            }
            for line in lines {
                print("PROBE \(line)")
            }
        }

        @Test func bold() async throws {
            let model = Model()
            let (_, view) = try await makeWindow(model)
            let owner = "- Circulate proposed ideas to Chris or have Cindy present them to Chris before the meeting with TCC.\n- Review and sign the time-sensitive document circulated by Robert Haight regarding the Texas Board of Nursing/Dallas nursing. "
            let cases: [(String, String, String, [String])] = [
                ("nested", owner, "Dallas nursing", ["RET", "TAB", "x", "BACK", "BACK"]),
                ("nested-typed", owner, "Dallas nursing", ["RET", " ", " ", "x"]),
                ("newlist", "A plain paragraph line that ends here.", "ends here", ["RET", "-", " ", "a"]),
                ("newlist-star", "A plain paragraph line that ends here.", "ends here", ["RET", "*", " ", "a"]),
                ("after-heading", "## Heading\nA plain line under a heading.", "under a heading", ["RET", "-", " ", "a"]),
            ]
            var lines: [String] = []
            let filler = String(repeating: "A filler paragraph with enough words to make the note long, as real notes are.\n\n", count: 300)
            for long in [false, true] {
                for live in [true, false] {
                    for (name, text, probe, keys) in cases {
                        model.live = live
                        let body = (long ? filler : "") + "# Meeting\n\n" + text
                        model.text = body
                        await spin(0.2)
                        let end = (view.string as NSString).length
                        view.setSelectedRange(NSRange(location: end, length: 0))
                        view.scrollRangeToVisible(NSRange(location: end, length: 0))
                        await spin(0.3)
                        let target = (view.string as NSString).range(of: probe, options: .backwards).location + 2
                        lines.append("== \(name) \(live ? "live" : "source") \(long ? "long" : "short") start \(weight(target, view)) parse-headings=\(MarkdownHighlighter.parse(view.string).count { if case .heading = $0.kind { true } else { false } })")
                        for key in keys {
                            var seen = [weight(target, view)]
                            press(key, view)
                            for step in 0 ..< 16 {
                                seen.append(weight(target, view))
                                await spin(step < 6 ? 0.01 : 0.05)
                            }
                            let ns = view.string as NSString
                            let tail = ns.substring(from: max(0, ns.length - 30))
                            lines.append(" \(key): \(collapse(seen)) tail=\(printable(tail)) model-synced=\(model.text == view.string)")
                        }
                    }
                }
            }
            for line in lines {
                print("PROBE \(line)")
            }
        }

        @Test func menuDirect() async throws {
            let model = Model()
            let (window, view) = try await makeWindow(model)
            var lines: [String] = []
            for live in [true, false] {
                model.live = live
                model.text = "# 7:00 AM–9:00 AM — Focus time\nBrief: [[raw/Transcriptions/Briefs/Focus time — 2026-12-15 07.00.brief]]\n\nSome more text below.\n"
                await spin(0.4)
                let ns = view.string as NSString
                let loc = ns.range(of: "Focus time — 2026").location + 3
                let screen = view.firstRect(forCharacterRange: NSRange(location: loc, length: 1), actualRange: nil)
                let inWindow = window.convertFromScreen(screen)
                let point = NSPoint(x: inWindow.midX, y: inWindow.midY)
                let event = try #require(NSEvent.mouseEvent(
                    with: .rightMouseDown, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ))
                var chain: [String] = []
                var hit = window.contentView?.superview?.hitTest(point)
                while let current = hit {
                    chain.append(String(describing: type(of: current)))
                    hit = current.superview
                    if chain.count > 12 { break }
                }
                let viewPoint = view.convert(point, from: nil)
                let index = view.characterIndexForInsertion(at: viewPoint)
                let link = WikilinkHitTest.link(at: index, in: view.string)
                let items = view.menu(for: event)?.items.map { $0.isSeparatorItem ? "---" : $0.title } ?? ["nil menu"]
                lines.append("== \(live ? "live" : "source") loc=\(loc) index=\(index) link=\(link?.target ?? "none") hasHook=\(view.linkMenuItems != nil)")
                lines.append(" hit: \(chain.joined(separator: " < "))")
                lines.append(" menu(for:): \(items.prefix(8).joined(separator: " | "))")
                // Control-click: a left mouse down with the control key.
                if let control = NSEvent.mouseEvent(
                    with: .leftMouseDown, location: point, modifierFlags: [.control],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ) {
                    let controlItems = view.menu(for: control)?.items.map { $0.isSeparatorItem ? "---" : $0.title } ?? ["nil menu"]
                    lines.append(" ctrl menu(for:): \(controlItems.prefix(8).joined(separator: " | "))")
                }
            }
            for line in lines {
                print("PROBE \(line)")
            }
        }

        /// The whole AppKit path: the event goes to the window, the menu
        /// that starts tracking is recorded and cancelled.
        @Test func menuFull() async throws {
            let model = Model()
            let (window, view) = try await makeWindow(model)
            model.live = true
            model.text = "# 7:00 AM–9:00 AM — Focus time\nBrief: [[raw/Transcriptions/Briefs/Focus time — 2026-12-15 07.00.brief]]\n\nSome more text below.\n"
            await spin(0.4)
            let ns = view.string as NSString
            let loc = ns.range(of: "Focus time — 2026").location + 3
            let screen = view.firstRect(forCharacterRange: NSRange(location: loc, length: 1), actualRange: nil)
            let inWindow = window.convertFromScreen(screen)
            let point = NSPoint(x: inWindow.midX, y: inWindow.midY)
            final class Tracked: @unchecked Sendable {
                var items: [String] = []
            }
            let box = Tracked()
            let token = NotificationCenter.default.addObserver(
                forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil
            ) { note in
                nonisolated(unsafe) let menu = note.object as? NSMenu
                MainActor.assumeIsolated {
                    guard let menu else { return }
                    box.items.append(menu.items.prefix(6).map { $0.isSeparatorItem ? "---" : $0.title }.joined(separator: " | "))
                    menu.perform(
                        #selector(NSMenu.cancelTrackingWithoutAnimation), with: nil, afterDelay: 0.05,
                        inModes: [.eventTracking, .default, .modalPanel]
                    )
                }
            }
            defer { NotificationCenter.default.removeObserver(token) }
            print("PROBE full: sending")
            for type in [NSEvent.EventType.rightMouseDown] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ))
                window.sendEvent(event)
            }
            await spin(0.3)
            print("PROBE full: tracked \(box.items.isEmpty ? "nothing" : box.items.joined(separator: " // "))")
        }
    }
#endif
