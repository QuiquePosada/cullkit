import CoreGraphics
import Foundation

/// What the judge is told about a photo besides the pixels.
struct PhotoContext: Sendable {
    var isScreenshot: Bool
    var captureDate: Date?
    var ocrText: String?
    /// Topics already in use, most frequent first, so the model reuses wording.
    var knownTopics: [String]
}

/// The verdict stored in the index for one photo.
struct PhotoInsight: Sendable {
    var caption: String
    var topic: String
    var kind: String
    var hasUsefulInfo: Bool
    var usefulInfo: String?
    var reason: String
    var lastingValue: Int
}

/// What a note draft is built from. Text only: no pixels are involved.
struct NoteSource: Sendable {
    var caption: String?
    var usefulInfo: String?
    var ocrText: String?
}

enum JudgeAvailability: Equatable, Sendable {
    case ready
    case unavailable(String)
}

enum JudgeError: LocalizedError {
    /// The model would not or could not judge this photo. Record it and move on.
    case skipped(String)
    /// The model cannot be used right now. Stop the scan and tell the user.
    case paused(String)
    /// A failure nobody planned for. One is treated like a skip; several in a row mean the
    /// model itself is not working, so the scan stops and those photos are retried later.
    case unexpected(String)

    var errorDescription: String? {
        switch self {
        case .skipped(let why), .paused(let why), .unexpected(let why): return why
        }
    }
}

/// Stage 3 behind one interface. Apple's on-device model is the only real implementation for
/// now; another provider only has to conform to this protocol.
protocol PhotoJudge: Sendable {
    var name: String { get }
    /// Bump when prompts or output change so Stage 3 results are recomputed.
    var version: Int { get }
    var availability: JudgeAvailability { get }

    func analyze(_ image: CGImage, context: PhotoContext) async throws -> PhotoInsight
    func draftNote(title: String, sources: [NoteSource]) async throws -> String
}

/// Stand-in for the simulator, where the on-device model does not exist. Lets the rest of the
/// app be exercised; its verdicts mean nothing.
struct PlaceholderJudge: PhotoJudge {
    let name = "Placeholder (no model)"
    let version = 1
    let availability = JudgeAvailability.ready

    func analyze(_ image: CGImage, context: PhotoContext) async throws -> PhotoInsight {
        try await Task.sleep(for: .milliseconds(150))
        let hasText = !(context.ocrText ?? "").isEmpty
        return PhotoInsight(
            caption: context.isScreenshot ? "A screenshot." : "A photo.",
            topic: context.isScreenshot ? "screenshots" : (image.width > image.height ? "landscape photos" : "portrait photos"),
            kind: context.isScreenshot ? "screenshot" : "personal photo",
            hasUsefulInfo: hasText,
            usefulInfo: hasText ? String((context.ocrText ?? "").prefix(120)) : nil,
            reason: "Placeholder verdict; no model was used.",
            lastingValue: context.isScreenshot ? 1 : 4)
    }

    func draftNote(title: String, sources: [NoteSource]) async throws -> String {
        let lines = sources.compactMap { $0.usefulInfo ?? $0.caption }.map { "- \($0)" }
        return "# \(title)\n\n" + lines.joined(separator: "\n")
    }
}
