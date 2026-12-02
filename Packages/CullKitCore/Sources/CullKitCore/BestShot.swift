import Foundation

/// What decides which shot of a near-duplicate cluster is the one to keep.
public struct ShotQuality: Sendable {
    public var id: String
    public var isFavorite: Bool
    public var aestheticsScore: Double?
    public var pixelCount: Int
    public var captureDate: Date?

    public init(id: String, isFavorite: Bool, aestheticsScore: Double?, pixelCount: Int, captureDate: Date?) {
        self.id = id
        self.isFavorite = isFavorite
        self.aestheticsScore = aestheticsScore
        self.pixelCount = pixelCount
        self.captureDate = captureDate
    }
}

public enum BestShot {
    /// Favorite beats everything; then aesthetics score, resolution, and the earliest shot.
    public static func pick(_ shots: [ShotQuality]) -> String? {
        shots.max { a, b in isWorse(a, than: b) }?.id
    }

    private static func isWorse(_ a: ShotQuality, than b: ShotQuality) -> Bool {
        if a.isFavorite != b.isFavorite { return !a.isFavorite }
        let sa = a.aestheticsScore ?? -.infinity, sb = b.aestheticsScore ?? -.infinity
        if abs(sa - sb) > 0.02 { return sa < sb }
        if a.pixelCount != b.pixelCount { return a.pixelCount < b.pixelCount }
        let da = a.captureDate ?? .distantFuture, db = b.captureDate ?? .distantFuture
        if da != db { return da > db }
        return a.id > b.id
    }
}
