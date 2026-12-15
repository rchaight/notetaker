import AIKit
import ConversionKit
import EditorKit
import ProofKit
import SecurityKit
import SwiftUI
#if os(macOS)
    import AppKit
#endif

/// Settings, organized into panes (M9.5 buildout): every persistent knob
/// in the app is discoverable here, grouped by surface.
struct SettingsView: View {
    /// General / Notes
    @AppStorage("noteSortOrder") private var noteSortOrder = "name"
    #if os(iOS)
        @AppStorage(AppShell.launchTabKey) private var launchTab = "today"
        @AppStorage(Haptics.enabledKey) private var hapticsEnabled = true
    #endif
    // Calendar
    @AppStorage("dailyNoteTemplate") private var dailyTemplate = NotesModel.defaultDailyTemplate
    @State private var calendarAccess = CalendarService.accessState()
    @State private var calendarList: [(id: String, title: String, account: String)] = []
    @State private var excludedIds: Set<String> = []
    #if os(macOS)
        @AppStorage(MeetingNotesLinker.enabledKey) private var linkMeetingNotes = true
        @AppStorage("calendarShareWithMCP") private var calendarShareWithMCP = false
        @State private var lastSnapshot: Date?
    #endif
    // Editor — per-mode font design + size (spec 04); Live keeps the
    // legacy keys, Source/Reading get their own via EditorFontPreferences.
    @AppStorage(EditorFontPreferences.keys(for: .live).design) private var liveFontDesign = EditorFontPreferences
        .defaultDesign
    @AppStorage(EditorFontPreferences.keys(for: .live).size) private var liveFontSize = Double(EditorFontPreferences
        .defaultSize)
    @AppStorage(EditorFontPreferences.keys(for: .source).design) private var sourceFontDesign = EditorFontPreferences
        .defaultDesign
    @AppStorage(EditorFontPreferences.keys(for: .source).size) private var sourceFontSize = Double(EditorFontPreferences
        .defaultSize)
    @AppStorage(EditorFontPreferences.keys(for: .reading).design) private var readingFontDesign = EditorFontPreferences
        .defaultDesign
    @AppStorage(EditorFontPreferences.keys(for: .reading).size) private var readingFontSize =
        Double(EditorFontPreferences.defaultSize)
    @AppStorage("findHighlightColor") private var findHighlightColor = "yellow"
    @AppStorage("editorFocusMode") private var focusMode = false
    @AppStorage("editorMode") private var editorMode = EditorMode.live
    @AppStorage("headingScale") private var headingScalePercent = 100.0
    // Proofing (spec 01): system spell/grammar checking, token-aware.
    // Autocorrect is off by user decision — see the section's caption.
    @AppStorage("proofSpelling") private var proofSpelling = true
    @AppStorage("proofGrammar") private var proofGrammar = true
    @AppStorage("proofAutocorrect") private var proofAutocorrect = false
    // To-Do
    @AppStorage("todoDensity") private var todoDensity = "comfortable"
    @AppStorage("showStreaks") private var showStreaks = false
    // Security
    @AppStorage("appLockEnabled") private var appLockEnabled = false
    @AppStorage("appLockGrace") private var appLockGrace = 60.0
    @State private var appLockAuthPending = false
    // Vault
    @AppStorage(VaultRegistry.activeKey) private var activeVault = VaultRegistry.iCloudId
    @State private var showingVaultChooser = false
    // Conversion + AI
    @AppStorage("doclingServeURL") private var doclingServeURL = ""
    @State private var probeResult: String?
    @AppStorage("fileParserEngineDir") private var engineDirOverride = ""
    @AppStorage("fileParserOCR") private var engineOCR = true
    @AppStorage("fileParserTables") private var engineTables = true
    /// Keychain-backed (ThisDeviceOnly): endpoint config is homelab
    /// topology — it shouldn't sync or sit in plaintext defaults.
    @State private var ollamaURL = KeychainStore.migrateFromDefaults(
        key: "ollamaURL", account: "ollamaURL"
    )
    @AppStorage("ollamaModel") private var ollamaModel = ""
    @AppStorage("aiPreferOllama") private var aiPreferOllama = true
    @State private var ollamaModels: [String] = []
    @State private var ollamaProbe: String?
    /// LanguageTool (proofing) — same Keychain policy as `ollamaURL`.
    @State private var languageToolURL = KeychainStore.migrateFromDefaults(
        key: "languageToolURL", account: "languageToolURL"
    )
    @AppStorage("languageToolLanguage") private var languageToolLanguage = "auto"
    @State private var languageToolLanguages: [LanguageToolProvider.Language] = []
    @State private var languageToolProbe: String?
    // Claude / MCP integration. Key is shared with VaultIndexService, which
    // owns the actual _index.md / CLAUDE.md generation (M9.8 spec 01).
    @AppStorage("claudeIndexFiles") private var claudeIndexFiles = true
    #if os(macOS)
        @State private var mcpCopyFeedback: String?
    #endif

