import SwiftUI
import Photos
import CullKitCore

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @State private var showingSummary = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    StatusView()
                }
                if model.canReadLibrary {
                    if let progress = model.progress {
                        Section {
                            ScanProgressRow(progress: progress)
                        } footer: {
                            Text("Keep CullKit open while it scans. Stopping loses nothing: the next scan continues where this one ended.")
                        }
                    }
                    groupSections
                }
            }
            .navigationTitle("CullKit")
            .navigationDestination(for: String.self) { groupID in
                GroupDetailView(groupID: groupID)
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    profileMenu
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Summary", systemImage: "list.clipboard") { showingSummary = true }
                }
                // The scan controls live in the system bottom bar, which floats over the
                // list as Liquid Glass; no custom bar background is drawn.
                if model.canReadLibrary {
                    ToolbarItem(placement: .bottomBar) {
                        scopeMenu
                    }
                    ToolbarSpacer(.flexible, placement: .bottomBar)
                    ToolbarItem(placement: .bottomBar) {
                        if model.isScanning {
                            Button("Stop", role: .destructive) { model.stopScan() }
                        } else {
                            Button("Scan") { model.startScan() }
                                .buttonStyle(.glassProminent)
                        }
                    }
                }
            }
            .sheet(isPresented: $showingSummary) {
                SummaryView()
            }
            .alert("CullKit", isPresented: alertBinding) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(model.alert ?? "")
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.refreshAuthorization() }
        }
    }

    private var alertBinding: Binding<Bool> {
        Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })
    }

    private var scopeMenu: some View {
        Menu {
            Picker("Photos to scan", selection: Binding(get: { model.scanLimit }, set: { model.setScanLimit($0) })) {
                ForEach(AppModel.scanLimits, id: \.self) { limit in
                    Text(Self.scopeTitle(limit)).tag(limit)
                }
            }
        } label: {
            Text(Self.scopeTitle(model.scanLimit))
        }
        .disabled(model.isScanning)
        .accessibilityLabel("Photos to scan: \(Self.scopeTitle(model.scanLimit))")
    }

    private static func scopeTitle(_ limit: Int) -> String {
        limit == 0 ? "Whole library" : "Latest \(limit)"
    }

    private var profileMenu: some View {
        Menu {
            Picker("Profile", selection: Binding(get: { model.profile }, set: { model.setProfile($0) })) {
                ForEach(Profile.all) { profile in
                    Text(profile.title).tag(profile)
                }
            }
        } label: {
            Label(model.profile.title, systemImage: "slider.horizontal.3")
        }
    }

    @ViewBuilder
    private var groupSections: some View {
        if model.groups.isEmpty {
            Section("Groups") {
                Text(model.stats.total == 0
                     ? "Run a scan to bundle your photos into topic groups."
                     : "No groups waiting for a decision.")
                    .foregroundStyle(.secondary)
            }
        } else {
            ForEach(SuggestedAction.allCases, id: \.self) { action in
                let matching = model.groups.filter { $0.suggestion.action == action }
                if !matching.isEmpty {
                    Section {
                        ForEach(matching) { group in
                            NavigationLink(value: group.id) {
                                GroupRow(group: group)
                            }
                        }
                    } header: {
                        Label("Suggested: \(action.title)", systemImage: action.systemImage)
                            .foregroundStyle(action.tint)
                    }
                }
            }
        }
    }
}

/// Photo access, model availability and what the index holds.
struct StatusView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.authorization {
        case .notDetermined:
            VStack(alignment: .leading, spacing: 8) {
                Text("CullKit needs to read your photo library. Analysis happens on this iPhone; nothing is uploaded.")
                Button("Allow photo access") {
                    Task { await model.requestAccess() }
                }
                .buttonStyle(.borderedProminent)
            }
        case .denied, .restricted:
            VStack(alignment: .leading, spacing: 8) {
                Text("Photo access is off for CullKit.")
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            }
        default:
            if model.authorization == .limited {
                Label("Only the photos you selected are visible to CullKit.", systemImage: "photo.badge.exclamationmark")
                    .font(.footnote)
            }
            modelRow
            LabeledContent("Indexed", value: "\(model.stats.total) photos")
            LabeledContent("Analyzed", value: "\(model.stats.analyzed)")
            if model.stats.failed > 0 {
                LabeledContent("Model could not assess", value: "\(model.stats.failed)")
            }
            if model.stats.waiting > 0 {
                LabeledContent("Waiting for analysis", value: "\(model.stats.waiting)")
            }
            if let seconds = model.stats.averageModelSeconds {
                LabeledContent("Model speed", value: String(format: "%.1f s per photo", seconds))
            }
        }
    }

    @ViewBuilder
    private var modelRow: some View {
        switch model.judge.availability {
        case .ready:
            LabeledContent("Model", value: model.judge.name)
        case .unavailable(let why):
            Label(why, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }
}

/// Progress of the running scan, shown at the top of the list.
struct ScanProgressRow: View {
    let progress: ScanProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(progress.phase.rawValue)
                .font(.subheadline.weight(.medium))
            if progress.total > 0 {
                ProgressView(value: Double(progress.done), total: Double(progress.total))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .padding(.vertical, 2)
    }

    private var detail: String {
        var text = "\(progress.done) of \(progress.total)"
        if let seconds = progress.secondsPerItem {
            let remaining = Double(progress.total - progress.done) * seconds
            text += String(format: " · %.1f s per photo · about %@ left", seconds, Self.duration(remaining))
        }
        return text
    }

    private static func duration(_ seconds: Double) -> String {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute, .second]
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: seconds) ?? "\(Int(seconds)) s"
    }
}

struct GroupRow: View {
    let group: PhotoGroup

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(group.title)
                    .font(.headline)
                    .accessibilityIdentifier("group-title")
                Spacer()
                Text("\(group.photos.count)")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 4) {
                ForEach(group.photos.prefix(5)) { photo in
                    AssetThumbnail(id: photo.id, pixels: 180)
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            Text(group.suggestion.reason)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}
