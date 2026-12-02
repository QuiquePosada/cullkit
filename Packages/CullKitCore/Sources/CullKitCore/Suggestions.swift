import Foundation

/// A named set of thresholds. Changing profile changes suggestions, never analysis.
public struct Profile: Sendable, Identifiable, Hashable {
    public var id: String
    public var title: String
    /// A member counts as disposable at or below this lasting value (1–5).
    public var disposableAtOrBelow: Int
    /// Share of disposable members needed to suggest discarding the group.
    public var discardShare: Double
    /// Share of members with information worth saving needed to suggest taking notes.
    public var noteShare: Double
    /// A member counts as valuable at or above this lasting value.
    public var valuableAtOrAbove: Int
    /// Share of valuable members needed to suggest keeping the group.
    public var keepShare: Double
    /// A single valuable member blocks a discard suggestion when true.
    public var anyValuableBlocksDiscard: Bool

    public static let conservative = Profile(
        id: "conservative", title: "Conservative",
        disposableAtOrBelow: 1, discardShare: 0.9, noteShare: 0.3,
        valuableAtOrAbove: 4, keepShare: 0.5, anyValuableBlocksDiscard: true)

    public static let balanced = Profile(
        id: "balanced", title: "Balanced",
        disposableAtOrBelow: 2, discardShare: 0.8, noteShare: 0.4,
        valuableAtOrAbove: 4, keepShare: 0.6, anyValuableBlocksDiscard: true)

    public static let aggressive = Profile(
        id: "aggressive", title: "Aggressive",
        disposableAtOrBelow: 2, discardShare: 0.6, noteShare: 0.5,
        valuableAtOrAbove: 5, keepShare: 0.7, anyValuableBlocksDiscard: false)

    public static let all: [Profile] = [.conservative, .balanced, .aggressive]

    public static func named(_ id: String) -> Profile {
        all.first { $0.id == id } ?? .conservative
    }
}

public enum SuggestedAction: String, Sendable, CaseIterable {
    case takeNotes
    case discard
    case review
    case keep
}

/// The fields of one group member that suggestions are computed from.
public struct MemberVerdict: Sendable {
    public var lastingValue: Int?
    public var hasUsefulInfo: Bool
    public var isFavorite: Bool

    public init(lastingValue: Int?, hasUsefulInfo: Bool, isFavorite: Bool) {
        self.lastingValue = lastingValue
        self.hasUsefulInfo = hasUsefulInfo
        self.isFavorite = isFavorite
    }
}

public struct GroupSuggestion: Sendable, Equatable {
    public var action: SuggestedAction
    public var reason: String
}

public enum GroupSuggester {
    public static func suggest(for members: [MemberVerdict], profile: Profile) -> GroupSuggestion {
        let total = members.count
        let judged = members.filter { $0.lastingValue != nil }
        guard total > 0, !judged.isEmpty else {
            return GroupSuggestion(action: .review, reason: "The model could not assess these photos, so decide by eye.")
        }

        let favorites = members.filter(\.isFavorite).count
        let disposable = judged.filter { $0.lastingValue! <= profile.disposableAtOrBelow && !$0.isFavorite }.count
        let valuable = judged.filter { $0.lastingValue! >= profile.valuableAtOrAbove || $0.isFavorite }.count
        let withInfo = members.filter(\.hasUsefulInfo).count
        let average = Double(judged.reduce(0) { $0 + $1.lastingValue! }) / Double(judged.count)
        let averageText = String(format: "%.1f", average)
        let count = Double(judged.count)

        if Double(withInfo) / Double(total) >= profile.noteShare {
            return GroupSuggestion(
                action: .takeNotes,
                reason: "\(withInfo) of \(total) contain information worth saving as a note.")
        }
        if Double(valuable) / count >= profile.keepShare {
            var reason = "\(valuable) of \(judged.count) look worth keeping (average value \(averageText)/5)."
            if favorites > 0 { reason += " \(favorites) marked as favorite." }
            return GroupSuggestion(action: .keep, reason: reason)
        }
        let blocked = profile.anyValuableBlocksDiscard && valuable > 0
        if Double(disposable) / count >= profile.discardShare, !blocked {
            return GroupSuggestion(
                action: .discard,
                reason: "\(disposable) of \(judged.count) look disposable (average value \(averageText)/5); \(withInfo) contain information worth saving.")
        }
        var reason = "Mixed: \(disposable) disposable, \(valuable) worth keeping, \(withInfo) with information (average value \(averageText)/5)."
        if blocked, Double(disposable) / count >= profile.discardShare {
            reason = "Mostly disposable, but \(valuable) look worth keeping, so check before discarding."
        }
        return GroupSuggestion(action: .review, reason: reason)
    }
}
