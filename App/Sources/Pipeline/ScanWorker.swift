import Foundation
import CullKitCore

struct ScanProgress: Sendable {
    enum Phase: String, Sendable {
        case reading = "Reading the library"
        case features = "Comparing photos"
        case judging = "Asking the model"
        case grouping = "Grouping"
    }
    var phase: Phase
    var done = 0
    var total = 0
    /// Average model time per photo so far in this scan, once known.
    var secondsPerItem: Double?
}

/// What one scan did, for the run summary (FR-14).
struct RunSummary: Sendable {
    var startedAt = Date()
    var finishedAt: Date?
    var inScope = 0
    var newPhotos = 0
    var featuresComputed = 0
    var featuresFailed = 0
    var duplicateClusters = 0
    var duplicateFollowers = 0
    var judged = 0
    var judgeSkipped = 0
    var judgeSeconds = 0.0
    var stoppedBecause: String?

    var secondsPerPhoto: Double? { judged > 0 ? judgeSeconds / Double(judged) : nil }
}

/// Runs the pipeline off the main thread. Every result is written to the index as soon as it
/// exists, so a stopped scan resumes where it left off.
actor ScanWorker {
    typealias Report = @MainActor @Sendable (ScanProgress) -> Void

    private let store: IndexStore
    private let judge: any PhotoJudge
    private let config: PipelineConfig

    init(store: IndexStore, judge: any PhotoJudge, config: PipelineConfig = .standard) {
        self.store = store
        self.judge = judge
        self.config = config
    }

    func run(limit: Int?, report: Report) async throws -> RunSummary {
        var summary = RunSummary()

        // Stage 1: metadata.
        await report(ScanProgress(phase: .reading))
        let assets = PhotoLibrary.recentPhotos(limit: limit)
        let scope = Set(assets.map(\.id))
        summary.inScope = assets.count
        summary.newPhotos = try store.upsert(assets)

        do {
            try await computeFeatures(scope: scope, summary: &summary, report: report)
            try recluster(summary: &summary)
            try await judgePhotos(scope: scope, summary: &summary, report: report)
        } catch is CancellationError {
            summary.stoppedBecause = "Stopped by you."
        } catch JudgeError.paused(let why) {
            summary.stoppedBecause = why
        }

        // Always leave the index consistent, also after a stop.
        await report(ScanProgress(phase: .grouping))
        try store.propagateVerdicts(version: judge.version)
        try regroup()
        summary.finishedAt = Date()
        return summary
    }

    // MARK: Stage 2

    private func computeFeatures(scope: Set<String>, summary: inout RunSummary, report: Report) async throws {
        let pending = try store.needingStage2(version: config.stage2Version).filter { scope.contains($0.id) }
        for (index, var record) in pending.enumerated() {
            try Task.checkCancellation()
            await report(ScanProgress(phase: .features, done: index, total: pending.count))
            record.stage2Version = config.stage2Version
            do {
                let edge = record.isScreenshot ? config.screenshotEdge : config.photoEdge
                let image = try await PhotoLibrary.loadImage(id: record.id, maxDimension: edge)
                let features = try VisualAnalyzer.analyze(image, isScreenshot: record.isScreenshot)
                record.aestheticsScore = features.aestheticsScore
                record.isUtility = features.isUtility
                record.ocrText = features.ocrText
                record.stage2Error = nil
                try store.saveStage2(record, vector: features.featurePrint)
                summary.featuresComputed += 1
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Deferred, with the reason on record (FR-2). Still eligible for the model.
                record.stage2Error = error.localizedDescription
                try store.saveStage2(record, vector: nil)
                summary.featuresFailed += 1
            }
        }
    }

    /// Recomputes near-duplicate clusters over the whole index. Pure math on stored vectors.
    private func recluster(summary: inout RunSummary) throws {
        let shots = try store.shotFeatures()
        let clusters = Clustering.nearDuplicates(
            shots, maxDistance: config.nearDuplicateDistance, timeWindow: config.nearDuplicateWindow)
        guard !clusters.isEmpty else {
            try store.applyClusters([])
            return
        }
        let records = try Dictionary(
            uniqueKeysWithValues: store.undecided(ids: Set(clusters.joined())).map { ($0.id, $0) })
        var assignments: [(members: [String], best: String)] = []
        for members in clusters {
            let qualities = members.compactMap { id -> ShotQuality? in
                guard let record = records[id] else { return nil }
                return ShotQuality(
                    id: id, isFavorite: record.isFavorite, aestheticsScore: record.aestheticsScore,
                    pixelCount: record.pixelWidth * record.pixelHeight, captureDate: record.captureDate)
            }
            guard let best = BestShot.pick(qualities) else { continue }
            assignments.append((members, best))
            summary.duplicateFollowers += members.count - 1
        }
        summary.duplicateClusters = assignments.count
        try store.applyClusters(assignments)
    }

    // MARK: Stage 3

    private func judgePhotos(scope: Set<String>, summary: inout RunSummary, report: Report) async throws {
        let pending = try store
            .needingStage3(version: judge.version, featuresVersion: config.stage2Version)
            .filter { scope.contains($0.id) }
        guard !pending.isEmpty else { return }
        if case .unavailable(let why) = judge.availability { throw JudgeError.paused(why) }

        var topicCounts = try store.topicCounts()
        // Photos that failed for unexplained reasons, held back until the model proves it works.
        var heldBack: [PhotoRecord] = []

        for (index, var record) in pending.enumerated() {
            try Task.checkCancellation()
            await report(ScanProgress(
                phase: .judging, done: index, total: pending.count, secondsPerItem: summary.secondsPerPhoto))

            let knownTopics = topicCounts
                .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
                .prefix(config.knownTopicLimit)
                .map(\.key)
            let context = PhotoContext(
                isScreenshot: record.isScreenshot, captureDate: record.captureDate,
                ocrText: record.ocrText, knownTopics: knownTopics)

            record.stage3Version = judge.version
            record.inheritedFrom = nil
            let started = Date()
            do {
                let edge = record.isScreenshot ? config.judgeScreenshotEdge : config.judgeEdge
                let image = try await PhotoLibrary.loadImage(id: record.id, maxDimension: edge)
                let insight = try await judge.analyze(image, context: context)
                let seconds = Date().timeIntervalSince(started)
                record.caption = insight.caption
                record.topic = TopicNormalizer.normalize(insight.topic)
                record.kind = insight.kind
                record.lastingValue = insight.lastingValue
                record.hasUsefulInfo = insight.hasUsefulInfo
                record.usefulInfo = insight.usefulInfo
                record.reason = insight.reason
                record.stage3Error = nil
                record.stage3Seconds = seconds
                summary.judged += 1
                summary.judgeSeconds += seconds
                if let topic = record.topic { topicCounts[topic, default: 0] += 1 }
            } catch is CancellationError {
                throw CancellationError()
            } catch JudgeError.paused(let why) {
                throw JudgeError.paused(why)
            } catch JudgeError.unexpected(let why) {
                record.setSkipped(why)
                heldBack.append(record)
                if heldBack.count >= config.unexpectedFailureLimit {
                    // Nothing is saved for these photos, so the next scan tries them again.
                    throw JudgeError.paused("The model failed on \(heldBack.count) photos in a row, so the scan stopped. Last error: \(why)")
                }
                continue
            } catch {
                // Skipped with the reason on record; it lands in a catch-all group for manual review.
                record.setSkipped(error.localizedDescription)
                summary.judgeSkipped += 1
            }

            // The model answered, so earlier unexplained failures were about those photos.
            try saveSkipped(&heldBack, summary: &summary)
            try store.save(record)
        }
        try saveSkipped(&heldBack, summary: &summary)
    }

    private func saveSkipped(_ records: inout [PhotoRecord], summary: inout RunSummary) throws {
        for record in records {
            try store.save(record)
            summary.judgeSkipped += 1
        }
        records.removeAll()
    }

    // MARK: Grouping

    /// Reassigns every reviewable photo to a topic group. Cheap; safe to call at any time.
    func regroup() throws {
        let photos = try store.reviewable(version: judge.version)
        let existing = PhotoLibrary.existingIDs(among: photos.map(\.id))
        try store.mark(photos.map(\.id).filter { !existing.contains($0) }, as: .missing)

        let embedder = TopicEmbedder()
        let items = photos.filter { existing.contains($0.id) }.map {
            TopicAssignment(photoID: $0.id, rawTopic: $0.topic, isScreenshot: $0.isScreenshot)
        }
        let keys = TopicGrouping.assign(
            items, mergeDistance: config.topicMergeDistance, minimumGroupSize: config.minimumGroupSize
        ) { embedder.vector(for: $0) }
        try store.setGroupKeys(keys)
    }
}