    #if os(iOS)
        @Environment(\.dismiss) private var dismiss
        private static let systemSettingsName = "Settings"
        private static let accountsPath = "Calendar › Accounts"
    #else
        private static let systemSettingsName = "System Settings"
        private static let accountsPath = "Internet Accounts"
    #endif

    var body: some View {
        #if os(macOS)
            TabView {
                Tab("General", systemImage: "gearshape") {
                    generalPane
                }
                Tab("Editor", systemImage: "square.and.pencil") {
                    editorPane
                }
                Tab("To-Do", systemImage: "checklist") {
                    todoPane
                }
                Tab("Security", systemImage: "lock") {
                    securityPane
                }
                Tab("Vault", systemImage: "externaldrive") {
                    vaultPane
                }
                Tab("Calendar", systemImage: "calendar") {
                    calendarPane
                }
                Tab("Remote", systemImage: "antenna.radiowaves.left.and.right") {
                    RemoteSettingsPane()
                }
                Tab("AI & Import", systemImage: "sparkles") {
                    aiPane
                }
                #if DEBUG
                    Tab("Debug", systemImage: "wrench.and.screwdriver") {
                        VaultDebugView()
                    }
                #endif
            }
            .frame(minWidth: 560, minHeight: 440)
        #else
            // iPhone: seven tabs don't fit a bottom bar, so the panes become a list.
            NavigationStack {
                List {
                    paneLink("General", "gearshape") { generalPane }
                    paneLink("Editor", "square.and.pencil") { editorPane }
                    paneLink("To-Do", "checklist") { todoPane }
                    paneLink("Security", "lock") { securityPane }
                    paneLink("Vault", "externaldrive") { vaultPane }
                    paneLink("Calendar", "calendar") { calendarPane }
                    paneLink("AI & Import", "sparkles") { aiPane }
                    #if DEBUG
                        paneLink("Debug", "wrench.and.screwdriver") { VaultDebugView() }
                    #endif
                }
                .navigationTitle("Settings")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
            }
        #endif
    }

    #if os(iOS)
        private func paneLink(
            _ title: String, _ icon: String, @ViewBuilder pane: () -> some View
        ) -> some View {
            NavigationLink {
                pane()
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                Label(title, systemImage: icon)
            }
        }
    #endif

    // MARK: - Panes

