#if canImport(AppKit)
    import AppKit
    @testable import EditorKit
    import MarkdownKit
    import SwiftUI
    import Testing

    /// Right-click and Control-click on a link: the menu the editor's event
    /// monitor shows before AppKit dispatches the click.
    @MainActor
    struct LinkMenuTests {
        private final class Box { var text = "" }

        private nonisolated(unsafe) static var keepAlive: [Any] = []

        /// The owner's line.
        private let text = "# 7:00 AM–9:00 AM — Focus time\n"
            + "Brief: [[raw/Transcriptions/Briefs/Focus time — 2026-12-15 07.00.brief]]\n\n"
            + "plain words here\n"

        private func editor() -> (NSWindow, MarkdownTextView, MarkdownEditor.Coordinator) {
            let box = Box()
            box.text = text
            let coordinator = MarkdownEditor.Coordinator(
                text: Binding(get: { box.text }, set: { box.text = $0 }), theme: .default
            )
            coordinator.onOpenWikilink = { _ in }
            let textView = MarkdownTextView.makeTextKit2()
            textView.frame = NSRect(x: 0, y: 0, width: 600, height: 400)
            textView.delegate = coordinator
            textView.isRichText = false
            textView.string = text
            textView.linkMenuItems = { [weak coordinator] index, view in
                coordinator?.linkMenuItems(at: index, in: view) ?? []
            }
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                styleMask: [.titled], backing: .buffered, defer: false
            )
            window.isReleasedWhenClosed = false
            window.contentView = textView
            coordinator.restyle(textView)
            if let layout = textView.textLayoutManager {
                layout.ensureLayout(for: layout.documentRange)
            }
            Self.keepAlive.append(contentsOf: [textView, box, window, coordinator] as [Any])
            return (window, textView, coordinator)
        }

        private func click(
            _ type: NSEvent.EventType, on needle: String, in textView: MarkdownTextView,
            window: NSWindow, modifiers: NSEvent.ModifierFlags = []
        ) throws -> NSEvent {
            if let layout = textView.textLayoutManager {
                layout.ensureLayout(for: layout.documentRange)
            }
            let offset = (text as NSString).range(of: needle).location + 2
            let screen = textView.firstRect(forCharacterRange: NSRange(location: offset, length: 1), actualRange: nil)
            let rect = window.convertFromScreen(screen)
            return try #require(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: rect.midX, y: rect.midY), modifierFlags: modifiers,
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1
            ))
        }

        @Test(arguments: [true, false])
        func rightClickOnTheBriefLinkOffersOpen(_ live: Bool) throws {
            let (window, textView, coordinator) = editor()
            coordinator.livePreview = live
            coordinator.restyle(textView)
            for (type, modifiers) in [
                (NSEvent.EventType.rightMouseDown, NSEvent.ModifierFlags()), (.leftMouseDown, [.control]),
            ] {
                let event = try click(type, on: "Focus time — 2026", in: textView, window: window, modifiers: modifiers)
                let menu = coordinator.linkContextMenu(for: event, in: textView)
                let landed = textView.characterIndexForInsertion(at: textView.convert(
                    event.locationInWindow,
                    from: nil
                ))
                #expect(
                    menu?.items.first?.title == "Open “Focus time — 2026-12-15 07.00.brief”",
                    "\(type) landed on \(landed) of \((text as NSString).length)"
                )
            }
        }

        @Test func otherClicksAreLeftToAppKit() throws {
            let (window, textView, coordinator) = editor()
            let plain = try click(.leftMouseDown, on: "Focus time — 2026", in: textView, window: window)
            #expect(coordinator.linkContextMenu(for: plain, in: textView) == nil)
            let command = try click(
                .leftMouseDown, on: "Focus time — 2026", in: textView, window: window, modifiers: [.command, .control]
            )
            #expect(coordinator.linkContextMenu(for: command, in: textView) == nil)
            let offLink = try click(.rightMouseDown, on: "words here", in: textView, window: window)
            #expect(coordinator.linkContextMenu(for: offLink, in: textView) == nil)
            let other = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                styleMask: [.titled], backing: .buffered, defer: false
            )
            other.isReleasedWhenClosed = false
            Self.keepAlive.append(other)
            let elsewhere = try #require(NSEvent.mouseEvent(
                with: .rightMouseDown, location: NSPoint(x: 100, y: 380), modifierFlags: [],
                timestamp: 0, windowNumber: other.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1
            ))
            #expect(coordinator.linkContextMenu(for: elsewhere, in: textView) == nil)
        }
    }
#endif
