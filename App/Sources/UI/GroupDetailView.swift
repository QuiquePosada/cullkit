import SwiftUI
import CullKitCore

/// One topic group: see what is in it, leave photos out, then decide for the rest.
struct GroupDetailView: View {
    let groupID: String

    @Environment(AppModel.self) private var model
    @State private var excluded: Set<String> = []
    @State private var detail: PhotoRecord?
    @State private var notePhotos: NotePhotos?
    @State private var isWorking = false

    private var group: PhotoGroup? {
        model.groups.first { $0.id == groupID }
    }

    var body: some View {
        Group {
            if let group {
                content(group)
            } else {
                ContentUnavailableView(
                    "Group cleared", systemImage: "checkmark.circle",
                    description: Text("Nothing left to decide here."))
            }
        }
        .navigationTitle(group?.title ?? "Done")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(_ group: PhotoGroup) -> some View {
        let selected = group.photos.filter { !excluded.contains($0.id) }
        let duplicates = selected.filter { !$0.isBestOfCluster }

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                SuggestionBanner(suggestion: group.suggestion)

                if !duplicates.isEmpty {
                    Button {
                        discard(duplicates.map(\.id))
                    } label: {
                        Label(
                            "Remove \(duplicates.count) near-duplicate\(duplicates.count == 1 ? "" : "s"), keep the best shots",
                            systemImage: "square.on.square")
                    }
                    .buttonStyle(.bordered)
                    .disabled(isWorking)
                }

                Text("Tap a photo to leave it out of the decision. Touch and hold for details.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 4)], spacing: 4) {
                    ForEach(group.photos) { photo in
                        PhotoCell(photo: photo, isSelected: !excluded.contains(photo.id))
                            .onTapGesture { toggle(photo.id) }
                            .contextMenu {
                                Button("Details", systemImage: "info.circle") { detail = photo }
                            }
                    }
                }
            }
            .padding()
        }
        .safeAreaInset(edge: .bottom) {
            actionBar(title: group.title, selected: selected)
        }
        .sheet(item: $detail) { photo in
            PhotoDetailView(photo: photo)
        }
        .sheet(item: $notePhotos) { note in
            NoteDraftView(title: note.title, photos: note.photos)
        }
    }

    private func actionBar(title: String, selected: [PhotoRecord]) -> some View {
        let ids = selected.map(\.id)
        return VStack(spacing: 8) {
            Text("\(selected.count) selected")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button(role: .destructive) {
                    discard(ids)
                } label: {
                    Label("Discard", systemImage: "trash").frame(maxWidth: .infinity)
                }
                Button {
                    model.keep(ids)
                } label: {
                    Label("Keep", systemImage: "heart").frame(maxWidth: .infinity)
                }
                Button {
                    notePhotos = NotePhotos(title: title, photos: selected)
                } label: {
                    Label("Notes", systemImage: "note.text").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .disabled(selected.isEmpty || isWorking)
        }
        .padding()
        .background(.bar)
    }

    private func toggle(_ id: String) {
        if excluded.contains(id) {
            excluded.remove(id)
        } else {
            excluded.insert(id)
        }
    }

    private func discard(_ ids: [String]) {
        isWorking = true
        Task {
            _ = await model.discard(ids)
            isWorking = false
        }
    }
}

/// The photos a note is being drafted from; identifiable so it can drive a sheet.
private struct NotePhotos: Identifiable {
    let id = UUID()
    var title: String
    var photos: [PhotoRecord]
}

struct SuggestionBanner: View {
    let suggestion: GroupSuggestion

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Suggested: \(suggestion.action.title)", systemImage: suggestion.action.systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(suggestion.action.tint)
            Text(suggestion.reason)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(suggestion.action.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct PhotoCell: View {
    let photo: PhotoRecord
    let isSelected: Bool

    var body: some View {
        AssetThumbnail(id: photo.id)
            .aspectRatio(1, contentMode: .fit)
            .opacity(isSelected ? 1 : 0.35)
            .overlay(alignment: .topTrailing) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, isSelected ? Color.accentColor : Color.clear)
                    .shadow(radius: 2)
                    .padding(5)
            }
            .overlay(alignment: .bottomLeading) {
                badges
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
            .accessibilityLabel(photo.caption ?? "Photo")
            .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private var badges: some View {
        let showsBadges = !photo.isBestOfCluster || photo.isFavorite || photo.lastingValue != nil || photo.hasUsefulInfo
        if showsBadges {
            HStack(spacing: 3) {
                if !photo.isBestOfCluster { Image(systemName: "square.on.square") }
                if photo.isFavorite { Image(systemName: "heart.fill") }
                if photo.hasUsefulInfo { Image(systemName: "note.text") }
                if let value = photo.lastingValue { Text("\(value)") }
            }
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(4)
        }
    }
}

/// Everything the index holds about one photo, so every suggestion can be explained.
struct PhotoDetailView: View {
    let photo: PhotoRecord

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                AssetThumbnail(id: photo.id, pixels: 1200, fill: false)
                    .frame(height: 320)
                    .listRowInsets(EdgeInsets())

                Section("What the model saw") {
                    if let error = photo.stage3Error {
                        Label(error, systemImage: "exclamationmark.triangle")
                    }
                    if let caption = photo.caption { Text(caption) }
                    if let topic = photo.topic { LabeledContent("Topic", value: topic) }
                    if let kind = photo.kind { LabeledContent("Kind", value: kind) }
                    if let value = photo.lastingValue { LabeledContent("Lasting value", value: "\(value) of 5") }
                    if let reason = photo.reason { LabeledContent("Reason", value: reason) }
                    if let info = photo.usefulInfo { LabeledContent("Worth noting", value: info) }
                    if photo.inheritedFrom != nil {
                        Text("Near-duplicate: this verdict was copied from the best shot of the set.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section("Photo") {
                    if let date = photo.captureDate {
                        LabeledContent("Taken", value: date.formatted(date: .abbreviated, time: .shortened))
                    }
                    LabeledContent("Size", value: "\(photo.pixelWidth) × \(photo.pixelHeight)")
                    if photo.isScreenshot { Text("Screenshot") }
                    if photo.isFavorite { Text("Favorite") }
                    if let score = photo.aestheticsScore {
                        LabeledContent("Aesthetics score", value: String(format: "%.2f", score))
                    }
                    if let error = photo.stage2Error { Label(error, systemImage: "exclamationmark.triangle") }
                }

                if let text = photo.ocrText {
                    Section("Text in the image") {
                        Text(text).font(.footnote)
                    }
                }
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
