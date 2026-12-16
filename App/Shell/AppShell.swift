import AppIntentsKit
import DesignKit
import IndexKit
import SecurityKit
import SwiftUI
#if os(macOS)
    import AppKit
#endif

/// Root shell. macOS: Obsidian-style ribbon + custom top tab bar over
/// always-mounted views (the beta TabView's tab highlight blinked on
/// every keystroke and bounced between tabs — instant, animation-free
/// switching with no view recreation replaces it). iOS keeps the
/// adaptive TabView.
struct AppShell: View {
    let indexService: VaultIndexService
    let notesModel: NotesModel
    let extrasStore: TaskExtrasStore
    /// The menu bar's command bus (owned by `NotetakerApp`, so it survives
    /// the shell being rebuilt on a vault switch).
    let commands: ShellCommandBus
    let undoCenter: UndoCenter
    @State private var selectedTab = AppShell.restoredTab()
    @State private var showingPalette = false
    /// Ribbon → tab signals: incrementing pops the matching sheet.
    @State private var quickAddSignal = 0
    #if os(iOS)
        /// Bumped when the Today tab is re-tapped; TodayView returns to today.
        @State private var todayResetSignal = 0
    #endif
    @State private var newProjectSignal = 0
    #if os(iOS)
        /// Which Browse destination is showing (nil = the Browse list). Lives here, outside the
        /// tabs, so it survives a lock like `selectedTab` does.
        @State private var browseDestination: BrowseDestination?
    #endif
    /// A link that arrived while locked, or before the index was ready; routed once (spec ux-phase3/04).
    @State private var pendingDeepLink: DeepLink?
    /// Raised to open a task's detail on the To-Do tab (iPhone); `TodoView` consumes it.
    @State private var openTaskRequest: TaskOpenRequest?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appLockEnabled") private var appLockEnabled = false
    @AppStorage("appLockGrace") private var appLockGrace = 60.0
    /// Locked from the first frame when App Lock is on, so no note text is
    /// drawn before the cover appears.
    @State private var locked = UserDefaults.standard.bool(forKey: "appLockEnabled")
    @State private var lastUnlocked: Date?
    /// Set after the first `appLockEnabled` check, so only launch locks.
    @State private var launchLockChecked = false
    @State private var backgroundedAt: Date?
    #if os(macOS)
        @State private var calendarSnapshotPublisher = CalendarSnapshotPublisher()
        @State private var remoteReplicaService = RemoteReplicaService.shared
        @State private var meetingNotesLinker = MeetingNotesLinker.shared
        @AppStorage("calendarShareWithMCP") private var calendarShareWithMCP = false
    #endif

    private static let tabs: [(id: String, title: String, icon: String)] = [
        ("notes", "Notes", "note.text"),
        ("todo", "To-Do", "checklist"),
        ("projects", "Projects", "calendar.day.timeline.left"),
        ("meetings", "Meetings", "person.3"),
        ("calendar", "Calendar", "calendar"),
        ("tags", "Tags", "number"),
        ("vault", "Vault", "icloud"),
    ]

    private static var visibleTabs: [(id: String, title: String, icon: String)] {
        #if DEBUG
            tabs
        #else
            tabs.filter { $0.id != "vault" }
        #endif
    }

    private var visibleTabs: [(id: String, title: String, icon: String)] {
        Self.visibleTabs
    }

    /// UserDefaults hint for the tab the Mac relaunches on (spec ux-phase2/03).
    private static let selectedTabKey = "ui.selectedTab"

    /// UserDefaults key for the iPhone's launch tab (Settings › General › Launch).
    static let launchTabKey = "ui.launchTab"
    /// The tabs the launch-tab setting may name; anything else falls back to Today.
    static let launchTabs = ["notes", "todo", "today", "browse"]

    /// The tab to open on: the saved one on the Mac if it is still a visible
    /// tab (a Release build with a saved "vault" falls back), else Notes.
    /// Read when the state is created rather than in a `.task`, so the shell
    /// never mounts the Notes tab for a frame on its way to another one.
    private static func restoredTab() -> String {
        #if os(macOS)
            if let saved = UserDefaults.standard.string(forKey: selectedTabKey),
               visibleTabs.contains(where: { $0.id == saved }) {
                return saved
            }
            return "notes"
        #else
            let saved = UserDefaults.standard.string(forKey: launchTabKey) ?? "today"
            return launchTabs.contains(saved) ? saved : "today"
        #endif
    }

