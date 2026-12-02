import Foundation

/// A photo as the near-duplicate clusterer sees it.
public struct ShotFeatures: Sendable {
    public var id: String
    public var captureDate: Date?
    public var vector: [Float]

    public init(id: String, captureDate: Date?, vector: [Float]) {
        self.id = id
        self.captureDate = captureDate
        self.vector = vector
    }
}

public enum Clustering {
    /// Groups shots that look alike and were taken close together in time.
    ///
    /// Shots are ordered by capture date and each is compared only with the shots that follow it
    /// inside `timeWindow`, so cost grows with burst size rather than library size. Links are
    /// transitive: A~B and B~C puts all three in one cluster.
    ///
    /// - Returns: clusters with two or more members, each in capture order.
    public static func nearDuplicates(
        _ shots: [ShotFeatures],
        maxDistance: Float,
        timeWindow: TimeInterval
    ) -> [[String]] {
        let dated = shots
            .filter { $0.captureDate != nil && !$0.vector.isEmpty }
            .sorted { ($0.captureDate!, $0.id) < ($1.captureDate!, $1.id) }
        guard dated.count > 1 else { return [] }

        var parent = Array(0..<dated.count)
        func find(_ i: Int) -> Int {
            var root = i
            while parent[root] != root { root = parent[root] }
            var node = i
            while parent[node] != root {
                let next = parent[node]
                parent[node] = root
                node = next
            }
            return root
        }

        for i in 0..<dated.count {
            var j = i + 1
            while j < dated.count,
                  dated[j].captureDate!.timeIntervalSince(dated[i].captureDate!) <= timeWindow {
                if VectorMath.euclidean(dated[i].vector, dated[j].vector) <= maxDistance {
                    let a = find(i), b = find(j)
                    if a != b { parent[max(a, b)] = min(a, b) }
                }
                j += 1
            }
        }

        var byRoot: [Int: [String]] = [:]
        for i in 0..<dated.count {
            byRoot[find(i), default: []].append(dated[i].id)
        }
        return byRoot
            .filter { $0.value.count > 1 }
            .sorted { $0.key < $1.key }
            .map(\.value)
    }

    /// Leader clustering: items are visited in the given order; each joins the nearest existing
    /// leader within `maxDistance`, otherwise it becomes a leader itself.
    ///
    /// Unlike single-linkage, membership is always measured against the leader, so a chain of
    /// loosely related items cannot snowball into one giant cluster. Pass items most important
    /// first: leaders name their cluster.
    ///
    /// - Returns: for each input index, the index of its leader (a leader maps to itself).
    public static func leaders(
        vectors: [[Float]?],
        maxDistance: Float
    ) -> [Int] {
        var leaderIndices: [Int] = []
        var assignment = Array(0..<vectors.count)
        for (i, vector) in vectors.enumerated() {
            guard let vector else {
                // No embedding: stays its own cluster.
                continue
            }
            var best: (index: Int, distance: Float)?
            for leader in leaderIndices {
                guard let leaderVector = vectors[leader] else { continue }
                let d = VectorMath.cosineDistance(vector, leaderVector)
                if d <= maxDistance, d < (best?.distance ?? .greatestFiniteMagnitude) {
                    best = (leader, d)
                }
            }
            if let best {
                assignment[i] = best.index
            } else {
                leaderIndices.append(i)
            }
        }
        return assignment
    }
}
