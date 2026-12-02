import XCTest
@testable import CullKitCore

final class ClusteringTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)

    private func shot(_ id: String, at offset: TimeInterval, _ vector: [Float]) -> ShotFeatures {
        ShotFeatures(id: id, captureDate: start.addingTimeInterval(offset), vector: vector)
    }

    func testBurstIsClusteredAndUnrelatedShotIsNot() {
        let shots = [
            shot("a", at: 0, [1, 0, 0]),
            shot("b", at: 2, [0.98, 0.05, 0]),
            shot("c", at: 4, [0.97, 0.08, 0]),
            shot("d", at: 6, [0, 1, 0]),
        ]
        let clusters = Clustering.nearDuplicates(shots, maxDistance: 0.2, timeWindow: 60)
        XCTAssertEqual(clusters, [["a", "b", "c"]])
    }

    func testIdenticalShotsFarApartInTimeAreNotClustered() {
        let shots = [shot("a", at: 0, [1, 0]), shot("b", at: 3600, [1, 0])]
        XCTAssertTrue(Clustering.nearDuplicates(shots, maxDistance: 0.2, timeWindow: 300).isEmpty)
    }

    func testLinksAreTransitive() {
        let shots = [
            shot("a", at: 0, [0.0, 0]),
            shot("b", at: 1, [0.15, 0]),
            shot("c", at: 2, [0.30, 0]),
        ]
        let clusters = Clustering.nearDuplicates(shots, maxDistance: 0.2, timeWindow: 60)
        XCTAssertEqual(clusters, [["a", "b", "c"]])
    }

    func testShotsWithoutDateOrVectorAreIgnored() {
        let shots = [
            ShotFeatures(id: "a", captureDate: nil, vector: [1, 0]),
            shot("b", at: 0, []),
            shot("c", at: 1, [1, 0]),
        ]
        XCTAssertTrue(Clustering.nearDuplicates(shots, maxDistance: 0.2, timeWindow: 60).isEmpty)
    }

    func testLeaderClusteringDoesNotChain() {
        // b is near a, c is near b but not near a: c must not join a's cluster.
        let a: [Float] = [1, 0]
        let b: [Float] = [0.9, 0.436]
        let c: [Float] = [0.62, 0.785]
        let leaders = Clustering.leaders(vectors: [a, b, c], maxDistance: 0.12)
        XCTAssertEqual(leaders, [0, 0, 2])
    }

    func testLeaderClusteringKeepsItemsWithoutEmbeddingApart() {
        let leaders = Clustering.leaders(vectors: [[1, 0], nil, [1, 0]], maxDistance: 0.1)
        XCTAssertEqual(leaders, [0, 1, 0])
    }
}

final class BestShotTests: XCTestCase {
    func testFavoriteWinsOverScore() {
        let best = BestShot.pick([
            ShotQuality(id: "sharp", isFavorite: false, aestheticsScore: 0.9, pixelCount: 100, captureDate: nil),
            ShotQuality(id: "loved", isFavorite: true, aestheticsScore: 0.1, pixelCount: 100, captureDate: nil),
        ])
        XCTAssertEqual(best, "loved")
    }

    func testHigherScoreThenResolutionThenEarliest() {
        let early = Date(timeIntervalSince1970: 10), late = Date(timeIntervalSince1970: 20)
        XCTAssertEqual(BestShot.pick([
            ShotQuality(id: "low", isFavorite: false, aestheticsScore: 0.2, pixelCount: 900, captureDate: early),
            ShotQuality(id: "high", isFavorite: false, aestheticsScore: 0.6, pixelCount: 100, captureDate: late),
        ]), "high")
        XCTAssertEqual(BestShot.pick([
            ShotQuality(id: "small", isFavorite: false, aestheticsScore: 0.5, pixelCount: 100, captureDate: early),
            ShotQuality(id: "big", isFavorite: false, aestheticsScore: 0.51, pixelCount: 900, captureDate: late),
        ]), "big")
        XCTAssertEqual(BestShot.pick([
            ShotQuality(id: "second", isFavorite: false, aestheticsScore: nil, pixelCount: 100, captureDate: late),
            ShotQuality(id: "first", isFavorite: false, aestheticsScore: nil, pixelCount: 100, captureDate: early),
        ]), "first")
        XCTAssertNil(BestShot.pick([]))
    }
}

