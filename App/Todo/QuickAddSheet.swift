import SwiftUI

/// The Quick Add sheet: one line of natural language or task tokens, written to the Inbox or to
/// a project note. Shared by the Tasks tab, Browse and (spec ux-phase3/03) Today, so each only
/// owns the `isPresented` flag. Macs get the compact panel; iPhones get a form in a navigation
/// stack with Cancel / Add in the bar.
struct QuickAddSheet: View {
    let service: VaultIndexService
    @Binding var isPresented: Bool
    /// Owned by the host so the last-used destination sticks between presentations.
    @Binding var destination: String
    @State private var text = ""
    #if os(iOS)
        @FocusState private var fieldFocused: Bool
    #endif

    private static let placeholder = "email dean tomorrow !p1 #admin"
    private static let help = "Natural dates work (tomorrow, friday, jul 20) — or tokens: >date  !p1–p4  #label  &every 3 days"

    private var isBlank: Bool {
        text.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        #if os(macOS)
            VStack(alignment: .leading, spacing: 12) {
                Text("Quick Add")
                    .font(.headline)
                TextField(Self.placeholder, text: $text)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { submit() }
                destinationPicker
                Text(Self.help)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) {
                        isPresented = false
                        text = ""
                    }
                    Button("Add Task") { submit() }
                        .buttonStyle(.borderedProminent)
                        .disabled(isBlank)
                }
            }
            .padding(20)
            .sheetFrame(minWidth: 420)
            .presentationDetents([.medium, .large])
        #else
            NavigationStack {
                Form {
                    Section {
                        TextField(Self.placeholder, text: $text, axis: .vertical)
                            .focused($fieldFocused)
                            .onSubmit { submit() }
                            .submitLabel(.done)
                        destinationPicker
                    } footer: {
                        Text(Self.help)
                    }
                }
                .navigationTitle("New Task")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            isPresented = false
                            text = ""
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add") { submit() }
                            .disabled(isBlank)
                    }
                }
                .onAppear { fieldFocused = true }
            }
            .presentationDetents([.medium, .large])
        #endif
    }

    private var destinationPicker: some View {
        Picker("Add to", selection: $destination) {
            Text("Inbox").tag("Inbox.md")
            ForEach(service.projects(), id: \.id) { project in
                Text(project.title).tag(project.id)
            }
        }
    }

    private func submit() {
        guard !isBlank else { return }
        let input = text
        let target = destination
        isPresented = false
        text = ""
        Task {
            let written: Bool = if target == "Inbox.md" {
                await service.quickAdd(input)
            } else {
                await service.addTask(to: target, input: input)
            }
            Haptics.play(written ? .success : .warning)
        }
    }
}
