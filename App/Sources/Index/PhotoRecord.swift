import Foundation
import GRDB

/// One row per photo, keyed by the Photos asset identifier.
struct PhotoRecord: Codable, FetchableRecord, PersistableRecord, Identifiable, Equatable {
    static let databaseTableName = "photo"

    // Stage 1: identity and metadata
    var id: String
    var captureDate: Date?
    var pixelWidth: Int
    var pixelHeight: Int
    var isScreenshot: Bool
    var isFavorite: Bool
    var burstID: String?
    var firstSeen: Date

    // Stage 2: Vision features and near-duplicate clustering
    var stage2Version: Int = 0
    var aestheticsScore: Double?
    var isUtility: Bool?
    var ocrText: String?
    var stage2Error: String?
    var duplicateClusterID: String?
    var isBestOfCluster: Bool = true

    // Stage 3: the model's verdict
    var stage3Version: Int = 0
    var caption: String?
    var topic: String?
    var kind: String?
    var lastingValue: Int?
    var hasUsefulInfo: Bool = false
    var usefulInfo: String?
    var reason: String?
    var stage3Error: String?
    var stage3Seconds: Double?
    /// Set when the verdict was copied from the best shot of this photo's near-duplicate cluster.
    var inheritedFrom: String?

    // Grouping and the user's decision
    var groupKey: String?
    var decision: String?
    var decidedAt: Date?
    var notedAt: Date?
}

extension PhotoRecord {
    /// Replaces any earlier verdict with "the model could not assess this", and why.
    mutating func setSkipped(_ why: String) {
        caption = nil
        topic = nil
        kind = nil
        lastingValue = nil
        hasUsefulInfo = false
        usefulInfo = nil
        reason = nil
        stage3Error = why
        stage3Seconds = nil
    }
}

enum Decision: String {
    case kept
    case discarded
    /// The asset no longer exists in the library (deleted outside the app).
    case missing
}

struct IndexStats: Equatable {
    var total = 0
    var withFeatures = 0
    var analyzed = 0
    var failed = 0
    var waiting = 0
    var kept = 0
    var discarded = 0
    var noted = 0
    var averageModelSeconds: Double?
}
