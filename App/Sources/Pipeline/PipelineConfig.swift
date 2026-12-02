import CoreGraphics
import Foundation

/// Fixed pipeline settings. Changing a value that affects stored results needs a version bump.
struct PipelineConfig: Sendable {
    /// Bump to recompute Vision features for every photo.
    var stage2Version = 1

    /// Feature-print distance at or below which two shots count as near-duplicates.
    /// Identical images are 0; unrelated images are usually above 1. To be tuned on real photos.
    var nearDuplicateDistance: Float = 0.35
    /// Near-duplicates must also be taken within this many seconds of each other.
    var nearDuplicateWindow: TimeInterval = 300

    /// Cosine distance at or below which two topic wordings are merged into one group.
    var topicMergeDistance: Float = 0.35
    /// Groups smaller than this fall into "Other screenshots" / "Other photos".
    var minimumGroupSize = 2
    /// How many existing topics the model is shown so it reuses wording.
    var knownTopicLimit = 25
    /// This many unexplained model failures in a row stop the scan instead of marking photos.
    var unexpectedFailureLimit = 3

    /// Longer edge, in pixels, of the rendition used for Vision. Screenshots need more for OCR.
    var photoEdge: CGFloat = 768
    var screenshotEdge: CGFloat = 1536
    /// Longer edge of the rendition handed to the model.
    var judgeEdge: CGFloat = 768
    var judgeScreenshotEdge: CGFloat = 1024

    static let standard = PipelineConfig()
}
