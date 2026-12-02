import CoreGraphics
import Foundation
import FoundationModels

@Generable
enum ImageKind {
    case personalPhoto
    case screenshot
    case document
    case meme
    case artwork
    case other

    var label: String {
        switch self {
        case .personalPhoto: return "personal photo"
        case .screenshot: return "screenshot"
        case .document: return "document"
        case .meme: return "meme"
        case .artwork: return "artwork"
        case .other: return "other"
        }
    }
}

// Properties are generated in declaration order: the caption grounds the topic, and the reason
// comes before the score so the score follows from it.
@Generable(description: "Assessment of one image from a personal photo library")
struct InsightOutput {
    @Guide(description: "One plain sentence describing what the image shows")
    var caption: String

    @Guide(description: "General subject in two or three lowercase words, plural where natural, such as 'rocket launches', 'video games', 'restaurant menus', 'family portraits'")
    var topic: String

    var kind: ImageKind

    @Guide(description: "True only if the image contains concrete information worth saving as text: facts, instructions, addresses, dates, codes, lists, recommendations")
    var hasUsefulInfo: Bool

    @Guide(description: "That information in one or two sentences, or an empty string if there is none")
    var usefulInfo: String

    @Guide(description: "Why the owner would or would not miss this image if it were deleted, in under fifteen words")
    var reason: String

    @Guide(description: "1 means disposable, 3 means unsure, 5 means an irreplaceable personal memory", .range(1...5))
    var lastingValue: Int
}

/// Stage 3 on Apple's on-device model. Every photo gets a fresh session: the context window is
/// small (4096 tokens) and one photo's verdict must not colour the next.
struct FoundationModelsJudge: PhotoJudge {
    let name = "Apple on-device model"
    let version = 1

    private static let analysisInstructions = """
        You help someone clean up their personal photo library. For each image you judge what it \
        shows, what general topic it belongs to, whether it holds information worth saving as a \
        text note, and how much the owner would miss it if it were deleted. Photos of people, \
        pets, trips and personal moments have high lasting value. Screenshots, memes, forwarded \
        images, receipts and blurry or accidental shots usually have low lasting value, even when \
        they hold useful information. Answer in English.
        """

    private static let noteInstructions = """
        You turn material from a group of saved images into a concise note. Keep only concrete, \
        reusable information: facts, names, dates, numbers, links, steps, recommendations. Merge \
        repeated items. Use short Markdown bullet points, under brief headings when that helps. \
        Do not describe the images, do not invent details, and write in the language of the \
        source material.
        """

