import Vision
import CoreGraphics

struct VisualFeatures {
    var featurePrint: [Float]
    var aestheticsScore: Double?
    var isUtility: Bool?
    var ocrText: String?
}

enum VisualAnalyzerError: LocalizedError {
    case noFeaturePrint

    var errorDescription: String? { "Vision produced no feature print for this image." }
}

/// Stage 2: everything Vision can tell us without a language model. Synchronous; call off the main thread.
enum VisualAnalyzer {
    static func analyze(_ image: CGImage, isScreenshot: Bool) throws -> VisualFeatures {
        let handler = VNImageRequestHandler(cgImage: image, options: [:])

        let printRequest = VNGenerateImageFeaturePrintRequest()
        try handler.perform([printRequest])
        guard let observation = printRequest.results?.first else { throw VisualAnalyzerError.noFeaturePrint }
        var features = VisualFeatures(featurePrint: try vector(from: observation))

        // Aesthetics is a bonus signal; it is unavailable on some hardware and in the simulator.
        let aestheticsRequest = VNCalculateImageAestheticsScoresRequest()
        if (try? handler.perform([aestheticsRequest])) != nil, let scores = aestheticsRequest.results?.first {
            features.aestheticsScore = Double(scores.overallScore)
            features.isUtility = scores.isUtility
        }

        if isScreenshot || features.isUtility == true {
            let textRequest = VNRecognizeTextRequest()
            textRequest.recognitionLevel = .accurate
            textRequest.usesLanguageCorrection = true
            textRequest.automaticallyDetectsLanguage = true
            if (try? handler.perform([textRequest])) != nil {
                let lines = (textRequest.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                features.ocrText = text.isEmpty ? nil : String(text.prefix(4000))
            }
        }
        return features
    }

    private static func vector(from observation: VNFeaturePrintObservation) throws -> [Float] {
        let count = observation.elementCount
        var vector = [Float](repeating: 0, count: count)
        switch observation.elementType {
        case .float:
            guard observation.data.count >= count * MemoryLayout<Float>.size else {
                throw VisualAnalyzerError.noFeaturePrint
            }
            _ = vector.withUnsafeMutableBufferPointer { observation.data.copyBytes(to: $0) }
        case .double:
            guard observation.data.count >= count * MemoryLayout<Double>.size else {
                throw VisualAnalyzerError.noFeaturePrint
            }
            var doubles = [Double](repeating: 0, count: count)
            _ = doubles.withUnsafeMutableBufferPointer { observation.data.copyBytes(to: $0) }
            vector = doubles.map(Float.init)
        default:
            throw VisualAnalyzerError.noFeaturePrint
        }
        return vector
    }
}