    var body: some View {
        // The lock screen replaces the shell rather than covering it, so nothing
        // of the vault stays in the accessibility tree, the responder chain or
        // under a presented sheet while locked. The ZStack keeps the modifier
        // chain's identity stable across the swap.
        ZStack {
            if locked {
                lockScreen
            } else {
                shellContent
            }
        }
        .onChange(of: scenePhase) {
            switch scenePhase {
            case .background, .inactive:
                if backgroundedAt == nil {
                    backgroundedAt = Date()
                }
            case .active:
                if AppLockPolicy.shouldLock(
                    enabled: appLockEnabled,
                    lastUnlocked: lastUnlocked,
                    backgroundedAt: backgroundedAt,
                    gracePeriod: appLockGrace
                ) {
                    lock()
                }
                backgroundedAt = nil
            @unknown default:
                break
            }
        }
        .onChange(of: commands.requestID) {
            guard let command = commands.pending, command.scope == .shell else { return }
            guard !locked || command == .closeWindow else { return }
            perform(command)
        }
        // Link handling sits on the outer chain, never inside `shellContent`: a URL must be
        // received while the lock screen is showing (it is parked until unlock).
        .onOpenURL { url in
            guard let link = DeepLink(url: url) else { return }
            route(link)
        }
        .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
        .onChange(of: indexService.state) {
            if indexService.state != .starting, let link = pendingDeepLink {
                pendingDeepLink = nil
                route(link)
            }
        }
        .onChange(of: selectedTab) {
            #if os(macOS)
                UserDefaults.standard.set(selectedTab, forKey: Self.selectedTabKey)
            #endif
        }
        .task(id: appLockEnabled) {
            // Launch lock: enabled + never unlocked this run. Turning App Lock
            // on later, in Settings, counts as an unlock now: the grace period
            // starts, and Settings stays open to set it (locking here would
            // close the Settings window, or tear down the sheet on iOS).
            if appLockEnabled, lastUnlocked == nil {
                if launchLockChecked {
                    lastUnlocked = Date()
                } else {
                    lock()
                }
            }
            launchLockChecked = true
        }
        .sheet(isPresented: $showingPalette) {
            CommandPalette(
                notes: notesModel.notes.map {
                    let components = $0.relativePath.split(separator: "/")
                    return PaletteRanking.Note(
                        id: $0.id,
                        title: URL(fileURLWithPath: $0.relativePath)
                            .deletingPathExtension().lastPathComponent,
                        folder: components.count > 1 ? components.dropLast().joined(separator: "/") : nil
                    )
                },
                recents: notesModel.recents,
                commands: ShellCommand.allCases
                    .filter { $0 != .commandPalette && $0.isAvailable(commands) }
                    .map { ($0, paletteTitle($0)) },
                searchBodies: { indexService.searchNoteIds($0) },
                onOpenNote: { id in
                    notesModel.openNote(id, jumpToLine: nil)
                    selectedTab = "notes"
                },
                onCommand: { commands.perform($0) },
                onQuickAdd: { text in Task { await indexService.quickAdd(text) } },
                isPresented: $showingPalette
            )
        }
        .task {
            // Not left to the Notes tab: the shell can open on another
            // tab, and the palette, Tags and To-Do jumps all need the
            // vault listing. `start()` runs once, whoever calls first.
            await notesModel.start()
        }
        .task {
            indexService.onNoteMutated = { [weak notesModel = notesModel] noteId in
                notesModel?.reloadIfDisplayed(noteId: noteId)
            }
            indexService.beforeNoteMutation = { [weak notesModel = notesModel] noteId in
                guard let notesModel, notesModel.selectedID == noteId else { return }
                await notesModel.flushSave(allowRename: false)
            }
            notesModel.dailySectionsProvider = { [weak indexService = indexService] in
                indexService?.dailySections() ?? (week: "", continuous: "", horizon: "")
            }
            #if os(iOS)
                // Widget check-off while the app is alive (also while locked: nothing is shown).
                TaskCompletion.inAppHandler = { [weak indexService = indexService] taskId, rawLine in
                    guard let service = indexService, service.state == .ready else { return false }
                    let open = service.openTasks()
                    // The id is "<noteId>#<line>" and lines shift: never complete by id alone.
                    let noteId = DeepLink.splitTaskId(taskId)?.noteId
                    guard let record = open.first(where: { $0.id == taskId && $0.rawLine == rawLine })
                        ?? open.first(where: { $0.noteId == noteId && $0.rawLine == rawLine })
                    else { return false }
                    await service.toggle(record)
                    // `toggle` writes nothing for a drifted or unreadable line, so let the index,
                    // which it just refreshed, say what the widget shows.
                    service.publishWidgetSnapshot()
                    return true
                }
            #endif
            await indexService.start()
        }
        #if os(macOS)
        .task { calendarSnapshotPublisher.start() }
        .task { remoteReplicaService.start(indexService: indexService) }
        .task { meetingNotesLinker.start(indexService: indexService, notesModel: notesModel) }
        .onChange(of: calendarShareWithMCP) { calendarSnapshotPublisher.settingsChanged() }
        .task {
            // Scene storage restores window frames independently of the
            // saved-state purge — clamp anything the buggy sizing builds
            // persisted beyond the visible screen.
            try? await Task.sleep(for: .milliseconds(400))
            for window in NSApplication.shared.windows where window.isVisible {
                guard let screen = window.screen ?? NSScreen.main else { continue }
                let visible = screen.visibleFrame
                if window.frame.width > visible.width || window.frame.height > visible.height {
                    let size = NSSize(
                        width: min(1150, visible.width - 60),
                        height: min(760, visible.height - 60)
                    )
                    let origin = NSPoint(
                        x: visible.midX - size.width / 2,
                        y: visible.midY - size.height / 2
                    )
                    window.setFrame(NSRect(origin: origin, size: size), display: true)
                }
            }
        }
        #endif
    }

