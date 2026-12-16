#if canImport(AppKit)
    import AppKit
    @testable import EditorKit
    import MarkdownKit
    import SwiftUI
    import Testing

    /// Throwaway measurement (never merged): types markdown into the real
    /// editor in a window and records how the page moves.
    @MainActor
    @Suite(.serialized)
    struct ScrollProbeTests {
        @Observable
        final class Model {
            var text = ""
            var live = true
        }

        struct Host: View {
            @Bindable var model: Model
            var body: some View {
                MarkdownEditor(text: $model.text, livePreview: model.live, maxTextWidth: 720)
            }
        }

        final class Recorder: NSObject {
            var origins: [CGFloat] = []
            var heights: [CGFloat] = []
            @objc func moved(_ note: Notification) {
                if let clip = note.object as? NSClipView {
                    origins.append(clip.bounds.origin.y)
                }
            }

            @objc func resized(_ note: Notification) {
                if let view = note.object as? NSView {
                    heights.append(view.frame.height)
                }
            }
        }

        private func note(sections: Int) -> String {
            var text = "# Probe note\n\n"
            for index in 0 ..< sections {
                text += """
                ## Section \(index)

                Paragraph \(
                    index
                ) is long enough that it wraps over more than one line in a column that is seven hundred and twenty points wide, as most real paragraphs do in a note. It has **bold**, `code` and a #tag in it.

                - first item \(index) with some words after it
                - second item \(
                    index
                ), which is long enough that it wraps on to a second line in the column because it goes on and on
                  - nested item \(index)
                - [ ] a task \(index) >friday !p1 #work

                > a quote \(index)

                ```
                let value = \(index)
                print(value)
                ```


                """
            }
            return text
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

        /// The line's top on screen (relative to the visible area), from
        /// the layout as it stands.
        private func screenY(_ offset: Int, _ view: MarkdownTextView) -> CGFloat? {
            guard let layout = view.textLayoutManager, let content = layout.textContentManager,
                  let location = content.location(content.documentRange.location, offsetBy: offset),
                  let fragment = layout.textLayoutFragment(for: location),
                  fragment.state == .layoutAvailable,
                  let clip = view.enclosingScrollView?.contentView
            else { return nil }
            return fragment.layoutFragmentFrame.minY + view.textContainerInset.height - clip.bounds.origin.y
        }

        private func r(_ value: CGFloat?) -> String {
            value.map { String(Int($0.rounded())) } ?? "nil"
        }

        private func collapse(_ values: [String]) -> String {
            var out: [String] = []
            for value in values where out.last != value {
                out.append(value)
            }
            return out.joined(separator: ">")
        }

        @Test func probe() async throws {
            _ = NSApplication.shared
            let model = Model()
            let window = NSWindow(
                contentRect: NSRect(x: 50, y: 50, width: 900, height: 700),
                styleMask: [.titled, .resizable], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: Host(model: model))
            window.makeKeyAndOrderFront(nil)
            await spin(0.3)
            let root = try #require(window.contentView)
            let found = find(root)
            let view = try #require(found)
            let scroller = try #require(view.enclosingScrollView)
            let clip = scroller.contentView
            clip.postsBoundsChangedNotifications = true
            view.postsFrameChangedNotifications = true
            let recorder = Recorder()
            NotificationCenter.default.addObserver(
                recorder, selector: #selector(Recorder.moved(_:)),
                name: NSView.boundsDidChangeNotification, object: clip
            )
            NotificationCenter.default.addObserver(
                recorder, selector: #selector(Recorder.resized(_:)),
                name: NSView.frameDidChangeNotification, object: view
            )
            window.makeFirstResponder(view)

            let scripts: [(String, [String])] = [
                ("returns", ["RET", "a", "RET", "b", "RET", "c", "RET", "d", "RET", "e"]),
                ("enclose", ["DEL", "DEL", "`", "`", "`", "RET", "BACK", "BACK"]),
                ("plain", ["p", "l", "a", "i", "n"]),
                ("bullets", ["-", " ", "a", "RET", "TAB", "b", "RET", "c"]),
                ("bold", ["*", "*", "b", "o", "*", "*", " ", "x"]),
                ("code", ["`", "c", "`", " ", "x"]),
                ("fence", ["`", "`", "`", "RET", "c", "RET", "`", "`", "`", "RET", "x"]),
                ("heading", ["#", " ", "H", "RET", "x"]),
                ("quote", [">", " ", "q", "RET", "x"]),
                ("rule", ["-", "-", "-", "RET", "x"]),
                ("table", ["|", " ", "a", " ", "|", "RET", "|", "-", "|", "RET", "x"]),
                ("task", ["-", " ", "[", " ", "]", " ", "t"]),
                ("link", ["[", "[", "N", "]", "]", " ", "x"]),
            ]
            var lines: [String] = []
            for sections in [25, 70] {
                for live in [true, false] {
                    for place in ["middle", "bottom"] {
                        for (name, keys) in scripts {
                            model.live = live
                            model.text = note(sections: sections) + "\n<!-- \(name) \(place) \(live) -->\n"
                            await spin(0.12)
                            let ns = view.string as NSString
                            let target = sections / 2
                            let anchor = ns.range(of: "- first item \(target) ").location
                            let above = ns.range(of: "## Section \(target)\n").location
                            let below = ns.range(of: "> a quote \(target)\n").location
                            // A blank line of its own above the list.
                            view.setSelectedRange(NSRange(location: anchor, length: 0))
                            view.insertText("\n\n", replacementRange: NSRange(location: anchor, length: 0))
                            view.setSelectedRange(NSRange(location: anchor, length: 0))
                            view.scrollRangeToVisible(NSRange(location: anchor, length: 0))
                            await spin(0.25)
                            if let layout = view.textLayoutManager { layout.ensureLayout(for: layout.documentRange) }
                            await spin(0.05)
                            let y = screenY(anchor, view) ?? -1
                            let wanted: CGFloat = place == "middle" ? 300 : clip.bounds.height - 30
                            clip.scroll(to: NSPoint(x: 0, y: clip.bounds.origin.y + y - wanted))
                            view.enclosingScrollView?.reflectScrolledClipView(clip)
                            await spin(0.25)
                            lines.append(
                                "== \(sections) \(live ? "live" : "source") \(place) \(name) clipH=\(r(clip.bounds.height)) caret@\(r(screenY(anchor, view)))"
                            )
                            for key in keys {
                                recorder.origins = [clip.bounds.origin.y]
                                recorder.heights = [view.frame.height]
                                let quote = below + growth(view, sections, name, place, live)
                                var fonts = [font(quote + 2, view)]
                                var tops = [r(screenY(above, view))]
                                var bottoms = [r(screenY(below + growth(view, sections, name, place, live), view))]
                                switch key {
                                case "RET": view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
                                case "DEL": view.doCommand(by: #selector(NSResponder.deleteForward(_:)))
                                case "BACK": view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
                                case "TAB": view.doCommand(by: #selector(NSResponder.insertTab(_:)))
                                default:
                                    view.insertText(key, replacementRange: view.selectedRange())
                                }
                                for step in 0 ..< 14 {
                                    fonts.append(font(
                                        below + 2 + growth(view, sections, name, place, live), view
                                    ))
                                    tops.append(r(screenY(above, view)))
                                    bottoms.append(r(
                                        screenY(below + growth(view, sections, name, place, live), view)
                                    ))
                                    await spin(step < 6 ? 0.008 : 0.03)
                                }
                                let origins = collapse(recorder.origins.map { r($0) })
                                let heights = collapse(recorder.heights.map { r($0) })
                                let top = collapse(tops), bottom = collapse(bottoms)
                                let moved = top.contains(">") || origins.contains(">")
                                let bounced = bottom.split(separator: ">").count > 2
                                let sizes = heights.split(separator: ">").count > 2
                                let restyled = collapse(fonts)
                                if moved || bounced || sizes || restyled.contains(">") {
                                    lines.append(
                                        " \(key): \(moved ? "MOVED " : "")\(bounced ? "BOUNCE " : "")above \(top) below \(bottom) clip \(origins) height \(heights) fontBelow \(restyled)"
                                    )
                                }
                            }
                        }
                    }
                }
            }
            for line in lines {
                print("PROBE \(line)")
            }
        }

        private func font(_ offset: Int, _ view: MarkdownTextView) -> String {
            guard let storage = view.textStorage, offset < storage.length,
                  let font = storage.attribute(.font, at: offset, effectiveRange: nil) as? NSFont
            else { return "?" }
            return font.fontName.contains("Mono") ? "CODE" : "text"
        }

        @Test func timing() {
            for sections in [25, 45, 70, 140, 280, 560] {
                let text = note(sections: sections)
                let clock = ContinuousClock()
                var best = Duration.seconds(100)
                for _ in 0 ..< 5 {
                    best = min(best, clock.measure {
                        let styled = MarkdownHighlighter.parse(text)
                        _ = SyntaxMarkers.markerGroups(in: text, styled: styled)
                    })
                }
                print("PROBE TIME \((text as NSString).length) chars: \(best)")
            }
        }

        /// How much the note has grown since the case started.
        private func growth(
            _ view: MarkdownTextView, _ sections: Int, _ name: String, _ place: String, _ live: Bool
        ) -> Int {
            let base = note(sections: sections) + "\n<!-- \(name) \(place) \(live) -->\n"
            return (view.string as NSString).length - (base as NSString).length
        }
    }
#endif
