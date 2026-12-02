import SwiftUI
import Photos
import CullKitCore

/// A topic group as shown for review: its photos and what the active profile suggests.
struct PhotoGroup: Identifiable {
    var id: String
    var title: String
    var photos: [PhotoRecord]
    var suggestion: GroupSuggestion
}

@MainActor
@Observable
final class AppModel {
    /// Choices for how many recent photos a scan covers; 0 means the whole library.
    static let scanLimits = [100, 500, 2000, 0]

    let store: IndexStore
    let judge: any PhotoJudge
    let config = PipelineConfig.standard

    private(set) var authorization = PhotoLibrary.authorization
    private(set) var groups: [PhotoGroup] = []
    private(set) var stats = IndexStats()
    private(set) var progress: ScanProgress?
    private(set) var lastRun: RunSummary?
    private(set) var profile: Profile
    private(set) var scanLimit: Int
    var alert: String?

    private var scanTask: Task<Void, Never>?

    var isScanning: Bool { scanTask != nil }
    var canReadLibrary: Bool { authorization == .authorized || authorization == .limited }

    init() {
        var startupProblem: String?
        if let store = try? IndexStore() {
            self.store = store
        } else {
            // Keep the app usable; results will not survive a relaunch.
            self.store = try! IndexStore(inMemory: true)
            startupProblem = "The index could not be opened, so results from this session will not be saved."
        }

        let onDevice = FoundationModelsJudge()
        #if targetEnvironment(simulator)
        // Simulators may report the model as available without being able to run it, so
        // automated runs ask for the placeholder explicitly.
        if ProcessInfo.processInfo.environment["CULLKIT_PLACEHOLDER_JUDGE"] == "1" {
            judge = PlaceholderJudge()
        } else {
            judge = onDevice
        }
        #else
        judge = onDevice
        #endif

        profile = Profile.named(UserDefaults.standard.string(forKey: "profile") ?? "")
        let savedLimit = UserDefaults.standard.object(forKey: "scanLimit") as? Int
        scanLimit = savedLimit ?? Self.scanLimits[0]
        alert = startupProblem
        refresh()
    }

    // MARK: Library access

    func requestAccess() async {
        authorization = await PhotoLibrary.requestAccess()
    }

    func refreshAuthorization() {
        authorization = PhotoLibrary.authorization
    }

    // MARK: Scanning

    func startScan() {
        guard scanTask == nil, canReadLibrary else { return }
        let worker = ScanWorker(store: store, judge: judge, config: config)
        let limit = scanLimit == 0 ? nil : scanLimit
        UIApplication.shared.isIdleTimerDisabled = true
        progress = ScanProgress(phase: .reading)
        scanTask = Task {
            do {
                let summary = try await worker.run(limit: limit) { [weak self] progress in
                    self?.progress = progress
                }
                lastRun = summary
                if let why = summary.stoppedBecause, !Task.isCancelled { alert = why }
            } catch {
                alert = error.localizedDescription
            }
            UIApplication.shared.isIdleTimerDisabled = false
            progress = nil
            scanTask = nil
            refresh()
        }
    }

    func stopScan() {
        scanTask?.cancel()
    }

    func setScanLimit(_ limit: Int) {
        scanLimit = limit
        UserDefaults.standard.set(limit, forKey: "scanLimit")
    }

    // MARK: Groups

    func setProfile(_ newProfile: Profile) {
        profile = newProfile
        UserDefaults.standard.set(newProfile.id, forKey: "profile")
        refresh()
    }

    /// Rebuilds groups and suggestions from the index. No photo is analyzed here.
    func refresh() {
        do {
            stats = try store.stats(stage2Version: config.stage2Version, stage3Version: judge.version)
            let byKey = try Dictionary(grouping: store.grouped()) { $0.groupKey ?? "" }
            groups = byKey.map { key, photos in
                let verdicts = photos.map {
                    MemberVerdict(lastingValue: $0.lastingValue, hasUsefulInfo: $0.hasUsefulInfo, isFavorite: $0.isFavorite)
                }
                return PhotoGroup(
                    id: key, title: TopicNormalizer.displayTitle(key), photos: photos,
                    suggestion: GroupSuggester.suggest(for: verdicts, profile: profile))
            }
            .sorted { a, b in
                a.photos.count != b.photos.count ? a.photos.count > b.photos.count : a.title < b.title
            }
        } catch {
            alert = error.localizedDescription
        }
    }