    var availability: JudgeAvailability {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .ready
        case .unavailable(.deviceNotEligible):
            return .unavailable("This device does not support Apple Intelligence.")
        case .unavailable(.appleIntelligenceNotEnabled):
            return .unavailable("Apple Intelligence is turned off. Turn it on in Settings › Apple Intelligence & Siri.")
        case .unavailable(.modelNotReady):
            return .unavailable("The on-device model is still downloading or preparing. Try again later.")
        case .unavailable:
            return .unavailable("The on-device model is unavailable.")
        }
    }

    // MARK: Per-photo verdict

    func analyze(_ image: CGImage, context: PhotoContext) async throws -> PhotoInsight {
        do {
            return try await analyze(image, details: Self.details(for: context, includeText: true))
        } catch let error as LanguageModelError {
            guard case .contextSizeExceeded = error else { throw Self.mapped(error) }
            // The extracted text pushed the prompt over the window; the image alone still fits.
            return try await mapErrors {
                try await analyze(image, details: Self.details(for: context, includeText: false))
            }
        } catch {
            throw Self.mapped(error)
        }
    }

    private func analyze(_ image: CGImage, details: String) async throws -> PhotoInsight {
        let session = LanguageModelSession(instructions: Self.analysisInstructions)
        let response = try await session.respond(
            generating: InsightOutput.self,
            options: GenerationOptions(samplingMode: .greedy)
        ) {
            details
            Attachment(image)
        }
        let output = response.content
        let info = output.usefulInfo.trimmingCharacters(in: .whitespacesAndNewlines)
        return PhotoInsight(
            caption: output.caption.trimmingCharacters(in: .whitespacesAndNewlines),
            topic: output.topic.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: output.kind.label,
            hasUsefulInfo: output.hasUsefulInfo && !info.isEmpty,
            usefulInfo: info.isEmpty ? nil : info,
            reason: output.reason.trimmingCharacters(in: .whitespacesAndNewlines),
            lastingValue: min(5, max(1, output.lastingValue)))
    }

    private static func details(for context: PhotoContext, includeText: Bool) -> String {
        var lines = ["Assess this image."]
        if context.isScreenshot { lines.append("It is a screenshot.") }
        if let date = context.captureDate {
            let months = Calendar.current.dateComponents([.month], from: date, to: Date()).month ?? 0
            if months >= 1 { lines.append("It was saved about \(months) month\(months == 1 ? "" : "s") ago.") }
        }
        if !context.knownTopics.isEmpty {
            lines.append("Topics already in use: \(context.knownTopics.joined(separator: ", ")). Reuse one of them if it fits; otherwise name a new topic.")
        }
        if includeText, let text = context.ocrText, !text.isEmpty {
            lines.append("Text found in the image:\n\(text.prefix(600))")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Note drafts

    func draftNote(title: String, sources: [NoteSource]) async throws -> String {
        let entries = sources.compactMap(Self.entry(for:))
        guard !entries.isEmpty else { return "# \(title)\n\nNothing worth noting was found in these images." }
        var sections: [String] = []
        for chunk in Self.chunks(of: entries, budget: 4500) {
            sections.append(contentsOf: try await mapErrors { try await summarize(chunk, title: title) })
        }
        return "# \(title)\n\n" + sections.joined(separator: "\n\n")
    }

    /// Summarizes one chunk; if it still overflows the context window, splits it and retries.
    private func summarize(_ entries: [String], title: String) async throws -> [String] {
        let session = LanguageModelSession(instructions: Self.noteInstructions)
        let prompt = "Topic: \(title)\n\nMaterial from \(entries.count) images:\n\n" + entries.joined(separator: "\n\n")
        do {
            let text = try await session.respond(to: prompt).content
            return [text.trimmingCharacters(in: .whitespacesAndNewlines)]
        } catch let error as LanguageModelError {
            guard case .contextSizeExceeded = error else { throw error }
            if entries.count == 1 {
                guard entries[0].count > 200 else { throw error }
                return try await summarize([String(entries[0].prefix(entries[0].count / 2))], title: title)
            }
            let middle = entries.count / 2
            let first = try await summarize(Array(entries[..<middle]), title: title)
            let second = try await summarize(Array(entries[middle...]), title: title)
            return first + second
        }
    }

    private static func entry(for source: NoteSource) -> String? {
        var parts: [String] = []
        if let info = source.usefulInfo, !info.isEmpty { parts.append("Key information: \(info)") }
        if let text = source.ocrText, !text.isEmpty { parts.append("Text in image: \(text.prefix(700))") }
        if parts.isEmpty { return nil }
        if let caption = source.caption, !caption.isEmpty { parts.insert("Image: \(caption)", at: 0) }
        return parts.joined(separator: "\n")
    }

    private static func chunks(of entries: [String], budget: Int) -> [[String]] {
        var result: [[String]] = []
        var current: [String] = []
        var size = 0
        for entry in entries {
            if !current.isEmpty, size + entry.count > budget {
                result.append(current)
                current = []
                size = 0
            }
            current.append(entry)
            size += entry.count
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    // MARK: Errors

    private func mapErrors<T>(_ work: () async throws -> T) async throws -> T {
        do { return try await work() } catch { throw Self.mapped(error) }
    }

    /// Sorts model failures into "skip this photo", "stop the scan" and "not sure yet".
    private static func mapped(_ error: Error) -> Error {
        if error is CancellationError || error is JudgeError { return error }
        if let error = error as? LanguageModelError {
            switch error {
            case .guardrailViolation:
                return JudgeError.skipped("Blocked by the model's safety guardrails.")
            case .refusal:
                return JudgeError.skipped("The model declined to assess this image.")
            case .contextSizeExceeded:
                return JudgeError.skipped("Too much content for the model's context window.")
            case .unsupportedTranscriptContent, .unsupportedCapability:
                return JudgeError.skipped("The model cannot process this image.")
            case .unsupportedLanguageOrLocale:
                return JudgeError.skipped("The model does not support this language.")
            case .timeout:
                return JudgeError.skipped("The model timed out.")
            case .rateLimited:
                return JudgeError.paused("The system is limiting model requests right now. Keep the app open in the foreground and try again in a few minutes.")
            default:
                return JudgeError.unexpected(error.localizedDescription)
            }
        }
        if error is SystemLanguageModel.Error {
            return JudgeError.paused("The on-device model is not ready: \(error.localizedDescription)")
        }
        return JudgeError.unexpected(error.localizedDescription)
    }
}
