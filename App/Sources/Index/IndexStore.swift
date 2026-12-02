import Foundation
import GRDB
import CullKitCore

/// The persistent index. All methods are synchronous and safe to call from any thread.
final class IndexStore: @unchecked Sendable {
    private let db: DatabaseQueue

    init(inMemory: Bool = false) throws {
        if inMemory {
            db = try DatabaseQueue()
        } else {
            let folder = try FileManager.default.url(
                for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            db = try DatabaseQueue(path: folder.appendingPathComponent("index.sqlite").path)
        }
        try Self.migrator.migrate(db)
    }

    private static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1") { db in
            try db.create(table: "photo") { t in
                t.primaryKey("id", .text)
                t.column("captureDate", .datetime)
                t.column("pixelWidth", .integer).notNull()
                t.column("pixelHeight", .integer).notNull()
                t.column("isScreenshot", .boolean).notNull()
                t.column("isFavorite", .boolean).notNull()
                t.column("burstID", .text)
                t.column("firstSeen", .datetime).notNull()

                t.column("stage2Version", .integer).notNull().defaults(to: 0)
                t.column("aestheticsScore", .double)
                t.column("isUtility", .boolean)
                t.column("ocrText", .text)
                t.column("stage2Error", .text)
                t.column("duplicateClusterID", .text)
                t.column("isBestOfCluster", .boolean).notNull().defaults(to: true)

                t.column("stage3Version", .integer).notNull().defaults(to: 0)
                t.column("caption", .text)
                t.column("topic", .text)
                t.column("kind", .text)
                t.column("lastingValue", .integer)
                t.column("hasUsefulInfo", .boolean).notNull().defaults(to: false)
                t.column("usefulInfo", .text)
                t.column("reason", .text)
                t.column("stage3Error", .text)
                t.column("stage3Seconds", .double)
                t.column("inheritedFrom", .text)

                t.column("groupKey", .text)
                t.column("decision", .text)
                t.column("decidedAt", .datetime)
                t.column("notedAt", .datetime)
            }
            try db.create(index: "photo_on_decision", on: "photo", columns: ["decision"])
            try db.create(table: "feature") { t in
                t.primaryKey("photoID", .text).references("photo", onDelete: .cascade)
                t.column("vector", .blob).notNull()
            }
        }
        return migrator
    }

    // MARK: Stage 1

    /// Inserts new photos and refreshes metadata of known ones, leaving analysis untouched.
    /// - Returns: how many photos were new.
    @discardableResult
    func upsert(_ assets: [AssetMetadata]) throws -> Int {
        try db.write { db in
            var inserted = 0
            let now = Date()
            for asset in assets {
                if var existing = try PhotoRecord.fetchOne(db, key: asset.id) {
                    guard existing.isFavorite != asset.isFavorite || existing.captureDate != asset.captureDate
                    else { continue }
                    existing.isFavorite = asset.isFavorite
                    existing.captureDate = asset.captureDate
                    try existing.update(db)
                } else {
                    try PhotoRecord(
                        id: asset.id, captureDate: asset.captureDate,
                        pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight,
                        isScreenshot: asset.isScreenshot, isFavorite: asset.isFavorite,
                        burstID: asset.burstID, firstSeen: now
                    ).insert(db)
                    inserted += 1
                }
            }
            return inserted
        }
    }

    // MARK: Stage 2

    func needingStage2(version: Int) throws -> [PhotoRecord] {
        try db.read { db in
            try PhotoRecord
                .filter(Column("stage2Version") != version && Column("decision") == nil)
                .order(Column("captureDate").desc)
                .fetchAll(db)
        }
    }

    func saveStage2(_ record: PhotoRecord, vector: [Float]?) throws {
        try db.write { db in
            try record.update(db)
            if let vector {
                let data = vector.withUnsafeBufferPointer { Data(buffer: $0) }
                try db.execute(
                    sql: "INSERT OR REPLACE INTO feature (photoID, vector) VALUES (?, ?)",
                    arguments: [record.id, data])
            }
        }
    }

    /// Feature prints of every undecided photo, for near-duplicate clustering.
    func shotFeatures() throws -> [ShotFeatures] {
        try db.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT photo.id, photo.captureDate, feature.vector
                FROM photo JOIN feature ON feature.photoID = photo.id
                WHERE photo.decision IS NULL
                """)
            return rows.map { row in
                let data: Data = row["vector"]
                var vector = [Float](repeating: 0, count: data.count / MemoryLayout<Float>.size)
                _ = vector.withUnsafeMutableBufferPointer { data.copyBytes(to: $0) }
                let id: String = row["id"]
                let captureDate: Date? = row["captureDate"]
                return ShotFeatures(id: id, captureDate: captureDate, vector: vector)
            }
        }
    }

    /// Replaces all near-duplicate cluster assignments among undecided photos.
    func applyClusters(_ clusters: [(members: [String], best: String)]) throws {
        try db.write { db in
            try db.execute(sql: """
                UPDATE photo SET duplicateClusterID = NULL, isBestOfCluster = 1 WHERE decision IS NULL
                """)
            for cluster in clusters {
                for member in cluster.members {
                    try db.execute(
                        sql: "UPDATE photo SET duplicateClusterID = ?, isBestOfCluster = ? WHERE id = ?",
                        arguments: [cluster.best, member == cluster.best, member])
                }
            }
        }
    }

    func undecided(ids: Set<String>) throws -> [PhotoRecord] {
        try db.read { db in
            try PhotoRecord.filter(Column("decision") == nil).fetchAll(db).filter { ids.contains($0.id) }
        }
    }

    // MARK: Stage 3

    /// Undecided photos that still need the model: best shots only, features already computed.
    func needingStage3(version: Int, featuresVersion: Int) throws -> [PhotoRecord] {
        try db.read { db in
            try PhotoRecord
                .filter(Column("decision") == nil
                    && Column("isBestOfCluster") == true
                    && Column("stage2Version") == featuresVersion
                    && (Column("stage3Version") != version || Column("inheritedFrom") != nil))
                .order(Column("captureDate").desc)
                .fetchAll(db)
        }
    }

    func save(_ record: PhotoRecord) throws {
        try db.write { db in try record.update(db) }
    }

    /// Copies each best shot's verdict onto the other members of its cluster.
    func propagateVerdicts(version: Int) throws {
        try db.write { db in
            let followers = try PhotoRecord
                .filter(Column("decision") == nil
                    && Column("isBestOfCluster") == false
                    && Column("duplicateClusterID") != nil)
                .fetchAll(db)
            var bestCache: [String: PhotoRecord?] = [:]
            for var follower in followers {
                guard let bestID = follower.duplicateClusterID else { continue }
                // A follower analyzed in its own right keeps its verdict.
                if follower.stage3Version == version, follower.inheritedFrom == nil { continue }
                if bestCache[bestID] == nil {
                    bestCache[bestID] = .some(try PhotoRecord.fetchOne(db, key: bestID))
                }
                guard let best = bestCache[bestID] ?? nil, best.stage3Version == version,
                      best.inheritedFrom == nil
                else { continue }
                follower.stage3Version = version
                follower.caption = best.caption
                follower.topic = best.topic
                follower.kind = best.kind
                follower.lastingValue = best.lastingValue
                follower.hasUsefulInfo = best.hasUsefulInfo
                follower.usefulInfo = best.usefulInfo
                follower.reason = best.reason
                follower.stage3Error = best.stage3Error
                follower.stage3Seconds = nil
                follower.inheritedFrom = bestID
                try follower.update(db)
            }
        }
    }

    /// How often each topic has been assigned, most frequent first.
    func topicCounts() throws -> [String: Int] {
        try db.read { db in
            let rows = try Row.fetchAll(db, sql: """
                SELECT topic, COUNT(*) AS n FROM photo
                WHERE topic IS NOT NULL AND inheritedFrom IS NULL GROUP BY topic
                """)
            var counts: [String: Int] = [:]
            for row in rows {
                let topic: String = row["topic"]
                let n: Int = row["n"]
                counts[topic] = n
            }
            return counts
        }
    }

    // MARK: Grouping and decisions

    /// Undecided photos the model has looked at (successfully or not).
    func reviewable(version: Int) throws -> [PhotoRecord] {
        try db.read { db in
            try PhotoRecord
                .filter(Column("decision") == nil && Column("stage3Version") == version)
                .order(Column("captureDate").desc)
                .fetchAll(db)
        }
    }

    func setGroupKeys(_ keys: [String: String]) throws {
        try db.write { db in
            try db.execute(sql: "UPDATE photo SET groupKey = NULL WHERE decision IS NULL")
            for (id, key) in keys {
                try db.execute(sql: "UPDATE photo SET groupKey = ? WHERE id = ?", arguments: [key, id])
            }
        }
    }

    func grouped() throws -> [PhotoRecord] {
        try db.read { db in
            try PhotoRecord
                .filter(Column("decision") == nil && Column("groupKey") != nil)
                .order(Column("captureDate").desc)
                .fetchAll(db)
        }
    }

    func mark(_ ids: [String], as decision: Decision) throws {
        guard !ids.isEmpty else { return }
        try db.write { db in
            let now = Date()
            for id in ids {
                try db.execute(
                    sql: "UPDATE photo SET decision = ?, decidedAt = ? WHERE id = ?",
                    arguments: [decision.rawValue, now, id])
            }
        }
    }

    func markNoted(_ ids: [String]) throws {
        try db.write { db in
            let now = Date()
            for id in ids {
                try db.execute(sql: "UPDATE photo SET notedAt = ? WHERE id = ?", arguments: [now, id])
            }
        }
    }

    func stats(stage2Version: Int, stage3Version: Int) throws -> IndexStats {
        try db.read { db in
            var stats = IndexStats()
            func count(_ condition: String, _ arguments: StatementArguments = []) throws -> Int {
                try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM photo WHERE \(condition)", arguments: arguments) ?? 0
            }
            stats.total = try count("decision IS NOT 'missing'")
            stats.withFeatures = try count("decision IS NULL AND stage2Version = ?", [stage2Version])
            stats.analyzed = try count("decision IS NULL AND stage3Version = ? AND stage3Error IS NULL", [stage3Version])
            stats.failed = try count("decision IS NULL AND stage3Version = ? AND stage3Error IS NOT NULL", [stage3Version])
            stats.waiting = try count("decision IS NULL AND stage3Version != ?", [stage3Version])
            stats.kept = try count("decision = 'kept'")
            stats.discarded = try count("decision = 'discarded'")
            stats.noted = try count("notedAt IS NOT NULL")
            stats.averageModelSeconds = try Double.fetchOne(
                db, sql: "SELECT AVG(stage3Seconds) FROM photo WHERE stage3Seconds IS NOT NULL")
            return stats
        }
    }

    /// Why photos were skipped, most common reason first: Vision failures and model refusals.
    func skipReasons(stage2Version: Int, stage3Version: Int) throws -> [(stage: String, reason: String, count: Int)] {
        try db.read { db in
            var reasons: [(stage: String, reason: String, count: Int)] = []
            let queries = [
                ("Vision", "stage2Error", "stage2Version", stage2Version),
                ("Model", "stage3Error", "stage3Version", stage3Version),
            ]
            for (stage, column, versionColumn, version) in queries {
                let rows = try Row.fetchAll(db, sql: """
                    SELECT \(column) AS reason, COUNT(*) AS n FROM photo
                    WHERE decision IS NULL AND \(column) IS NOT NULL AND \(versionColumn) = ?
                      AND inheritedFrom IS NULL
                    GROUP BY \(column) ORDER BY n DESC
                    """, arguments: [version])
                for row in rows {
                    let reason: String = row["reason"]
                    let count: Int = row["n"]
                    reasons.append((stage, reason, count))
                }
            }
            return reasons
        }
    }

    /// Forgets every model verdict so the next scan asks the model again. Decisions are kept.
    func resetVerdicts() throws {
        try db.write { db in
            try db.execute(sql: "UPDATE photo SET stage3Version = 0, groupKey = NULL WHERE decision IS NULL")
        }
    }
}
