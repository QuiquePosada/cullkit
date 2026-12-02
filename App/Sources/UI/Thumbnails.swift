import SwiftUI
import Photos

/// Loads and caches small renditions for the review screens.
@MainActor
final class ThumbnailLoader {
    static let shared = ThumbnailLoader()

    private let manager = PHCachingImageManager()
    private let cache = NSCache<NSString, UIImage>()

    func image(id: String, pixels: CGFloat) async -> UIImage? {
        let key = "\(id)|\(Int(pixels))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            return nil
        }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        let manager = self.manager
        let image: UIImage? = await withCheckedContinuation { continuation in
            manager.requestImage(
                for: asset, targetSize: CGSize(width: pixels, height: pixels),
                contentMode: .aspectFill, options: options
            ) { image, info in
                if (info?[PHImageResultIsDegradedKey] as? Bool) == true { return }
                continuation.resume(returning: image)
            }
        }
        if let image { cache.setObject(image, forKey: key) }
        return image
    }
}

/// A photo from the library, filling whatever frame the caller gives it.
struct AssetThumbnail: View {
    let id: String
    var pixels: CGFloat = 300
    var fill = true

    @State private var image: UIImage?

    var body: some View {
        Color(.secondarySystemBackground)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: fill ? .fill : .fit)
                }
            }
            .clipped()
            .task(id: id) {
                image = await ThumbnailLoader.shared.image(id: id, pixels: pixels)
            }
    }
}
