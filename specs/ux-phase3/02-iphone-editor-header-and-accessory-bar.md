# 02 — iPhone editor chrome + keyboard accessory bar + Notes list bar

> **Re-verified 2026-12-14 at `990f0f0`.** `NotesView.swift` did not change since `c7aa738`; its numbers below were re-read and corrected where the original was a line or two off. `MarkdownEditor.swift` **did** change (commits `0b7cf0f`, `0cad24b`: +9 lines above the iOS half, and a new outside-swap block in `updateUIView`), so every EditorKit number below is new. **Numbers are pre-Track A** (A5 edits EditorKit font code and fixed sizes; A3 relabels icon helpers in `NotesView`): locate by the symbol named next to each number.
> **Amended 2026-12-14** by `06-amendments.md` §1, §2, §8 (accessory bar replaces the format row on iPhone), §9 (44 pt bar, tap = sigil, long-press alternatives, Pick Date), §10 (`minWidth: 380`, Notes list bar). This spec was largely rewritten by those amendments; the title changed with it.
> **Corrected while re-baselining:** the wrap strings are not in `formattingControls` (it sends `ShellCommand`s); they are in `ShellCommand.editorCommand` (`App/Shell/ShellCommands.swift:234-252`). The link sheet and the image file-importer are attached to format-row views, which matters now that the row can be absent.

## Goal

On a compact-width iPhone the editor has **no in-content tool row**: the nav bar carries the title, a mode button and a ⋯ menu, and formatting plus task-token insertion live in a keyboard accessory bar. On regular width (iPad) the editor keeps one in-content row (format cluster + mode picker) with 44 pt targets and gets a tokens-only accessory bar. The inspector becomes a sheet on compact width. The Notes list's eight 24 pt icons become a nav-bar button and a menu on iOS. The Mac header (Phase 2 spec 04) is untouched.

## Verified findings