    /// The `.shell`-scope half of the command bus: everything that works
    /// from any tab (File, Go, the palette). `NotesView` performs the
    /// Notes-tab scopes off the same requests.
    private func perform(_ command: ShellCommand) {
        switch command {
        case .newNote:
            notesModel.createNote()
            selectedTab = "notes"
        case .newTask:
            show("todo") { quickAddSignal += 1 }
        case .newProject:
            #if os(iOS)
                browseDestination = .projects
                show("browse") { newProjectSignal += 1 }
            #else
                show("projects") { newProjectSignal += 1 }
            #endif
        case .dailyNote:
            notesModel.openDailyNote()
            selectedTab = "notes"
        case .refreshVault:
            Task {
                await notesModel.refresh()
                await indexService.rescan()
            }
        case .goNotes: selectedTab = "notes"
        case .goTodo: selectedTab = "todo"
        #if os(iOS)
            case .goProjects: openBrowse(.projects)
            case .goMeetings: openBrowse(.meetings)
            case .goCalendar: openBrowse(.calendar)
            case .goTags: openBrowse(.tags)
            case .goVault: break
        #else
            case .goProjects: selectedTab = "projects"
            case .goMeetings: selectedTab = "meetings"
            case .goCalendar: selectedTab = "calendar"
            case .goTags: selectedTab = "tags"
            case .goVault: selectedTab = "vault"
        #endif
        case .commandPalette: showingPalette = true
        case .closeNote:
            #if os(macOS)
                closeNote()
            #endif
        case .closeWindow:
            #if os(macOS)
                if let key = NSApp.keyWindow, !key.isSheet {
                    key.performClose(nil)
                }
            #endif
        default: break
        }
    }

    /// The palette row title for a command. Lock and Project flip with the
    /// open note's state, exactly as the menu bar's items do.
    private func paletteTitle(_ command: ShellCommand) -> String {
        switch command {
        case .lockNote: commands.selectedIsLockable ? "Remove Lock" : command.title
        case .toggleProject: commands.selectedIsProject ? "Remove Project Flag" : command.title
        default: command.title
        }
    }

