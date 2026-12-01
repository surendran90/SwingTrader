import SwiftUI
import SwingTraderCore

/// Toolbar button that opens a small notes popover.
struct NotesButton: View {
    @Environment(AppStore.self) private var store
    @State private var showNotes = false

    var body: some View {
        Button { showNotes.toggle() } label: {
            Label("Notes", systemImage: "note.text.badge.plus").labelStyle(.titleAndIcon)
        }
        .help("Add notes and ideas (⇧⌘N)")
        .keyboardShortcut("n", modifiers: [.command, .shift])
        .popover(isPresented: $showNotes, arrowEdge: .bottom) {
            NotesView().environment(store)
        }
    }
}

struct NotesView: View {
    @Environment(AppStore.self) private var store
    @FocusState private var draftFocused: Bool
    @State private var deleted: IdeaNote?

    var body: some View {
        @Bindable var store = store
        VStack(alignment: .leading, spacing: 10) {
            Text("Notes").font(.headline)
            HStack(alignment: .bottom) {
                // The draft lives in the store, so closing the popover doesn't lose it.
                TextField("Write an idea…", text: $store.noteDraft, axis: .vertical)
                    .lineLimit(3...6)
                    .textFieldStyle(.plain)
                    .focused($draftFocused)
                    .padding(8)
                    .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
                Button("Add") { store.addNote(); draftFocused = true }
                    .keyboardShortcut(.return, modifiers: .command)
                    .disabled(store.noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help("Add note (⌘↩)")
            }
            if let err = store.notesError {
                Label(err, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            if let d = deleted {
                HStack {
                    Text("Note deleted").foregroundStyle(.secondary)
                    Button("Undo") { store.restoreNote(d); deleted = nil }.buttonStyle(.link)
                }
                .font(.caption)
            }
            Divider()
            if store.notes.isEmpty {
                Text("No notes yet").foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(store.notes) { note in row(note) }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 360, height: 400)
        .onAppear { draftFocused = true }
    }

    private func row(_ note: IdeaNote) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Note", text: Binding(
                get: { store.notes.first { $0.id == note.id }?.text ?? "" },
                set: { store.updateNote(note.id, text: $0) }
            ), axis: .vertical)
            .textFieldStyle(.plain)
            HStack {
                Text(note.created.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button { deleted = note; store.deleteNote(note.id) } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless).help("Delete note")
            }
        }
        .padding(8)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
    }
}
