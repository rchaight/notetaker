#if os(iOS)
    import DesignKit
    import SwiftUI

    enum BrowseDestination: Hashable { case projects, meetings, tags, calendar }

    /// The Browse tab: everything that used to be a tab of its own (Projects, Meetings, Tags,
    /// Calendar) plus the places that have no tab (Quick Add, daily note, Trash, Settings).
    /// Calendar is pushed on this view's stack; Projects, Meetings and Tags are
    /// `NavigationSplitView`s, so `AppShell` swaps them in place (`browseBackButton`).
    struct BrowseView: View {
        @Binding var destination: BrowseDestination?
        let model: NotesModel
        let indexService: VaultIndexService
        var onQuickAdd: () -> Void
        var onDailyNote: () -> Void
        var openDailyNote: (Date) -> Void
        @State private var showingTrash = false
        @State private var showingSettings = false

        private var calendarShown: Binding<Bool> {
            Binding(
                get: { destination == .calendar },
                set: {
                    if !$0 {
                        destination = nil
                    }
                }
            )
        }

        var body: some View {
            NavigationStack {
                List {
                    Section("Browse") {
                        destinationRow("Projects", systemImage: "calendar.day.timeline.left", .projects)
                        destinationRow("Meetings", systemImage: "person.3", .meetings)
                        destinationRow("Tags", systemImage: "number", .tags)
                        destinationRow("Calendar", systemImage: "calendar", .calendar)
                    }
                    Section("Actions") {
                        actionRow("New Task…", systemImage: "plus.circle", action: onQuickAdd)
                        actionRow("Today's Daily Note", systemImage: "calendar", action: onDailyNote)
                        actionRow("Trash…", systemImage: "trash") { showingTrash = true }
                    }
                    Section("App") {
                        actionRow("Settings…", systemImage: "gearshape") { showingSettings = true }
                    }
                }
                .navigationTitle("Browse")
                .settingsButton()
                .navigationDestination(isPresented: calendarShown) {
                    CalendarView(openDailyNote: openDailyNote, embedded: true)
                }
            }
            .sheet(isPresented: $showingTrash) {
                TrashSheet(model: model, indexService: indexService)
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
            }
        }

        private func destinationRow(
            _ title: String,
            systemImage: String,
            _ target: BrowseDestination
        ) -> some View {
            Button { destination = target } label: {
                HStack {
                    Label(title, systemImage: systemImage)
                        .font(DS.Typography.rowTitle)
                    Spacer(minLength: DS.Spacing.s)
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
        }

        private func actionRow(
            _ title: String,
            systemImage: String,
            action: @escaping () -> Void
        ) -> some View {
            Button(action: action) {
                Label(title, systemImage: systemImage)
                    .font(DS.Typography.rowTitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
        }
    }
#endif