    /// Switches to `tab`, then bumps a ribbon-style signal. A tab's
    /// `.onChange(of: signal)` ignores the value it is first built with, so
    /// a signal raised in the same turn as the switch never reaches a tab
    /// that was not already on screen; wait for the new tab to mount.
    private func show(_ tab: String, thenSignal signal: @escaping () -> Void) {
        guard selectedTab != tab else {
            signal()
            return
        }
        selectedTab = tab
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            signal()
        }
    }

    /// Locked, or about to be: on a warm resume a URL can arrive before `.active` applies a lock
    /// that is already due. Same inputs as that handler, so the lock follows and `unlock()` delivers.
    private var isLockedOrDue: Bool {
        locked || AppLockPolicy.shouldLock(
            enabled: appLockEnabled,
            lastUnlocked: lastUnlocked,
            backgroundedAt: backgroundedAt,
            gracePeriod: appLockGrace
        )
    }

    /// Whether `link` can't be routed by the index yet: parked while the index starts, sent to
    /// Today when it failed (it would otherwise wait for ever).
    private func deferredUntilIndexed(_ link: DeepLink) -> Bool {
        switch indexService.state {
        case .ready: return false
        case .starting: pendingDeepLink = link
        case .failed: route(.today)
        }
        return true
    }

    /// Sends a `notetaker://` link to its destination. While locked (or due to be), or until the
    /// index is ready for the routes that need it, the link is parked in `pendingDeepLink` and
    /// routed once.
    private func route(_ link: DeepLink) {
        if isLockedOrDue {
            pendingDeepLink = link
            return
        }
        switch link {
        case .today:
            #if os(iOS)
                selectedTab = "today"
            #else
                selectedTab = "todo"
            #endif
        case .tasks:
            selectedTab = "todo"
        case .capture:
            if deferredUntilIndexed(link) {
                return
            }
            show("todo") { quickAddSignal += 1 }
        case let .note(id, line):
            if deferredUntilIndexed(link) {
                return
            }
            if notesModel.notesById[id] != nil {
                notesModel.openNote(id, jumpToLine: line)
                selectedTab = "notes"
            } else {
                route(.today)
            }
        case let .task(id):
            if deferredUntilIndexed(link) {
                return
            }
            if indexService.openTasks().contains(where: { $0.id == id }) {
                #if os(iOS)
                    show("todo") { openTaskRequest = TaskOpenRequest(id: UUID(), taskId: id) }
                #else
                    openWindow(id: "task-detail", value: id)
                #endif
            } else if let (noteId, line) = DeepLink.splitTaskId(id) {
                route(.note(id: noteId, line: line))
            } else {
                route(.today)
            }
        }
    }

    #if os(macOS)
        /// ⌘W. In the vault window it closes the open note's tab (selecting
        /// the previous one, or nothing) and never the window; in the Task
        /// window or Settings it closes that window. Only the vault's
        /// WindowGroup uses `.hiddenTitleBar`, which is how it is told apart.
        private func closeNote() {
            guard let key = NSApp.keyWindow, !key.isSheet else { return }
            if key.titleVisibility == .hidden {
                guard selectedTab == "notes", let id = notesModel.selectedID else { return }
                notesModel.closeTab(id)
            } else {
                key.performClose(nil)
            }
        }
    #endif

    @ViewBuilder private var shellContent: some View {
        #if os(macOS)
            HStack(spacing: 0) {
                ribbon
                Divider()
                VStack(spacing: 0) {
                    topTabBar
                    Divider()
                    mountedViews
                }
            }
        #else
            TabView(selection: tabSelection) {
                Tab("Notes", systemImage: "note.text", value: "notes") {
                    notesTab
                }
                Tab("Tasks", systemImage: "checklist", value: "todo") {
                    todoTab
                }
                Tab("Today", systemImage: "sun.max", value: "today") {
                    todayTab
                }
                Tab("Browse", systemImage: "square.grid.2x2", value: "browse") {
                    browseTab
                }
                Tab("Search", systemImage: "magnifyingglass", value: "search", role: .search) {
                    searchTab
                }
                // No Vault tab on iOS: it is a Debug-only container browser (still on the
                // Mac). Projects, Meetings, Tags and Calendar live under Browse.
            }
            .tabViewStyle(.sidebarAdaptable)
        #endif
    }

    /// Plain switch: exactly ONE view in the hierarchy — mounting all
    /// tabs unions their window toolbars into the min size (scripted
    /// resize check clamped at 1410pt even with toolbarVisibility(.hidden);
    /// the beta does not unregister hidden toolbars). Perceived switch lag
    /// is solved by caching the editor's NSTextView in EditorKit instead.
    @ViewBuilder private var mountedViews: some View {
        switch selectedTab {
        case "todo": todoTab
        case "projects": projectsTab()
        case "meetings": meetingsTab()
        case "calendar": calendarTab
        case "tags": tagsTab()
        #if DEBUG
            case "vault": vaultTab
        #endif
        default: notesTab
        }
    }

    private func meetingsTab(onBrowseBack: (() -> Void)? = nil) -> some View {
        MeetingsView(
            service: indexService,
            extrasStore: extrasStore,
            openNote: { noteId, line in
                notesModel.openNote(noteId, jumpToLine: line)
                selectedTab = "notes"
            },
            onBrowseBack: onBrowseBack
        )
    }

    private var calendarTab: some View {
        CalendarView(openDailyNote: { date in
            notesModel.openDailyNote(for: date)
            selectedTab = "notes"
        })
    }

    private func tagsTab(onBrowseBack: (() -> Void)? = nil) -> some View {
        TagsView(
            service: indexService,
            model: notesModel,
            openNote: { id in
                notesModel.openNote(id, jumpToLine: nil)
                selectedTab = "notes"
            },
            onBrowseBack: onBrowseBack,
            extrasStore: extrasStore
        )
    }

    private var notesTab: some View {
        NotesView(indexService: indexService, model: notesModel, commands: commands)
    }

    private var todoTab: some View {
        TodoView(
            service: indexService,
            extrasStore: extrasStore,
            quickAddSignal: quickAddSignal,
            undoCenter: undoCenter,
            commands: commands,
            openTaskRequest: openTaskRequest
        ) { noteId, line in
            notesModel.openNote(noteId, jumpToLine: line)
            selectedTab = "notes"
        }
    }

    private func projectsTab(onBrowseBack: (() -> Void)? = nil) -> some View {
        ProjectsView(
            service: indexService,
            extrasStore: extrasStore,
            newProjectSignal: newProjectSignal,
            onBrowseBack: onBrowseBack
        )
    }

    #if os(iOS)
        /// Re-tapping Browse while inside a destination pops back to the list.
        private var tabSelection: Binding<String> {
            Binding(
                get: { selectedTab },
                set: { newValue in
                    if newValue == "browse", selectedTab == "browse" {
                        browseDestination = nil
                    }
                    if newValue == "today", selectedTab == "today" {
                        todayResetSignal += 1
                    }
                    selectedTab = newValue
                }
            )
        }

        private func openBrowse(_ destination: BrowseDestination) {
            browseDestination = destination
            selectedTab = "browse"
        }

        private func browseBack() {
            browseDestination = nil
        }

        private var todayTab: some View {
            TodayView(
                service: indexService,
                extrasStore: extrasStore,
                notesModel: notesModel,
                resetSignal: todayResetSignal,
                openNote: { id, line in
                    notesModel.openNote(id, jumpToLine: line)
                    selectedTab = "notes"
                },
                openDailyNote: { date in
                    notesModel.openDailyNote(for: date)
                    selectedTab = "notes"
                }
            )
        }

        @ViewBuilder private var browseTab: some View {
            switch browseDestination {
            case nil, .calendar:
                // One branch, so BrowseView keeps its identity while Calendar is pushed.
                BrowseView(
                    destination: $browseDestination,
                    model: notesModel,
                    indexService: indexService,
                    onQuickAdd: { show("todo") { quickAddSignal += 1 } },
                    onDailyNote: {
                        notesModel.openDailyNote()
                        selectedTab = "notes"
                    },
                    openDailyNote: { date in
                        notesModel.openDailyNote(for: date)
                        selectedTab = "notes"
                    }
                )
            case .projects: projectsTab(onBrowseBack: browseBack)
            case .meetings: meetingsTab(onBrowseBack: browseBack)
            case .tags: tagsTab(onBrowseBack: browseBack)
            }
        }

        private var searchTab: some View {
            SearchView(
                provider: KeywordNoteSearch(service: indexService),
                related: SemanticNoteSearch(service: indexService),
                relatedCoverage: { indexService.semanticCoverage() },
                notes: notesModel.notes,
                recents: notesModel.recents
            ) { id in
                notesModel.openNote(id, jumpToLine: nil)
                selectedTab = "notes"
            }
        }
    #endif

    #if DEBUG
        private var vaultTab: some View {
            NavigationSplitView {
                List {
                    Label("Container Browser", systemImage: "externaldrive")
                }
                .navigationSplitViewColumnWidth(min: 180, ideal: 220, max: 300)
                .navigationTitle("Vault")
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button("Rescan", systemImage: "arrow.clockwise") {
                            Task { await indexService.rescan() }
                        }
                        .help("Re-scan the vault and rebuild the index")
                        #if os(macOS)
                            Button("Reveal in Finder", systemImage: "folder") {
                                if let root = indexService.vaultRootURL {
                                    NSWorkspace.shared.open(root)
                                }
                            }
                            .help("Open the vault folder in Finder")
                        #endif
                    }
                }
            } detail: {
                NavigationStack {
                    VaultDebugView()
                        .navigationTitle("Vault")
                }
            }
        }
    #endif

    #if os(macOS)
        private var topTabBar: some View {
            HStack(spacing: 6) {
                ForEach(visibleTabs, id: \.id) { tab in
                    Button {
                        selectedTab = tab.id
                    } label: {
                        Label(tab.title, systemImage: tab.icon)
                            .font(.callout.weight(selectedTab == tab.id ? .semibold : .regular))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(
                                selectedTab == tab.id
                                    ? AnyShapeStyle(.selection) : AnyShapeStyle(.clear),
                                in: Capsule()
                            )
                            // The whole capsule is the click target — without
                            // this, the icon-text gap and padding are dead
                            // zones (only rendered pixels hit-test).
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab.title)
                    .accessibilityAddTraits(selectedTab == tab.id ? .isSelected : [])
                    .help("Switch to \(tab.title)")
                }
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.bar)
        }

        /// Obsidian-style quick-action strip.
        private var ribbon: some View {
            VStack(spacing: 16) {
                ribbonButton("square.and.pencil", "New Note", help: "New note") {
                    notesModel.createNote()
                    selectedTab = "notes"
                }
                ribbonButton("calendar", "Today's Daily Note", help: "Today's daily note") {
                    notesModel.openDailyNote()
                    selectedTab = "notes"
                }
                ribbonButton("plus.circle", "New Task", help: "New task (Quick Add)") {
                    selectedTab = "todo"
                    quickAddSignal += 1
                }
                ribbonButton("calendar.day.timeline.left", "New Project", help: "New project") {
                    selectedTab = "projects"
                    newProjectSignal += 1
                }
                ribbonButton("command", "Command Palette", help: "Command palette (⌘K)") {
                    showingPalette = true
                }
                Spacer()
            }
            .padding(.top, 14)
            .frame(width: 40)
            .background(.bar)
        }

        private func ribbonButton(
            _ icon: String, _ title: String, help: String, action: @escaping () -> Void
        ) -> some View {
            IconButton(title, systemImage: icon, help: help, size: .large, action: action)
        }
    #endif
}

