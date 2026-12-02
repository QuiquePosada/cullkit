import Foundation

public enum TopicNormalizer {
    /// Lowercases, strips punctuation and collapses whitespace so "Rocket Launches." and
    /// "rocket  launches" count as one topic. Returns nil when nothing usable is left.
    public static func normalize(_ raw: String) -> String? {
        let lowered = raw.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        let cleaned = lowered.unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) ? Character(scalar) : " "
        }
        let words = String(cleaned).split(separator: " ").prefix(5)
        guard !words.isEmpty else { return nil }
        return words.joined(separator: " ")
    }

    public static func displayTitle(_ normalized: String) -> String {
        guard let first = normalized.first else { return normalized }
        return first.uppercased() + normalized.dropFirst()
    }
}

/// One photo's topic as assigned by the model, plus what is needed for catch-all bucketing.
public struct TopicAssignment: Sendable {
    public var photoID: String
    public var rawTopic: String?
    public var isScreenshot: Bool

    public init(photoID: String, rawTopic: String?, isScreenshot: Bool) {
        self.photoID = photoID
        self.rawTopic = rawTopic
        self.isScreenshot = isScreenshot
    }
}

public enum TopicGrouping {
    public static let otherScreenshotsKey = "other screenshots"
    public static let otherPhotosKey = "other photos"

    /// Assigns every photo a group key.
    ///
    /// 1. Topics are normalized and counted.
    /// 2. Distinct topics are merged by embedding similarity, most frequent first, so the most
    ///    common wording names the group.
    /// 3. Groups smaller than `minimumGroupSize` fall into a catch-all group.
    ///
    /// - Parameter embed: returns a sentence embedding for a topic, or nil if unavailable, in
    ///   which case that topic only merges with identical wording.
    public static func assign(
        _ items: [TopicAssignment],
        mergeDistance: Float,
        minimumGroupSize: Int,
        embed: (String) -> [Float]?
    ) -> [String: String] {
        var normalizedByPhoto: [String: String] = [:]
        var counts: [String: Int] = [:]
        for item in items {
            guard let raw = item.rawTopic, let topic = TopicNormalizer.normalize(raw) else { continue }
            normalizedByPhoto[item.photoID] = topic
            counts[topic, default: 0] += 1
        }

        let ordered = counts.keys.sorted { a, b in
            counts[a]! != counts[b]! ? counts[a]! > counts[b]! : a < b
        }
        let leaderOf = Clustering.leaders(vectors: ordered.map(embed), maxDistance: mergeDistance)
        var canonical: [String: String] = [:]
        var groupSizes: [String: Int] = [:]
        for (index, topic) in ordered.enumerated() {
            let leader = ordered[leaderOf[index]]
            canonical[topic] = leader
            groupSizes[leader, default: 0] += counts[topic]!
        }

        var result: [String: String] = [:]
        for item in items {
            let fallback = item.isScreenshot ? otherScreenshotsKey : otherPhotosKey
            if let topic = normalizedByPhoto[item.photoID],
               let leader = canonical[topic],
               groupSizes[leader]! >= minimumGroupSize {
                result[item.photoID] = leader
            } else {
                result[item.photoID] = fallback
            }
        }
        return result
    }
}
