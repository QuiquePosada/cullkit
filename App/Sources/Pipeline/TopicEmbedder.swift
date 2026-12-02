import NaturalLanguage

/// Sentence embeddings for topic wordings, from Apple's on-device NaturalLanguage framework.
/// The model writes topics in English, so the English embedding is used.
struct TopicEmbedder {
    private let embedding = NLEmbedding.sentenceEmbedding(for: .english)

    var isAvailable: Bool { embedding != nil }

    func vector(for topic: String) -> [Float]? {
        embedding?.vector(for: topic)?.map { Float($0) }
    }
}