extension AppShell {
    private var lockScreen: some View {
        ZStack {
            DS.Colors.surfaceHeader.ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "lock.fill")
                    .font(.largeTitle)
                    .imageScale(.large)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("Notetaker is locked")
                    .font(.title3.weight(.medium))
                    .accessibilityAddTraits(.isHeader)
                Button("Unlock") {
                    Task { await unlock() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .accessibilityAddTraits(.isModal)
        .task { await unlock() }
    }

    /// Locks the shell: the palette closes, and on the Mac the Task and
    /// Settings windows (which the lock screen does not cover) close too.
    private func lock() {
        showingPalette = false
        #if os(macOS)
            AuxiliaryWindowCloser.closeAll()
        #endif
        locked = true
    }

    private func unlock() async {
        guard await BiometricUnlock.authenticate(reason: "Unlock Notetaker") else { return }
        lastUnlocked = Date()
        locked = false
        deliverPendingDeepLinkAfterMount() // spec ux-phase3/04
    }

    /// A link that arrived while locked is routed once the shell has mounted (same 120 ms as `show`,
    /// for the same reason). The Task is unstructured on purpose: `unlock()` can be running inside
    /// `lockScreen`'s own `.task`, which is cancelled the moment the lock screen leaves the tree, and
    /// a cancelled `Task.sleep` returns at once.
    private func deliverPendingDeepLinkAfterMount() {
        guard let link = pendingDeepLink else { return }
        pendingDeepLink = nil
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            route(link)
        }
    }
}

#Preview {
    AppShell(
        indexService: VaultIndexService(),
        notesModel: NotesModel(),
        extrasStore: TaskExtrasStore(),
        commands: ShellCommandBus(),
        undoCenter: UndoCenter()
    )
}