    private var calendarPane: some View {
        Form {
            Section("Connection") {
                switch calendarAccess {
                case .granted:
                    Label(
                        "Connected — meetings populate new daily notes and the Calendar tab",
                        systemImage: "checkmark.circle"
                    )
                    .foregroundStyle(.green)
                case .denied:
                    Label("Access denied", systemImage: "xmark.circle")
                        .foregroundStyle(.red)
                    Text("Enable in \(Self.systemSettingsName) › Privacy & Security › Calendars.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .notRequested:
                    Button("Connect Calendars…") {
                        Task {
                            _ = await CalendarService.requestAccess()
                            calendarAccess = CalendarService.accessState()
                            calendarList = CalendarService.availableCalendars()
                        }
                    }
                }
                Text(
                    "Works with Apple, Google, and Outlook calendars — any account added to the system Calendar app (\(Self.systemSettingsName) › \(Self.accountsPath)). Events are read on-device only."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            if calendarAccess == .granted {
                Section("Included calendars") {
                    if calendarList.isEmpty {
                        Text("No calendars found.").foregroundStyle(.secondary)
                    }
                    ForEach(calendarList, id: \.id) { entry in
                        Toggle(
                            "\(entry.title) — \(entry.account)",
                            isOn: Binding(
                                get: { !excludedIds.contains(entry.id) },
                                set: { include in
                                    CalendarService.setExcluded(entry.id, excluded: !include)
                                    excludedIds = CalendarService.excludedCalendarIds()
                                }
                            )
                        )
                    }
                }
            }
            #if os(macOS)
                Section("Claude / MCP") {
                    Toggle(
                        "Share upcoming events with the MCP server",
                        isOn: $calendarShareWithMCP
                    )
                    .disabled(calendarAccess != .granted)
                    if calendarAccess != .granted {
                        Text("Connect your calendars above to enable sharing.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if calendarShareWithMCP {
                        Text(
                            "Notetaker keeps a local snapshot of the next four weeks — title, time, calendar, location, status, organizer and attendee names — at \(CalendarSnapshotPublisher.snapshotURL?.path ?? "the Index folder") for the read-only notetaker-mcp server. Event notes, links and email addresses are never included. Turn this off to delete the snapshot."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    } else {
                        Text("Off — Claude cannot see your calendar.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    LabeledContent("Last snapshot") {
                        Text(lastSnapshot.map { $0.formatted(date: .abbreviated, time: .standard) } ?? "none")
                            .foregroundStyle(.secondary)
                    }
                }
                Section("Meeting notes") {
                    Toggle("Link meeting notes into the daily note", isOn: $linkMeetingNotes)
                    Text(
                        "When Audio Transcribe saves meeting notes (type: meeting-notes) from the last \(MeetingNotesLinker.lookbackDays) days, a link, the summary and the open action-item count go under that meeting's heading in the day's daily note. Its pre-meeting brief (type: meeting-brief) gets a one-line Brief: link under the same heading, for meetings from today up to \(MeetingNotesLinker.lookbackDays) days ahead; the brief's contents are never copied. Tasks stay in the notes file. A daily note that doesn't exist yet is never created; it's filled in once you open that day. A private (remote: false) note gets the link but not its summary. Each link is added once, but if you delete one it comes back while the note is under \(MeetingNotesLinker.lookbackDays) days old (a brief, until its day has passed); turn this off to stop that."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
            #endif
            Section("Daily note template") {
                TextEditor(text: $dailyTemplate)
                    .font(.body.monospaced())
                    .frame(minHeight: 140)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
                HStack {
                    Text(
                        "Placeholders: {{date}} {{weekday}} {{time}} {{meetings}} {{weektodos}} {{continuous}} {{horizon}}"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset to Default") {
                        dailyTemplate = NotesModel.defaultDailyTemplate
                    }
                    .disabled(dailyTemplate == NotesModel.defaultDailyTemplate)
                }
                Text(
                    "Each meeting renders as a top-level # heading with blank lines after it — room for notes under every event."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            calendarAccess = CalendarService.accessState()
            calendarList = CalendarService.availableCalendars()
            excludedIds = CalendarService.excludedCalendarIds()
            refreshSnapshotDate()
        }
        #if os(macOS)
        .onChange(of: calendarShareWithMCP) {
            if !calendarShareWithMCP {
                CalendarSnapshotPublisher.deleteIfPresent()
            }
            Task {
                try? await Task.sleep(for: .seconds(1))
                refreshSnapshotDate()
            }
        }
        #endif
    }

    #if os(macOS)
        private func refreshSnapshotDate() {
            guard let url = CalendarSnapshotPublisher.snapshotURL else { return }
            lastSnapshot = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        }
    #else
        private func refreshSnapshotDate() {}
    #endif

    /// "1.0 (322) · Dec 15, 2026": the marketing version and build number
    /// from the bundle (`project.yml`; `scripts/install-ios.sh` stamps the
    /// git commit count as the build), then the date this copy was built,
    /// read from the executable. Never hard-coded, so it cannot go stale.
    private static var versionDescription: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        var text = "\(version) (\(build))"
        if let path = Bundle.main.executableURL?.path,
           let built = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date {
            text += " · " + built.formatted(date: .abbreviated, time: .omitted)
        }
        return text
    }

    private var generalPane: some View {
        Form {
            Section("About") {
                LabeledContent("Version", value: Self.versionDescription)
            }
            #if os(iOS)
                Section {
                    Picker("Open on", selection: Binding(
                        get: { AppShell.launchTabs.contains(launchTab) ? launchTab : "today" },
                        set: { launchTab = $0 }
                    )) {
                        Text("Notes").tag("notes")
                        Text("Tasks").tag("todo")
                        Text("Today").tag("today")
                        Text("Browse").tag("browse")
                    }
                } header: {
                    Text("Launch")
                } footer: {
                    Text(
                        "The tab Notetaker shows when it starts. Opening the app from a widget or a link goes straight to that item instead."
                    )
                }
                Section {
                    Toggle("Haptic feedback", isOn: $hapticsEnabled)
                } header: {
                    Text("Feedback")
                } footer: {
                    Text("Also follows iOS Settings › Sounds & Haptics › System Haptics.")
                }
            #endif
            Section("Notes list") {
                Picker("Sort notes by", selection: $noteSortOrder) {
                    Text("Name").tag("name")
                    Text("Recently modified").tag("modified")
                }
            }
            #if os(macOS)
                Section("Shortcuts") {
                    shortcutRow("⌘K", "Command palette")
                    shortcutRow("⌘N", "New note")
                    shortcutRow("⇧⌘N", "Quick Add task")
                    shortcutRow("⇧⌘D", "Today's daily note")
                    shortcutRow("⌘F", "Find in note")
                    shortcutRow("⌘/", "Toggle markdown source")
                    shortcutRow("⌘I", "Italic")
                    shortcutRow("⌘↩", "Complete selected to-do")
                    shortcutRow("⌘T  ⌥⌘T", "Due today / tomorrow")
                    shortcutRow("⌘O", "Open to-do details")
                    shortcutRow("⌫", "Delete selected to-do")
                    shortcutRow("⌃⌥⌘N", "Quick capture from anywhere")
                }
            #endif
        }
        .formStyle(.grouped)
    }

    #if os(macOS)
        private func shortcutRow(_ keys: String, _ what: String) -> some View {
            LabeledContent(what) {
                Text(keys)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
            }
        }
    #endif

    private var editorPane: some View {
        Form {
            Section("Fonts") {
                fontRow(
                    "Source", design: $sourceFontDesign, size: $sourceFontSize,
                    resetDesign: EditorFontPreferences.resetDesign(for: .source)
                )
                fontRow(
                    "Live Preview", design: $liveFontDesign, size: $liveFontSize,
                    resetDesign: EditorFontPreferences.resetDesign(for: .live)
                )
                fontRow(
                    "Reading", design: $readingFontDesign, size: $readingFontSize,
                    resetDesign: EditorFontPreferences.resetDesign(for: .reading)
                )
                HStack {
                    Stepper(
                        "Heading size: \(Int(headingScalePercent))%",
                        value: $headingScalePercent, in: 0 ... 120, step: 10
                    )
                    Button("Reset") { headingScalePercent = 100 }
                        .disabled(headingScalePercent == 100)
                }
                Text(
                    "Applies to body text. Heading size scales the headings in every mode — lower it to shrink them (0% = same as body). Code blocks stay monospaced. ⌘= and ⌘− resize the mode you're in; ⌘0 resets it."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                #if os(iOS)
                    Text(
                        "Sizes are for the standard text size. They grow and shrink with the system setting in Settings › Display & Brightness › Text Size (or Accessibility › Larger Text)."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                #endif
            }
            Section("View mode") {
                Picker("Default mode for notes", selection: $editorMode) {
                    ForEach(EditorMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Text(
                    "⌘E cycles Source → Live Preview → Reading. ⌘/ flips between Source and Live Preview — all shortcuts are in the menu bar."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Section("Proofing") {
                Toggle("Check spelling while typing", isOn: $proofSpelling)
                #if os(macOS)
                    // macOS only: UIKit has no grammar checking.
                    Toggle("Check grammar", isOn: $proofGrammar)
                        .disabled(!proofSpelling)
                #endif
                Toggle("Correct spelling automatically", isOn: $proofAutocorrect)
                Text(
                    "Off keeps #tags, @handles and identifiers exactly as typed; misspellings get an underline and right-click suggestions instead. Markdown syntax, code, links and task tokens are never checked."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Section("Behavior") {
                Toggle("Focus mode (dim other paragraphs)", isOn: $focusMode)
                Picker("Find highlight (⌘F)", selection: $findHighlightColor) {
                    Text("Yellow").tag("yellow")
                    Text("Orange").tag("orange")
                    Text("Pink").tag("pink")
                    Text("Green").tag("green")
                    Text("Blue").tag("blue")
                }
            }
        }
        .formStyle(.grouped)
    }

    /// Turning App Lock on is free; turning it off asks for the same
    /// authentication as unlocking. On the Mac, Settings opens with ⌘, even
    /// while the vault window is locked, and switching App Lock off there
    /// would open the vault on the next launch or vault switch. If this
    /// device cannot authenticate at all, off is allowed (otherwise the app
    /// could never be unlocked or the lock removed).
    private var appLockToggle: Binding<Bool> {
        Binding(
            get: { appLockEnabled },
            set: { newValue in
                guard !newValue else {
                    appLockEnabled = true
                    return
                }
                guard BiometricUnlock.isAvailable() else {
                    appLockEnabled = false
                    return
                }
                // One prompt at a time; the flag change also redraws the
                // switch, so a cancelled prompt shows it on again.
                guard !appLockAuthPending else { return }
                appLockAuthPending = true
                Task {
                    if await BiometricUnlock.authenticate(reason: "Turn off App Lock") {
                        appLockEnabled = false
                    }
                    appLockAuthPending = false
                }
            }
        )
    }

    /// One row of the Fonts section: a design picker, a size stepper, and a
    /// reset that restores `resetDesign` (Monospaced for Source, System for
    /// Live/Reading — the same defaults `migrateIfNeeded` seeds) + the
    /// shared default size.
    private func fontRow(
        _ label: String, design: Binding<String>, size: Binding<Double>, resetDesign: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker("\(label) font", selection: design) {
                Text("System").tag("system")
                Text("Serif").tag("serif")
                Text("Rounded").tag("rounded")
                Text("Monospaced").tag("mono")
            }
            HStack {
                Stepper(
                    "Size: \(Int(size.wrappedValue)) pt",
                    value: size,
                    // A converted size below minSize stays reachable: + steps up from it, and
                    // − never jumps it up to minSize.
                    in: min(Double(EditorFontPreferences.minSize), size.wrappedValue)
                        ... Double(EditorFontPreferences.maxSize),
                    step: 1
                )
                Button("Reset") {
                    design.wrappedValue = resetDesign
                    size.wrappedValue = Double(EditorFontPreferences.defaultSize)
                }
                .disabled(
                    design.wrappedValue == resetDesign
                        && size.wrappedValue == Double(EditorFontPreferences.defaultSize)
                )
            }
        }
    }

    private var todoPane: some View {
        Form {
            Section("Appearance") {
                Picker("Row density", selection: $todoDensity) {
                    Text("Compact").tag("compact")
                    Text("Comfortable").tag("comfortable")
                    Text("Relaxed").tag("relaxed")
                }
                Toggle("Show streak chip", isOn: $showStreaks)
            }
            Section("How tasks work") {
                Text(
                    "Every to-do is a markdown line in a note: - [ ] text >due !p1 #label @person &every 7 days. Completing writes ✅date into the line; descriptions and links sync via your private iCloud database."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var securityPane: some View {
        Form {
            Section("App lock") {
                Toggle("Require unlock (Touch ID / password)", isOn: appLockToggle)
                if appLockEnabled {
                    Picker("Require again after", selection: $appLockGrace) {
                        Text("Immediately").tag(0.0)
                        Text("1 minute").tag(60.0)
                        Text("5 minutes").tag(300.0)
                        Text("1 hour").tag(3600.0)
                    }
                    Text("Locks on launch and when returning to the app outside the grace window.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Section("iCloud encryption") {
                // ADP status has no public query API — nudge only.
                Text(
                    "Your vault syncs through iCloud Drive. For end-to-end encryption of iCloud data, enable Advanced Data Protection in System Settings › Apple Account › iCloud. Individually locked notes are end-to-end encrypted by Notetaker regardless."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Section("Locked notes") {
                Text(
                    "Lock any note from the editor toolbar. Contents encrypt with your passphrase (PBKDF2 + AES-GCM); only ciphertext ever syncs. There is no recovery for a forgotten passphrase."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                Text("Locked notes are never included in the remote copy (Settings › Remote).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    #if os(iOS)
        /// iOS stays on the iCloud vault (VaultRegistry's folder vaults are macOS-only UI).
        private var vaultPane: some View {
            Form {
                Section("Vault location") {
                    LabeledContent("Active vault", value: "iCloud Drive › Notetaker")
                    Text("Folder vaults are chosen on the Mac. This device always uses the iCloud vault.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
    #else
        private var vaultPane: some View {
            macVaultPane
        }
    #endif

    #if os(macOS)
        private var macVaultPane: some View {
            Form {
                Section("Vault location") {
                    LabeledContent(
                        "Active vault",
                        value: VaultRegistry.activeCustomRoot()?.path
                            ?? "iCloud Drive › Notetaker"
                    )
                    HStack {
                        Button("Use iCloud Vault") {
                            activeVault = VaultRegistry.iCloudId
                        }
                        .disabled(activeVault == VaultRegistry.iCloudId)
                        Button("Choose Folder…") {
                            showingVaultChooser = true
                        }
                        .fileImporter(
                            isPresented: $showingVaultChooser,
                            allowedContentTypes: [.folder]
                        ) { outcome in
                            guard case let .success(url) = outcome,
                                  let entry = VaultRegistry.add(url: url) else { return }
                            activeVault = entry.id
                        }
                    }
                    Text("Switching vaults reloads the app shell. Folder vaults don't sync via iCloud.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("Registered folder vaults") {
                    if VaultRegistry.entries.isEmpty {
                        Text("None — Choose Folder… above to add one (an Obsidian vault works).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(VaultRegistry.entries) { entry in
                            HStack {
                                Text(entry.name)
                                Spacer()
                                if activeVault == entry.id {
                                    Text("active").font(.caption).foregroundStyle(.secondary)
                                }
                                Button("Remove", role: .destructive) {
                                    VaultRegistry.remove(id: entry.id)
                                    if activeVault == entry.id {
                                        activeVault = VaultRegistry.iCloudId
                                    }
                                }
                                .controlSize(.small)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
    #endif

    /// Why a Test Connection failed, in words the user can act on. A flat
    /// "not reachable" hid an App Transport Security block behind what
    /// looked like a server problem (user report).
    static func probeFailure(_ error: Error) -> String {
        guard let urlError = error as? URLError else {
            return "✗ no service answered at that URL — check the port and that it is running"
        }
        switch urlError.code {
        case .appTransportSecurityRequiresSecureConnection:
            return "✗ blocked by macOS: plain http is only allowed to .ts.net, .local, or IP-address hosts — use https or one of those"
        case .timedOut:
            return "✗ timed out — is the server up, and are you on its network (Tailscale connected)?"
        case .cannotFindHost, .dnsLookupFailed:
            return "✗ host name not found — check the spelling and that Tailscale/VPN is connected"
        case .cannotConnectToHost:
            return "✗ host found, but nothing is listening on that port"
        case .notConnectedToInternet, .networkConnectionLost:
            return "✗ no network connection"
        default:
            return "✗ \(urlError.localizedDescription)"
        }
    }

    private var aiPane: some View {
        Form {
            Section("AI — Ollama (homelab)") {
                Text(
                    "AI runs on-device (Apple Intelligence) when available; Ollama is your own hardware. Every AI-generated block in a note is stamped with the provider that produced it. Nothing is sent to third-party clouds."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                TextField("Ollama server URL", text: $ollamaURL, prompt: Text("http://homelab:11434"))
                    .onChange(of: ollamaURL) {
                        KeychainStore.save(ollamaURL, account: "ollamaURL")
                    }
                    .autocorrectionDisabled()
                HStack {
                    Button("Test Connection") {
                        ollamaProbe = "testing…"
                        Task {
                            guard let url = ServerURL.normalize(ollamaURL) else {
                                ollamaProbe = "enter a URL like http://localhost:11434"
                                return
                            }
                            do {
                                let models = try await OllamaProvider(
                                    baseURL: url, model: "probe"
                                ).listModels()
                                ollamaModels = models
                                if ollamaModel.isEmpty, let first = models.first {
                                    ollamaModel = first
                                }
                                ollamaProbe = "✓ \(models.count) model(s) available"
                            } catch {
                                ollamaProbe = Self.probeFailure(error)
                            }
                        }
                    }
                    if let ollamaProbe {
                        Text(ollamaProbe)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Toggle("Prefer Ollama for summaries and action items", isOn: $aiPreferOllama)
                Text(
                    aiPreferOllama
                        ? "Your Ollama server runs first; Apple Intelligence takes over only if it can't be reached."
                        : "Apple Intelligence runs first; Ollama handles what exceeds it."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                if !ollamaModels.isEmpty {
                    Picker("Model", selection: $ollamaModel) {
                        ForEach(ollamaModels, id: \.self) { model in
                            Text(model).tag(model)
                        }
                    }
                } else if !ollamaModel.isEmpty {
                    LabeledContent("Model", value: ollamaModel)
                }
            }
            Section("LanguageTool") {
                Text(
                    "Self-hosted grammar checking. Run the erikvl87/languagetool container on your homelab; nothing leaves your network."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                TextField(
                    "LanguageTool server URL", text: $languageToolURL, prompt: Text("http://homelab:8010")
                )
                .onChange(of: languageToolURL) {
                    KeychainStore.save(languageToolURL, account: "languageToolURL")
                }
                .autocorrectionDisabled()
                HStack {
                    Button("Test Connection") {
                        languageToolProbe = "testing…"
                        Task {
                            guard let url = ServerURL.normalize(languageToolURL) else {
                                languageToolProbe = "enter a URL like http://localhost:8010"
                                return
                            }
                            do {
                                let languages = try await LanguageToolProvider(baseURL: url).listLanguages()
                                languageToolLanguages = languages
                                languageToolProbe = "✓ \(languages.count) language(s) available"
                            } catch {
                                languageToolProbe = Self.probeFailure(error)
                            }
                        }
                    }
                    if let languageToolProbe {
                        Text(languageToolProbe)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if !languageToolLanguages.isEmpty {
                    Picker("Preferred language", selection: $languageToolLanguage) {
                        Text("Auto").tag("auto")
                        ForEach(languageToolLanguages) { language in
                            Text(language.name).tag(language.id)
                        }
                    }
                }
            }
            Section("Document conversion") {
                #if os(macOS)
                    LabeledContent("Local engine") {
                        if let engine = PythonEngineConverter.resolveEngineDirectory() {
                            Text(engine.path.replacingOccurrences(
                                of: NSHomeDirectory(), with: "~"
                            ))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                        } else {
                            Text("not found — install File-Parser or set a folder below")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    TextField(
                        "Engine folder override",
                        text: $engineDirOverride,
                        prompt: Text("~/Library/Application Support/File-Parser/engine")
                    )
                    .autocorrectionDisabled()
                    Toggle("OCR scanned pages (Docling)", isOn: $engineOCR)
                    Toggle("Table-structure detection (Docling)", isOn: $engineTables)
                #endif
                TextField(
                    "Docling server URL", text: $doclingServeURL,
                    prompt: Text("http://homelab:5001")
                )
                .autocorrectionDisabled()
                HStack {
                    Button("Test Connection") {
                        probeResult = "testing…"
                        Task {
                            guard let url = ServerURL.normalize(doclingServeURL) else {
                                probeResult = "enter a URL like http://homelab:5001"
                                return
                            }
                            let reachable = await DoclingServeConverter(baseURL: url).isReachable()
                            probeResult = reachable
                                ? "✓ docling-serve reachable"
                                : "✗ not reachable — check the URL and that the container is running"
                        }
                    }
                    if let probeResult {
                        Text(probeResult)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section("Claude integration") {
                Toggle(
                    "Maintain _index.md tables of contents and a CLAUDE.md guide in the vault for AI assistants",
                    isOn: $claudeIndexFiles
                )
                if !claudeIndexFiles {
                    Text("Existing files are left in place but no longer updated.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                #if os(macOS)
                    mcpServerBlock
                #else
                    Text("The bundled MCP server is macOS-only; on iOS only the vault context files above apply.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                #endif
            }
        }
        .formStyle(.grouped)
    }

    #if os(macOS)
        /// Resolved path to the MCP server bundled as a sibling executable
        /// (`Contents/MacOS/notetaker-mcp`, embedded by spec 02's copy-files
        /// build phase — not a framework, so `Bundle.main` alone won't find it).
        private var mcpBinaryURL: URL {
            Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/notetaker-mcp")
        }

        private var mcpInstallCommand: String {
            "claude mcp add notetaker -- \"\(mcpBinaryURL.path)\""
        }

        @ViewBuilder
        private var mcpServerBlock: some View {
            let binaryExists = FileManager.default.fileExists(atPath: mcpBinaryURL.path)
            LabeledContent("Bundled server binary") {
                if binaryExists {
                    Text(mcpBinaryURL.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else {
                    Label("Not found in this build", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }
            if binaryExists {
                HStack {
                    Text(mcpInstallCommand)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer()
                    Button("Copy") {
                        let pasteboard = NSPasteboard.general
                        pasteboard.clearContents()
                        pasteboard.setString(mcpInstallCommand, forType: .string)
                        mcpCopyFeedback = "Copied to clipboard"
                    }
                    .controlSize(.small)
                }
                if let mcpCopyFeedback {
                    Text(mcpCopyFeedback)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Rebuild the app with the notetaker-mcp target embedded to enable this.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(
                "Using Claude Desktop instead of Claude Code? Add the path above as a new server in its MCP settings (Settings › Developer)."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            Text(
                "Read-only access to your vault; works even while Notetaker is closed. Locked notes are never exposed."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            Text("Calendar access for the MCP server is a separate toggle in Settings › Calendar.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    #endif
}

#if os(macOS)
    /// Settings › Remote (specs/remote-vault/04). All state lives in
    /// `RemoteReplicaService`; this view only edits the `remote*` defaults.
    private struct RemoteSettingsPane: View {
        @AppStorage(RemoteReplicaService.Key.enabled) private var enabled = false
        @AppStorage(RemoteReplicaService.Key.host) private var host = ""
        @AppStorage(RemoteReplicaService.Key.user) private var user = RemoteReplicaService.defaultUser
        @AppStorage(RemoteReplicaService.Key.rsyncPath) private var rsyncPath = RemoteReplicaService.defaultRsync
        @AppStorage(RemoteReplicaService.Key.includeCalendar) private var includeCalendar = true
        @AppStorage(RemoteReplicaService.Key.excludedFolders) private var excludedFolders = ""
        @AppStorage(RemoteReplicaService.Key.hostKeyTrusted) private var trusted = false
        @State private var service = RemoteReplicaService.shared
        @State private var confirmRegenerate = false
        @State private var copied = false

        private var trimmedHost: String {
            host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }

        private var hostValid: Bool {
            RemoteReplicaService.isValidHost(trimmedHost)
        }

        private var calendarGranted: Bool {
            CalendarService.accessState() == .granted
        }

        var body: some View {
            Form {
                accessSection
                containerSection
                keySection
                scopeSection
                statusSection
            }
            .formStyle(.grouped)
            .task { await service.prepare() }
        }

        private var accessSection: some View {
            Section("Remote access") {
                Toggle("Copy my notes to my container for claude.ai", isOn: $enabled)
                caption(
                    "Every unlocked note (full text) and, if enabled below, your calendar — title, time, location, status, organizer and attendee names — are copied to your own container over Tailscale for the read-only MCP server you connect to claude.ai. Never copied: locked notes, _index.md files, hidden files, non-markdown files, folders you exclude below, notes with remote: false in their frontmatter, event notes, links, or email addresses. Turning this off wipes the copy."
                )
                if let paused = service.pausedMessage {
                    Text(paused)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                if !service.pushedTargets.isEmpty {
                    caption(
                        "Containers that may hold a copy: \(service.pushedTargets.joined(separator: ", ")). Turning access off wipes all of them."
                    )
                }
                if !enabled, service.wipePending {
                    Button("Retry wipe") { service.retryWipe() }
                }
            }
        }

        private var containerSection: some View {
            Section("Container") {
                TextField("Tailscale address", text: $host, prompt: Text("100.x.y.z or name.ts.net"))
                    .autocorrectionDisabled()
                if !trimmedHost.isEmpty, !hostValid {
                    caption("Use the container's Tailscale address, never a LAN address.")
                } else {
                    caption(
                        "The container's Tailscale IPv4 (100.64.0.0/10), IPv6 (fd7a:115c:a1e0::/48) or *.ts.net name."
                    )
                }
                TextField("ssh user", text: $user)
                    .autocorrectionDisabled()
                if !RemoteReplicaService.isValidUser(user) {
                    caption("Not a valid user name.")
                }
                TextField("rsync path", text: $rsyncPath)
                    .autocorrectionDisabled()
                if !RemoteReplicaService.isUsableRsync(rsyncPath) {
                    caption("That path is not an executable.")
                } else {
                    caption(
                        "/usr/bin/rsync is openrsync. If the first push is refused, install Homebrew rsync and use /opt/homebrew/bin/rsync."
                    )
                }
                LabeledContent("Host key") {
                    Text(service.hostFingerprint ?? "not fetched")
                        .font(.callout.monospaced())
                        .textSelection(.enabled)
                        .foregroundStyle(trusted ? .primary : .secondary)
                }
                HStack {
                    Button("Fetch host key") { Task { await service.fetchHostKey() } }
                        .disabled(!hostValid)
                    Button("Trust this host") { service.trustHost() }
                        .disabled(service.hostFingerprint == nil || trusted)
                    if trusted {
                        Label("Trusted", systemImage: "checkmark.seal").foregroundStyle(.green)
                    }
                }
                if let message = service.hostKeyMessage {
                    caption(message)
                }
                caption(
                    "Compare the fingerprint with ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub inside the container before trusting it."
                )
            }
        }

        private var keySection: some View {
            Section("This Mac's key") {
                Text(service.publicKey.isEmpty ? "No key yet" : service.publicKey)
                    .font(.caption.monospaced())
                    .textSelection(.enabled)
                HStack {
                    Button(copied ? "Copied" : "Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(service.publicKey, forType: .string)
                        copied = true
                    }
                    .disabled(service.publicKey.isEmpty)
                    Button("Regenerate key", role: .destructive) { confirmRegenerate = true }
                }
                caption(
                    "Paste this into the container's authorized_keys as described in the runbook (restricted to upload-only)."
                )
            }
            .confirmationDialog(
                "Generate a new key?", isPresented: $confirmRegenerate, titleVisibility: .visible
            ) {
                Button("Regenerate", role: .destructive) { Task { await service.regenerateKey() } }
            } message: {
                Text("Nothing on the container changes. You must repeat the authorized_keys step with the new key.")
            }
        }

        private var scopeSection: some View {
            Section("Scope") {
                Toggle("Include calendar", isOn: $includeCalendar)
                    .disabled(!calendarGranted)
                if !calendarGranted {
                    caption("Calendar access is not granted (Settings › Calendar).")
                } else {
                    caption(
                        "Writes the next 60 days (and the last 7). Calendars you excluded in Settings › Calendar stay excluded."
                    )
                }
                Text("Excluded folders")
                TextEditor(text: $excludedFolders)
                    .font(.body.monospaced())
                    .frame(minHeight: 70)
                caption("One vault-relative folder per line, for example: Work Notes/Personnel")
            }
        }

        private var statusSection: some View {
            Section("Status") {
                if let last = service.lastPush {
                    LabeledContent("Last export") {
                        Text(last.exportedAt.map { $0.formatted(date: .abbreviated, time: .standard) } ?? "never")
                    }
                    LabeledContent("Notes exported", value: "\(last.notes)")
                    LabeledContent("Locked, excluded", value: "\(last.lockedExcluded)")
                    LabeledContent("Index files, excluded", value: "\(last.indexExcluded)")
                    LabeledContent("Other, excluded", value: "\(last.otherExcluded)")
                    LabeledContent("Not downloaded", value: "\(last.notDownloaded)")
                    LabeledContent("Calendar", value: last.calendarIncluded ? "included" : "not included")
                    LabeledContent("Last push") {
                        Text(
                            "\(last.at.formatted(date: .abbreviated, time: .standard)) — \(last.pushed ? (last.ok ? "ok" : "failed") : "not pushed")"
                        )
                    }
                    Text(last.message)
                        .font(.caption)
                        .foregroundStyle(last.ok ? Color.secondary : Color.orange)
                        .textSelection(.enabled)
                } else {
                    caption("No export has run yet.")
                }
                HStack {
                    Button("Push now") { service.pushNow() }
                        .disabled(!enabled || service.busy)
                    Button("Verify export") { Task { await service.verifyExport() } }
                    Button("Reveal staging folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([RemoteReplicaService.baseDirectory])
                    }
                }
                if let message = service.verifyMessage {
                    caption(message)
                }
            }
        }

        private func caption(_ text: String) -> some View {
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
#endif

#Preview {
    SettingsView()
}