- iOS header today (`App/Notes/NotesView.swift:1123-1136`, `#else` at `:1117`): one `HStack` of `formatBar` (scrolls, `.background(.bar)` on iOS `:1278`) · `Divider` · `modePicker` (icons, fixed 108 pt `:1161`) · `Divider` · `noteActionBar` (`:1173-1257`: daily ◀ ▶, AI menu, Proofread, Lock, Project, Link graph, Focus, Inspector — up to 9 × 24 pt). The nav-bar title is already set on iOS (`.navigationTitle(selectedTitle)` + `.inline`, `:1653-1656`).
- macOS already has `overflowMenu`/`overflowItem`/`overflowToggle` built from `ShellCommand` + `performMenuCommand` (`:1064-1116`) but inside `#if os(macOS)` (opened above `editorHeader` `:1008`). `performMenuCommand` (`:1681`) and `publishCommandState` (`:1665`) are shared, and `commands.isAvailable` works on iOS.
- Format row internals: `formattingControls` (`:1282-1384`) = heading `Menu` (`:1283-1300`), `formatButton(icon, help, ShellCommand, …)` × 8 (`:1302-1331`), `linkButton` (`:1333`, defined `:1425-1438`), insert `Menu` (`:1335-1369`: Table, Image…, Horizontal Rule, five table-structure items). Glyph frames are `26×22` (`:1293`, `:1296`, `:1366`, `:1395`, `:1430`). `formatButton` → `sendEditorCommand(_: ShellCommand)` (`:1713-1716`) → `command.editorCommand` (`ShellCommands.swift:234-252`: bold `**`/`**`, italic `*`/`*`, strikethrough `~~`/`~~`, code `` ` ``/`` ` ``, lists `"- "`, `"1. "`, `"- [ ] "`, quote `"> "`, table block with `cursorOffset: 2`, rule `"---"`).
- Two modifiers hang off format-row views: `.sheet(isPresented: $showingLinkPopover) { linkEditPopover }` on `linkButton` (`:1437`) and `.fileImporter(isPresented: $showingImagePicker, …)` on the insert `Menu` (`:1370-1384`). `linkAction()` (`:1721`) opens the link sheet when the caret is in a link, otherwise inserts the template.
- Mode: `@AppStorage("editorMode") editorMode` (`:36`), `modeBinding` (`:1757-1759`), `setMode(_:)` (`:1764`); `EditorMode` has `symbol`, `title`, `shortTitle`, `isEditing`, `next` (`EditorKit/EditorMode.swift`).
- Inspector: `detail` puts `NoteInspector` in an `HStack` at a fixed 270 pt next to `editorPane.frame(minWidth: 380, idealWidth: 720, maxWidth: .infinity)` (`:952-967`; the `minWidth` is `:954`). 380 > 375 pt. `showInspector` is plain `@State` on iOS (`:129-133`).
- `editorPane` (`:1572-1658`): locked placeholder (`:1573-1586`, no header on either platform), else `VStack { editorHeader; Divider(); ReadingView | MarkdownEditor(…) }`; the `MarkdownEditor(` call is `:1609-1634` and ends with `maxTextWidth:`.
- Notes list: `sidebar` puts `sidebarActionBar` above `noteList` (`:413`); the bar (`:421-468`) is New note · `sidebarMoreMenu` (`:474-540`: New Folder…, New from Template, Today's Daily Note, macOS vault menu) · Import · Add files · Spacer · Refresh/progress · Sort menu · Collapse · Trash, each a 24×24 `actionIcon` (`:542-554`) at 4 pt spacing. The sidebar's nav chain is `.navigationTitle("Notes").settingsButton()` (`:217-218`).
- iOS editor: `MarkdownEditor: UIViewRepresentable` (`Packages/EditorKit/Sources/EditorKit/MarkdownEditor.swift:1224`), fields `:1225-1255`, `init` `:1257-1297`, `makeUIView` builds `MarkdownUITextView` (`:1308-1343`), `updateUIView` (`:1345-1395`). In `updateUIView`: an **outside-swap block** (`:1364-1370`: when `textView.text != text` it assigns the binding's text and clears the undo stack), then the pending-command block (`:1380-1394`: `lastCommandID` dedupe → `MarkdownEditing.apply` → `textStorage.replaceCharacters` → `selectedRange` → `restyle` → `Task { @MainActor in text = textView.text; command = nil }`). iOS `Coordinator` `:1398`, `lastCommandID` `:1414`. The iOS checkbox tap publishes synchronously (`handleCheckboxTap` `:1774-1782`: `text.wrappedValue = updated`). No `inputAccessoryView` anywhere. EditorKit already depends on TaskEngine (`Package.swift:13`; `RecurrenceEngine` is used at `:1777`).
- `EditorCommand` (`MarkdownEditing.swift:5-39`) has wrap / toggleLinePrefix / setHeading / link / editLink / removeLink / replaceRange / insertBlock / five table cases but no plain insertion. `MarkdownEditing.apply` (`:64`) switches over it exhaustively (the only exhaustive switch over `EditorCommand` outside tests; `TableEditing.swift:303` has a `default`). The `?kind` list lives once in `AutocompleteContext.kindVocabulary` (`Autocomplete.swift:15`).
- `maxTextWidth` was added to both platform inits for call-site parity (macOS `:62`/`:83`/`:103`, iOS `:1255`/`:1276`/`:1296`); the same pattern serves the accessory parameter.

## Design

### A. Size class (`NotesView.swift`)

```swift
#if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
#endif
private var isCompact: Bool {
    #if os(iOS)
        horizontalSizeClass == .compact
    #else
        false
    #endif
}
```

### B. iOS header (`#else` branch of `editorHeader`) — amended, 06 §8

```swift
#else
    @ViewBuilder private var editorHeader: some View {
        if !isCompact {                                   // iPad regular width: one row
            HStack(spacing: 0) {
                formatBar.frame(maxWidth: .infinity, alignment: .leading)   // no .background(.bar): one tone
                modePicker.padding(.horizontal, 8)                             // icons, 108 pt, unchanged
            }
            .frame(minHeight: 44)
            .background(Color.headerBackground)
        }
        // compact: nothing. The nav bar and the accessory bar carry everything.
    }
#endif
```
- `formatBar` (`:1259-1280`): remove the iOS `.background(.bar)`; the macOS `.frame(height: 32)` stays macOS-only.
- The `Divider()` under `editorHeader` in `editorPane` (`:1594`): `#if os(iOS) if !isCompact { Divider() } #else Divider() #endif`.
- 44 pt targets on iOS for the five glyph frames listed above: add one helper and use it at each site. (Track A3 changes `formatButton`'s body for VoiceOver labels and keeps its signature; keep A3's labels and change only the frame.)

```swift
private extension View {
    /// macOS: the 26×22 glyph frame the format row always had. iOS: a 44 pt minimum hit area.
    @ViewBuilder func formatGlyphFrame() -> some View {
        #if os(macOS)
            frame(width: 26, height: 22)
        #else
            frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        #endif
    }
}
```
- Delete `noteActionBar` (`:1173-1257`) and its `#if !os(macOS)`. Its items all have homes in the ⋯ menu.
- **Re-host the two modifiers on iOS.** Extract the importer's completion closure (`:1372-1383`) into `private func attachPickedImage(_ outcome: Result<URL, Error>)` (body unchanged). Wrap the existing `.sheet(…linkEditPopover)` (`:1437`) and `.fileImporter(…)` (`:1370-1384`) in `#if os(macOS)` (the importer now calls `attachPickedImage`), and on iOS attach the same two modifiers to the `VStack` in `editorPane` (`:1592`), so they exist whether or not the format row is on screen. Exactly one attachment per platform.

### C. iOS nav bar (where the title is set, `:1653-1656`)

Factor the macOS `overflowMenu` body into a shared `@ViewBuilder private var overflowItems` (outside `#if os(macOS)`, together with `overflowItem` and `overflowToggle`, no body changes); the macOS `overflowMenu` wraps it unchanged.

```swift
#if !os(macOS)
.navigationTitle(selectedTitle)
.navigationBarTitleDisplayMode(.inline)
.toolbar {
    ToolbarItemGroup(placement: .topBarTrailing) {
        if isCompact {
            modeMenuButton
        } else if let day = model.openDailyNoteDate {
            Button("Previous day", systemImage: "chevron.backward") { stepDailyNote(from: day, by: -1) }
            Button("Next day", systemImage: "chevron.forward") { stepDailyNote(from: day, by: 1) }
        }
        Menu { compactItems; overflowItems } label: { Label("Note actions", systemImage: "ellipsis.circle") }
    }
}
#endif
```
- `modeMenuButton` (iOS): `Menu { Picker("Editor mode", selection: modeBinding) { ForEach(EditorMode.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) } } } label: { Label("Editor mode: \(editorMode.title)", systemImage: editorMode.symbol) } primaryAction: { toggleReading() }`. `toggleReading()`: in an editing mode, remember it in `@State private var lastEditingMode = EditorMode.live` and `setMode(.reading)`; in Reading, `setMode(lastEditingMode)`. Tap = flip between reading and writing; touch-and-hold = pick any of the three.
- `compactItems` (iOS, `@ViewBuilder`, empty unless `isCompact`): when `model.openDailyNoteDate` is set, "Previous Day" (`chevron.backward`) and "Next Day" (`chevron.forward`) calling `stepDailyNote`; when `editorMode.isEditing && !model.lockedPlaceholder`, "Insert Image…" (`photo`) → `showingImagePicker = true` and "Edit Link…" (`link`) → `linkAction()`, disabled when `selectionContext.link == nil`; then a `Divider()`.
- The locked-note placeholder is unchanged.

### D. Inspector and editor width (`detail`)

- `editorPane.frame(minWidth: 380, idealWidth: 720, maxWidth: .infinity)` (`:954`) stays on macOS; on iOS it is `.frame(maxWidth: .infinity)` (06 §10). Track A5 deliberately leaves this line to this spec (`specs/ux-foundation/05-dynamic-type.md`).
- `#if os(iOS)`: when `isCompact`, do **not** add the `HStack` panel; instead `.sheet(isPresented: $showInspector) { NavigationStack { NoteInspector(…same args…, onJump: { scrollTarget = $0; showInspector = false }, onOpen: { showInspector = false; model.select($0) }).navigationTitle("Inspector").navigationBarTitleDisplayMode(.inline).toolbar { Button("Done") { showInspector = false } } }.presentationDetents([.medium, .large]) }`. Regular width (iPad) keeps the side panel.
- macOS branch byte-identical.

### E. Notes list bar on iOS (06 §10)

- `sidebar` (`:413`): `sidebarActionBar` only on macOS (`#if os(macOS)`).
- Extract the three platform-neutral buttons of `sidebarMoreMenu` (`:476-491`: New Folder…, New from Template, Today's Daily Note) into `@ViewBuilder private var sidebarCreateItems`; `sidebarMoreMenu` uses it (no behaviour change on the Mac).
- iOS, on the sidebar's nav chain after `.settingsButton()` (`:218`):

```swift
#if os(iOS)
.toolbar {
    ToolbarItemGroup(placement: .topBarTrailing) {
        Button("New Note", systemImage: "square.and.pencil") { model.createNote() }
        Menu {
            sidebarCreateItems
            Divider()
            Button("Import Document…", systemImage: "square.and.arrow.down") { showingImporter = true }
            Button("Add Files or Folders…", systemImage: "folder.badge.plus") { showingVaultImporter = true }
            Divider()
            Picker("Sort", selection: $noteSortOrder) {
                Label("Name", systemImage: "textformat").tag("name")
                Label("Recently modified", systemImage: "clock").tag("modified")
            }
            Button("Collapse All Folders", systemImage: "rectangle.compress.vertical") { expandedFolders.removeAll() }
            Button(model.refreshing ? "Refreshing…" : "Refresh from iCloud", systemImage: "arrow.clockwise") {
                Task { await refreshVault() }
            }.disabled(model.refreshing)
            Divider()
            Button("Trash…", systemImage: "trash") { showingTrash = true }
        } label: { Label("More", systemImage: "ellipsis.circle") }
    }
}
#endif
```
  Same actions as the strip, nothing new. (`refreshVault()` `:2484` rescans; that is the existing explicit user action, not a new automatic one.)

### F. `EditorCommand.insertToken` (EditorKit, both platforms)

```swift
/// Insert `token` at the caret (replacing the selection), with one space before it when the
/// character before the insertion point is not whitespace or a line start — "call Amber" + ">today"
/// gives "call Amber >today". Caret lands after the token.
case insertToken(String)
```
`MarkdownEditing.apply`: `needsSpace = selection.location > 0 && !CharacterSet.whitespacesAndNewlines.contains(the UTF-16 unit before selection)`; `replacement = (needsSpace ? " " : "") + token`; `EditResult(range: selection, replacement:, selection: NSRange(location: selection.location + replacement.utf16.count, length: 0))`. No `ShellCommand` case: it is not a menu command.

### G. Bar items (EditorKit, new `EditorAccessoryItems.swift`, Foundation only, both platforms so tests run on the Mac) — amended, 06 §9

```swift
public enum EditorAccessoryContent: Sendable, Equatable { case full, tokens }

public struct EditorAccessoryItem: Equatable, Sendable, Identifiable {
    public struct Alternative: Equatable, Sendable { public let title: String; public let command: EditorCommand }
    public let id: String                     // stable key, listed below
    public let symbol: String                 // SF Symbol name
    public let label: String                  // VoiceOver label and large-content title
    public let command: EditorCommand?        // what a tap does; nil when the menu is the tap action
    public let alternatives: [Alternative]    // the button's menu; empty = no menu
    public let offersDatePicker: Bool         // menu ends with "Pick Date…" (only "due")
    public var menuIsPrimary: Bool { command == nil }
}

public enum EditorAccessoryItems {
    public static func items(for content: EditorAccessoryContent) -> [EditorAccessoryItem]
}
```
`.full`, in this order (most used first):

| id | symbol | label | tap | menu (touch and hold, unless noted) |
|---|---|---|---|---|
| `todo` | `checklist` | To-do | `.toggleLinePrefix("- [ ] ")` | — |
| `due` | `calendar` | Due date | `.insertToken(">")` | Today `>today`, Tomorrow `>tomorrow`, Monday … Sunday `>monday` … `>sunday`, then Pick Date… |
| `priority` | `exclamationmark` | Priority | `.insertToken("!")` | P1 … P4 → `!p1` … `!p4` |
| `bold` | `bold` | Bold | `.wrap("**", "**")` | — |
| `italic` | `italic` | Italic | `.wrap("*", "*")` | — |
| `tag` | `number` | Tag | `.insertToken("#")` | — |
| `mention` | `at` | Person | `.insertToken("@")` | — |
| `kind` | `questionmark` | Kind | `.insertToken("?")` | one per `AutocompleteContext.kindVocabulary`, title = the word capitalized → `?<kind>` |
| `repeat` | `repeat` | Repeat | `.insertToken("&")` | Every day `&every day`, Every week `&every week`, Every 2 weeks `&every 2 weeks`, Every month `&every month`, After 1 week `&after 1 week` |
| `heading` | `textformat.size` | Text style | — (menu on tap) | Title/Heading/Subheading/Body → `.setHeading(1/2/3/0)` |
| `bullet` | `list.bullet` | Bullet list | `.toggleLinePrefix("- ")` | — |
| `numbered` | `list.number` | Numbered list | `.toggleLinePrefix("1. ")` | — |
| `quote` | `quote.opening` | Quote | `.toggleLinePrefix("> ")` | — |
| `link` | `link` | Link | `.link` | — |
| `strikethrough` | `strikethrough` | Strikethrough | `.wrap("~~", "~~")` | — |
| `code` | `chevron.left.forwardslash.chevron.right` | Code | ``.wrap("`", "`")`` | — |
| `insert` | `plus.square` | Insert | — (menu on tap) | Table → `.insertBlock("| Column 1 | Column 2 |\n| --- | --- |\n|  |  |", cursorOffset: 2)`, Horizontal Rule → `.insertBlock("---", cursorOffset: nil)`, Add Row Below, Add Column After, Delete Row, Delete Column, Align Table → the five table cases |

`.tokens` = `due, priority, tag, mention, kind, repeat` in that order. Every string is the one `ShellCommand.editorCommand` uses (copied; EditorKit cannot import the app). Token buttons all behave alike: a tap types the sigil so the user keeps typing (`>` then `fri`), touch and hold offers whole tokens.

### H. Accessory bar (EditorKit, iOS only; new `EditorAccessoryBar.swift`, whole file `#if os(iOS)`)

```swift
@MainActor final class EditorAccessoryBar: UIInputView {
    var onCommand: ((EditorCommand) -> Void)?
    var onPickDate: (() -> Void)?
    var onDismiss: (() -> Void)?
    let content: EditorAccessoryContent
    init(content: EditorAccessoryContent)
    // 44 pt tall, inputViewStyle .keyboard; a horizontal UIScrollView of buttons built from
    // EditorAccessoryItems.items(for: content), and a pinned trailing "keyboard.chevron.compact.down"
    // button ("Hide keyboard") behind a hairline separator.
}

/// Replaces the keyboard while the user picks a date for the ">" token.
@MainActor final class EditorDatePickerInput: UIInputView {
    var onInsert: ((Date) -> Void)?
    var onCancel: (() -> Void)?
    init()   // a row with "Cancel" (leading) and "Insert Date" (trailing, prominent) above a
             // UIDatePicker(datePickerMode: .date, preferredDatePickerStyle: .wheels)
}
```
Buttons: `UIButton.Configuration.plain()`, **44×44 pt minimum** (width ≥ 44, full bar height), image `UIImage(systemName:withConfiguration: .init(textStyle: .body))`, `accessibilityLabel = item.label`. Tap → `onCommand(item.command)`. Items with alternatives get `button.menu = UIMenu(children: …)`; `showsMenuAsPrimaryAction = item.menuIsPrimary` (so token buttons show the menu on touch-and-hold, heading/insert on tap). "Pick Date…" calls `onPickDate`. Token buttons add `accessibilityHint = "Touch and hold for choices"` and one `UIAccessibilityCustomAction` per alternative, so VoiceOver reaches them through the actions rotor. Dynamic Type: the bar cannot grow, so set `maximumContentSizeCategory = .accessibilityMedium` on the bar, add `UILargeContentViewerInteraction()` to it, and give every button `showsLargeContentViewer = true`, `largeContentTitle = item.label`. Dark mode follows the keyboard style.

Wiring in `MarkdownEditor`: new `accessoryBar: EditorAccessoryContent? = nil` as the last parameter of **both** platform inits (macOS stores and ignores it, same as `maxTextWidth`).
- Extract the middle of the pending-command block (`:1382-1386`) into the iOS coordinator:

```swift
/// Applies `command` to the text view (apply → replaceCharacters → selectedRange → restyle).
/// Does NOT publish the text: the caller does, in its own way. False when nothing applied.
@discardableResult func perform(_ command: EditorCommand, on textView: UITextView) -> Bool
```
  `updateUIView` keeps its `lastCommandID` dedupe and its publish exactly: `if context.coordinator.perform(pending.command, on: textView) { Task { @MainActor in text = textView.text; command = nil } } else { Task { @MainActor in command = nil } }`.
- The bar publishes **synchronously**, like `handleCheckboxTap` does: `bar.onCommand = { [weak textView, weak coordinator] cmd in guard let textView, let coordinator else { return }; if coordinator.perform(cmd, on: textView) { coordinator.text.wrappedValue = textView.text } }`. A deferred publish would let the next `updateUIView` see `textView.text != text`, put the old text back and clear undo (the outside-swap block, `:1364-1370`).
- `Coordinator.installAccessory(_ content: EditorAccessoryContent?, on textView: UITextView)`: stores `accessoryContent`; nil → `inputAccessoryView = nil`; else builds the bar, sets the three callbacks (`onDismiss` → `textView.resignFirstResponder()`; `onPickDate` → `showDatePicker(on:)`), assigns `inputAccessoryView`. Called from `makeUIView`, and from `updateUIView` when `accessoryBar != coordinator.accessoryContent` (iPad Split View can change the size class), followed by `textView.reloadInputViews()`.
- `Coordinator.showDatePicker(on:)`: `textView.inputView = EditorDatePickerInput()`; `onInsert` → `perform(.insertToken(">" + RecurrenceEngine.isoDay(date)), on: textView)`, publish synchronously, then `textView.inputView = nil; textView.reloadInputViews()`; `onCancel` → the last two calls only. Add `textViewDidEndEditing(_:)` to the iOS coordinator (it has none today) to reset `inputView = nil`, so the picker never outlives an editing session. The caret never moves and no view controller is presented.

`NotesView` passes `accessoryBar: accessoryContent` at the `MarkdownEditor(` call (`:1609-1634`), where `accessoryContent` is `nil` on macOS, `.full` when `isCompact`, `.tokens` otherwise.

Known limitation (pre-existing path): `textStorage.replaceCharacters` does not register with `UITextView`'s undo manager, so bar edits are not shake-undoable, the same as toolbar edits today. Record in PROGRESS; do not switch the shared path to `insertText` in this pass.

## Acceptance criteria

1. Phone (compact), Live or Source: nav bar = file-name title, a mode button showing the current mode's icon, and ⋯; **no row between the nav bar and the text**. Tapping the mode button flips to Reading and back to the mode you were in; touch-and-hold lists Source / Live Preview / Reading with the current one checked. ⋯ lists (on a daily note) Previous Day, Next Day; Insert Image…, Edit Link… (editing modes); then Rename…, Proofread…, Summarize Note, Extract Action Items (+ status line while running), Lock/Remove Lock, Make/Remove Project Flag, Focus Mode ✓, Show Inspector ✓, Link Graph…, Move to Trash… with the same enable rules as the Mac menu.
2. iPad (regular width): one row, format cluster scrolling on the left, Source/Live/Reading icons at the right, every glyph a 44 pt target; daily ◀ ▶ and ⋯ in the nav bar; inspector as the side panel.
3. Inspector on the phone opens as a sheet; Done closes it; tapping an outline heading jumps and closes; tapping a backlink closes and opens that note.
4. Keyboard up on the phone → accessory bar in the table's order; every button performs its edit on a scratch note; tapping `>` after "call Amber" yields `call Amber >`; touch-and-hold `>` › Tomorrow yields `call Amber >tomorrow`; `>` › Pick Date… swaps the keyboard for date wheels, Insert Date yields `>2026-12-18` (the picked day) and the keyboard returns, Cancel inserts nothing; `?` lists exactly the five kinds; Insert › Table inserts the same table as the Mac's; ⌄ dismisses the keyboard; Reading mode shows no bar; the edit autosaves (visible on the Mac within seconds). iPad: the bar shows the six token buttons only.
5. Insert Image… and Edit Link… work from the ⋯ menu on the phone (the importer and the link sheet open); on iPad they still open from the row.
6. Notes list on iOS: no icon strip; nav bar has New Note and a "More" menu with every action the strip had; `grep -n 'sidebarActionBar' App/Notes/NotesView.swift` shows its definition and one use inside `#if os(macOS)`.
7. A 375 pt phone shows the editor without horizontal clipping (`grep -n 'minWidth: 380' App/Notes/NotesView.swift` shows the line only under `#if os(macOS)`, or nothing if A5 removed it).
8. EditorKit tests, all ×3 on the Mac (CI `build-and-test`):
   - `MarkdownEditingTests`: `insertTokenAddsSpaceAfterWord` (`"call Amber"`, caret at end → `"call Amber >today"`), `insertTokenNoSpaceAtLineStart` (`""` → `">today"`; `"a\n"` caret after the newline → `"a\n>today"`), `insertTokenAfterSpaceAddsNone` (`"call "` → `"call >today"`), `insertTokenReplacesSelection` (`"call [Amber]"` selected → `"call !p1"`), `insertTokenBareSigil` (`"call Amber"` + `">"` → `"call Amber >"`), each asserting the caret is after the token.
   - new `EditorAccessoryItemsTests`: `fullOrderStartsWithMostUsed` (first five ids `todo, due, priority, bold, italic`), `tokensContentIsTheSixTokenButtons`, `kindAlternativesComeFromVocabulary` (commands == `kindVocabulary.map { .insertToken("?\($0)") }`), `dueOffersTodayTomorrowWeekdaysAndPicker` (9 alternatives, `offersDatePicker`), `tokenButtonsTapInsertsBareSigil`, `everyItemHasALabelAndUniqueId`, `onlyHeadingAndInsertOpenTheirMenuOnTap`.
9. Accessibility (06 §2): VoiceOver names every bar button, the mode button ("Editor mode: Live Preview"), "Note actions", "New Note", "More"; token alternatives are reachable from the actions rotor; at AX3 the nav bar still shows the mode button and ⋯, and touch-and-hold on a bar button shows the large-content HUD. `grep -n 'onTapGesture' Packages/EditorKit/Sources/EditorKit/EditorAccessory*.swift` returns nothing.
10. macOS: `NotesView` header, ⋯ contents, the inspector panel, the icon strip and the link/image flows behave exactly as in Phase 2; `MarkdownEditor` macOS builds with the new parameter; no accessory bar on the Mac.
11. Regression (phone): checkbox tap in the editor still stamps ✅; wikilink tap in Reading mode still opens; Rename sheet, Trash/Undo, conflict sheet, lock/unlock sheet, proofread sheet, link graph, image picker all open from their new homes; Face ID lock unaffected; ⌘Z after typing still undoes typing.

## Files expected to change

`App/Notes/NotesView.swift`; `Packages/EditorKit/Sources/EditorKit/{MarkdownEditing.swift, MarkdownEditor.swift, EditorAccessoryItems.swift (new), EditorAccessoryBar.swift (new)}`; `Packages/EditorKit/Tests/EditorKitTests/{MarkdownEditingTests.swift, EditorAccessoryItemsTests.swift (new)}`.
Must NOT touch: `App/Shell/*` (01, 04), `TodoView.swift`, `NotesModel.swift`, `ReadingKit`, `MarkdownRichTextView.swift` (unless `MarkdownUITextView` needs a one-line hook; prefer not), `ShellCommands.swift`, the macOS half of `MarkdownEditor.swift` beyond the one new init parameter.

## Test plan

- Builder: the tests in acceptance 8; CI green (macOS build, iOS Simulator build, `format`); greps in 6, 7, 9.
- Robert: `verify.sh` (macOS, iOS Debug, iOS Release), then acceptance 1–7, 9 and 11 on a scratch note `_phase3-scratch.md` (trash it afterwards), once on the phone and once on an iPad or the iPad simulator.

## Non-goals

An iOS autocomplete popover for `#`/`@`/`[[` (Phase 4 "iOS autocomplete"); editable title in the nav bar; hardware-keyboard shortcuts on iPad; undo registration for programmatic edits; the Mac header; a user-customizable bar; a full accessory bar on iPad; time-of-day in Pick Date (Track C1 adds the grammar first); haptics in the editor.

## Builder model

sonnet. Three places need care: (1) the coordinator extraction (§H) must keep the `lastCommandID` dedupe and the `Task { @MainActor in text = …; command = nil }` publish order in `updateUIView` exactly, and the bar must publish synchronously; (2) the two re-hosted modifiers (§B) must end up attached exactly once per platform; (3) nothing in the macOS branches moves except the three documented extractions (`overflowItems`, `sidebarCreateItems`, `attachPickedImage`).
