#if os(iOS)
    import DesignKit
    import IndexKit
    import SwiftUI
    import VaultKit

    /// The iPhone Search tab. It reads results only through `NoteSearchProviding`.
    /// Track S (hybrid ranking) swaps the two providers for one hybrid provider passed as `provider:`
    /// with `related: nil` in `AppShell.searchTab`; nothing in this file changes.
    struct SearchView: View {
        let provider: any NoteSearchProviding
        var related: (any NoteSearchProviding)?
        var relatedCoverage: () -> (embedded: Int, total: Int) = { (0, 0) }
        let notes: [VaultItem]
        let recents: [String]
        var openNote: (String) -> Void

        @State private var query = ""
        @State private var hits: [NoteSearchHit] = []
        @State private var relatedHits: [NoteSearchHit] = []
        @State private var relatedLoading = false
        @State private var didFinishKeyword = false
        @State private var coverage: (embedded: Int, total: Int) = (0, 0)
        @AppStorage("search.includeRelated") private var includeRelated = true
        /// JSON-encoded `[String]`, same key and shape as the Notes sidebar's saved searches.
        @AppStorage("savedNoteSearches") private var savedSearchesData = "[]"
        @Environment(\.dynamicTypeSize) private var typeSize

        var body: some View {
            NavigationStack {
                List {
                    if trimmedQuery.isEmpty {
                        emptyQuerySections
                    } else {
                        resultSections
                    }
                    if related != nil {
                        Section {
                            Toggle("Include related notes", isOn: $includeRelated)
                        } footer: {
                            Text(coverageFooter)
                        }
                    }
                }
                .navigationTitle("Search")
                .searchable(text: $query, prompt: "Search notes")
                .task(id: "\(query)|\(includeRelated)") { await runSearch() }
                .onAppear { coverage = relatedCoverage() }
            }
        }

        private var trimmedQuery: String {
            query.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private var notesById: [String: VaultItem] {
            Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }

        private var visibleHits: [NoteSearchHit] {
            let known = notesById
            return hits.filter { known[$0.noteId] != nil }
        }

        private var visibleRelated: [NoteSearchHit] {
            let known = notesById
            return relatedHits.filter { known[$0.noteId] != nil }
        }

        private var showsRelated: Bool {
            includeRelated && related != nil
        }

        private var savedSearches: [String] {
            guard let data = savedSearchesData.data(using: .utf8),
                  let list = try? JSONDecoder().decode([String].self, from: data) else { return [] }
            return list
        }

        private var coverageFooter: String {
            let lead = "Finds notes by meaning, on this device. "
            if coverage.embedded == 0 {
                return lead + "No notes are indexed for meaning yet; they are added as notes change."
            }
            return lead + "Covers \(coverage.embedded) of \(coverage.total) notes."
        }

        @ViewBuilder
        private var emptyQuerySections: some View {
            let saved = savedSearches
            if !saved.isEmpty {
                Section("Saved searches") {
                    ForEach(saved, id: \.self) { text in
                        RowButton(action: { query = text }) {
                            Label(text, systemImage: "magnifyingglass")
                                .font(DS.Typography.rowTitle)
                        }
                    }
                }
            }
            let known = notesById
            let recentItems = recents.filter { known[$0] != nil }
            if !recentItems.isEmpty {
                Section("Recent notes") {
                    ForEach(recentItems, id: \.self) { id in
                        resultRow(NoteSearchHit(noteId: id, snippet: nil, score: 0))
                    }
                }
            }
        }

        @ViewBuilder
        private var resultSections: some View {
            let main = visibleHits
            let more = visibleRelated
            if !main.isEmpty {
                Section {
                    ForEach(main) { resultRow($0) }
                }
            }
            if showsRelated, !more.isEmpty || relatedLoading {
                Section("Related") {
                    if more.isEmpty {
                        ProgressView()
                            .accessibilityLabel("Finding related notes")
                    } else {
                        ForEach(more) { resultRow($0) }
                    }
                }
            }
            if didFinishKeyword, main.isEmpty, more.isEmpty, !relatedLoading {
                ContentUnavailableView.search(text: trimmedQuery)
            }
        }

        private func resultRow(_ hit: NoteSearchHit) -> some View {
            let title = NotesModel.noteTitle(ofPath: hit.noteId)
            let folder = Self.folder(of: hit.noteId)
            return RowButton(action: { openNote(hit.noteId) }) {
                VStack(alignment: .leading, spacing: DS.Spacing.xxs) {
                    Text(title)
                        .font(DS.Typography.rowTitle)
                    if let folder {
                        Text(folder)
                            .font(DS.Typography.rowMeta)
                            .foregroundStyle(.secondary)
                    }
                    if let snippet = hit.snippet {
                        Text(snippet)
                            .font(DS.Typography.rowMeta)
                            .foregroundStyle(.secondary)
                            .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }

        private static func folder(of path: String) -> String? {
            guard let slash = path.lastIndex(of: "/") else { return nil }
            let folder = String(path[..<slash])
            return folder.isEmpty ? nil : folder
        }

        private func runSearch() async {
            // A new query (or a cancelled run) must not show the previous query's empty state.
            didFinishKeyword = false
            relatedLoading = false
            try? await Task.sleep(for: .milliseconds(250))
            if Task.isCancelled {
                return
            }
            let trimmed = trimmedQuery
            if trimmed.isEmpty {
                hits = []
                relatedHits = []
                relatedLoading = false
                didFinishKeyword = false
                return
            }
            didFinishKeyword = false
            relatedHits = []
            let found = await provider.search(trimmed, limit: 50)
            coverage = relatedCoverage()
            if Task.isCancelled {
                return
            }
            hits = found
            didFinishKeyword = true
            guard includeRelated, let related else {
                relatedLoading = false
                return
            }
            relatedLoading = true
            let more = await related.search(trimmed, limit: 8)
            if Task.isCancelled {
                return
            }
            relatedHits = more.filter { r in !found.contains { $0.noteId == r.noteId } }
            relatedLoading = false
        }
    }
#endif
