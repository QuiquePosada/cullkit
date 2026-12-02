import SwiftUI

/// Drafts a note from a group's photos, lets the user edit and share it (Notes, Notion, any
/// app in the share sheet), then asks what happens to the photos.
struct NoteDraftView: View {
    let title: String
    let photos: [PhotoRecord]

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var isDrafting = true
    @State private var failure: String?
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
            Group {
                if isDrafting {
                    ProgressView("Drafting a note from \(photos.count) photos…")
                } else if let failure {
                    ContentUnavailableView(
                        "Could not draft the note", systemImage: "exclamationmark.triangle",
                        description: Text(failure))
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Share the note first, then choose what happens to the \(photos.count) photos.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        TextEditor(text: $draft)
                    }
                    .padding(.horizontal)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: draft, subject: Text(title))
                        .disabled(draft.isEmpty)
                }
                if !isDrafting, failure == nil {
                    ToolbarItem(placement: .bottomBar) {
                        Button("Discard photos", role: .destructive) { finish(discarding: true) }
                            .disabled(isWorking)
                    }
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        Button("Keep photos") { finish(discarding: false) }
                            .disabled(isWorking)
                    }
                }
            }
            .task {
                await makeDraft()
            }
        }
    }

    private func makeDraft() async {
        do {
            draft = try await model.draftNote(title: title, photos: photos)
        } catch is CancellationError {
            return
        } catch {
            failure = error.localizedDescription
        }
        isDrafting = false
    }

    private func finish(discarding: Bool) {
        let ids = photos.map(\.id)
        isWorking = true
        Task {
            model.markNoted(ids)
            if discarding {
                // iOS asks for confirmation; if declined, stay here so nothing is lost.
                guard await model.discard(ids) else {
                    isWorking = false
                    return
                }
            } else {
                model.keep(ids)
            }
            dismiss()
        }
    }
}
