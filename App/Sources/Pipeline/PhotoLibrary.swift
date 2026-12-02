import Photos
import UIKit

/// What Stage 1 records about an asset.
struct AssetMetadata: Sendable {
    var id: String
    var captureDate: Date?
    var pixelWidth: Int
    var pixelHeight: Int
    var isScreenshot: Bool
    var isFavorite: Bool
    var burstID: String?

    init(_ asset: PHAsset) {
        id = asset.localIdentifier
        captureDate = asset.creationDate
        pixelWidth = asset.pixelWidth
        pixelHeight = asset.pixelHeight
        isScreenshot = asset.mediaSubtypes.contains(.photoScreenshot)
        isFavorite = asset.isFavorite
        burstID = asset.burstIdentifier
    }
}

enum PhotoLibraryError: LocalizedError {
    case assetMissing
    case imageUnavailable

    var errorDescription: String? {
        switch self {
        case .assetMissing: return "The photo is no longer in the library."
        case .imageUnavailable: return "The image could not be loaded (it may be in iCloud only and unreachable)."
        }
    }
}

/// The only code that talks to PhotoKit.
enum PhotoLibrary {
    static var authorization: PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    static func requestAccess() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// Still images, newest first. Hidden photos are excluded by PhotoKit's defaults.
    static func recentPhotos(limit: Int?) -> [AssetMetadata] {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        if let limit { options.fetchLimit = limit }
        let result = PHAsset.fetchAssets(with: .image, options: options)
        var assets: [AssetMetadata] = []
        assets.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in assets.append(AssetMetadata(asset)) }
        return assets
    }

    static func existingIDs(among ids: [String]) -> Set<String> {
        var found = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { asset, _, _ in
            found.insert(asset.localIdentifier)
        }
        return found
    }

    /// Loads an upright rendition whose longer edge is about `maxDimension` pixels.
    /// Network access is allowed, so photos stored only in iCloud are downloaded at this size.
    static func loadImage(id: String, maxDimension: CGFloat) async throws -> CGImage {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw PhotoLibraryError.assetMissing
        }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .exact
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false
        let size = CGSize(width: maxDimension, height: maxDimension)

        let image: UIImage = try await withCheckedThrowingContinuation { continuation in
            PHImageManager.default().requestImage(
                for: asset, targetSize: size, contentMode: .aspectFit, options: options
            ) { image, info in
                // With .highQualityFormat the handler runs once, but never resume on a preview.
                if (info?[PHImageResultIsDegradedKey] as? Bool) == true { return }
                if let image {
                    continuation.resume(returning: image)
                } else {
                    let underlying = info?[PHImageErrorKey] as? Error
                    continuation.resume(throwing: underlying ?? PhotoLibraryError.imageUnavailable)
                }
            }
        }
        guard let cgImage = upright(image) else { throw PhotoLibraryError.imageUnavailable }
        return cgImage
    }

    private static func upright(_ image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cgImage = image.cgImage { return cgImage }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let renderer = UIGraphicsImageRenderer(size: pixelSize, format: format)
        return renderer.image { _ in image.draw(in: CGRect(origin: .zero, size: pixelSize)) }.cgImage
    }

    /// Asks iOS to delete the photos. iOS shows its own confirmation dialog; declining throws.
    /// Deleted photos stay in Recently Deleted for 30 days.
    static func delete(ids: [String]) async throws {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        guard assets.count > 0 else { return }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets)
        }
    }

    static func isUserCancellation(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == PHPhotosErrorDomain && nsError.code == PHPhotosError.userCancelled.rawValue
    }
}