final class TopicTests: XCTestCase {
    func testNormalize() {
        XCTAssertEqual(TopicNormalizer.normalize("  Rocket   Launches. "), "rocket launches")
        XCTAssertEqual(TopicNormalizer.normalize("Cafés & Menús"), "cafes menus")
        XCTAssertNil(TopicNormalizer.normalize(" -- "))
        XCTAssertEqual(TopicNormalizer.displayTitle("rocket launches"), "Rocket launches")
    }

    func testRelatedTopicsMergeUnderMostFrequentWording() {
        let vectors: [String: [Float]] = [
            "rocket launches": [1, 0],
            "space rockets": [0.98, 0.2],
            "video games": [0, 1],
        ]
        var items: [TopicAssignment] = []
        for i in 0..<5 { items.append(.init(photoID: "r\(i)", rawTopic: "Rocket launches", isScreenshot: false)) }
        for i in 0..<2 { items.append(.init(photoID: "s\(i)", rawTopic: "space rockets", isScreenshot: true)) }
        for i in 0..<3 { items.append(.init(photoID: "g\(i)", rawTopic: "Video Games", isScreenshot: true)) }

        let groups = TopicGrouping.assign(items, mergeDistance: 0.1, minimumGroupSize: 3) { vectors[$0] }
        XCTAssertEqual(groups["r0"], "rocket launches")
        XCTAssertEqual(groups["s1"], "rocket launches")
        XCTAssertEqual(groups["g2"], "video games")
    }

    func testSmallGroupsAndMissingTopicsFallIntoCatchAlls() {
        let items = [
            TopicAssignment(photoID: "a", rawTopic: "receipts", isScreenshot: true),
            TopicAssignment(photoID: "b", rawTopic: nil, isScreenshot: false),
            TopicAssignment(photoID: "c", rawTopic: "cats", isScreenshot: false),
            TopicAssignment(photoID: "d", rawTopic: "cats", isScreenshot: false),
        ]
        let groups = TopicGrouping.assign(items, mergeDistance: 0.1, minimumGroupSize: 2) { _ in nil }
        XCTAssertEqual(groups["a"], TopicGrouping.otherScreenshotsKey)
        XCTAssertEqual(groups["b"], TopicGrouping.otherPhotosKey)
        XCTAssertEqual(groups["c"], "cats")
        XCTAssertEqual(groups["d"], "cats")
    }
}

final class SuggestionTests: XCTestCase {
    private func members(values: [Int], info: Int = 0, favorites: Int = 0) -> [MemberVerdict] {
        values.enumerated().map { index, value in
            MemberVerdict(lastingValue: value, hasUsefulInfo: index < info, isFavorite: index < favorites)
        }
    }

    func testAllDisposableSuggestsDiscard() {
        let suggestion = GroupSuggester.suggest(for: members(values: [1, 1, 1, 1]), profile: .conservative)
        XCTAssertEqual(suggestion.action, .discard)
    }

    func testOneValuableMemberBlocksDiscardWhenConservative() {
        let values = [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 5]
        XCTAssertEqual(GroupSuggester.suggest(for: members(values: values), profile: .conservative).action, .review)
        XCTAssertEqual(GroupSuggester.suggest(for: members(values: values), profile: .aggressive).action, .discard)
    }

    func testFavoriteIsNeverCountedAsDisposable() {
        let suggestion = GroupSuggester.suggest(for: members(values: [1, 1, 1, 1], favorites: 1), profile: .balanced)
        XCTAssertNotEqual(suggestion.action, .discard)
    }

    func testInformationSuggestsNotes() {
        let suggestion = GroupSuggester.suggest(for: members(values: [1, 1, 2, 1], info: 2), profile: .conservative)
        XCTAssertEqual(suggestion.action, .takeNotes)
    }

    func testValuableGroupSuggestsKeep() {
        let suggestion = GroupSuggester.suggest(for: members(values: [5, 4, 4, 2]), profile: .conservative)
        XCTAssertEqual(suggestion.action, .keep)
    }

    func testUnanalyzedGroupNeedsReview() {
        let members = [MemberVerdict(lastingValue: nil, hasUsefulInfo: false, isFavorite: false)]
        XCTAssertEqual(GroupSuggester.suggest(for: members, profile: .aggressive).action, .review)
    }
}