    // MARK: Decisions

    /// Marks photos as kept. They are never suggested again (FR-10).
    func keep(_ ids: [String]) {
        do {
            try store.mark(ids, as: .kept)
        } catch {
            alert = error.localizedDescription
        }
        refresh()
    }

    /// Asks iOS to delete the photos; iOS shows its own confirmation.
    /// - Returns: true if the photos were deleted.
    func discard(_ ids: [String]) async -> Bool {
        do {
            try await PhotoLibrary.delete(ids: ids)
            try store.mark(ids, as: .discarded)
            refresh()
            return true
        } catch {
            if !PhotoLibrary.isUserCancellation(error) { alert = error.localizedDescription }
            return false
        }
    }

    func draftNote(title: String, photos: [PhotoRecord]) async throws -> String {
        // Near-duplicates carry a copy of their best shot's verdict; do not repeat it.
        let sources = photos
            .filter { $0.inheritedFrom == nil }
            .sorted { $0.hasUsefulInfo && !$1.hasUsefulInfo }
            .map { NoteSource(caption: $0.caption, usefulInfo: $0.usefulInfo, ocrText: $0.ocrText) }
        return try await judge.draftNote(title: title, sources: sources)
    }

    func markNoted(_ ids: [String]) {
        do {
            try store.markNoted(ids)
        } catch {
            alert = error.localizedDescription
        }
    }

    /// Forgets the model's verdicts so the next scan asks again. Decisions are kept.
    func resetVerdicts() {
        do {
            try store.resetVerdicts()
        } catch {
            alert = error.localizedDescription
        }
        refresh()
    }

    // MARK: Run summary

    var reportText: String {
        var lines = ["CullKit summary", ""]
        lines.append("Index: \(stats.total) photos, \(stats.analyzed) analyzed, \(stats.failed) the model could not assess, \(stats.waiting) waiting.")
        lines.append("Decisions: \(stats.kept) kept, \(stats.discarded) discarded, \(stats.noted) used for notes.")
        if let seconds = stats.averageModelSeconds {
            lines.append(String(format: "Model speed overall: %.1f s per photo.", seconds))
        }
        lines.append("Model: \(judge.name). Profile: \(profile.title).")
        let reasons = (try? store.skipReasons(stage2Version: config.stage2Version, stage3Version: judge.version)) ?? []
        if !reasons.isEmpty {
            lines.append("")
            lines.append("Skipped and why:")
            for item in reasons {
                lines.append("  \(item.stage), \(item.count) photos: \(item.reason)")
            }
        }
        lines.append("")
        lines.append("Groups (\(groups.count)):")
        for action in SuggestedAction.allCases {
            let matching = groups.filter { $0.suggestion.action == action }
            guard !matching.isEmpty else { continue }
            lines.append("  \(action.title): \(matching.count) groups, \(matching.reduce(0) { $0 + $1.photos.count }) photos")
            for group in matching {
                lines.append("    - \(group.title) (\(group.photos.count)): \(group.suggestion.reason)")
            }
        }
        if let run = lastRun {
            lines.append("")
            lines.append("Last scan: \(run.inScope) photos in scope, \(run.newPhotos) new.")
            lines.append("  Vision features: \(run.featuresComputed) computed, \(run.featuresFailed) could not be loaded.")
            lines.append("  Near-duplicates: \(run.duplicateClusters) clusters, \(run.duplicateFollowers) extra shots.")
            lines.append("  Model: \(run.judged) assessed, \(run.judgeSkipped) skipped.")
            if let seconds = run.secondsPerPhoto {
                lines.append(String(format: "  Model speed this scan: %.1f s per photo.", seconds))
            }
            if let why = run.stoppedBecause { lines.append("  Ended early: \(why)") }
        }
        return lines.joined(separator: "\n")
    }
}

extension SuggestedAction {
    var title: String {
        switch self {
        case .takeNotes: return "Take notes"
        case .discard: return "Discard"
        case .review: return "Needs a look"
        case .keep: return "Keep"
        }
    }

    var systemImage: String {
        switch self {
        case .takeNotes: return "note.text"
        case .discard: return "trash"
        case .review: return "eye"
        case .keep: return "heart"
        }
    }

    var tint: Color {
        switch self {
        case .takeNotes: return .blue
        case .discard: return .red
        case .review: return .orange
        case .keep: return .green
        }
    }
}
