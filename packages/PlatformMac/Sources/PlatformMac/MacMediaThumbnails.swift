import AssetBytes
import Foundation
import PlatformServices

private final class MacVideoThumbnails: PlatformVideoThumbnails {
    private let source: AssetThumbnails

    init(_ source: AssetThumbnails) {
        self.source = source
    }

    var duration: (value: Int64, timescale: Int32)? { source.duration }

    func thumbnailTime(at seconds: Double) -> (value: Int64, timescale: Int32)? {
        source.thumbnailTime(at: seconds)
    }

    func firstFrame(size: CGSize) -> AnyObject? {
        source.firstFrame(size: size)
    }

    func generate(size: CGSize, ticks: [Int64], timescale: Int32, reply: @escaping (Int64, Int32, Int64, AnyObject?) -> Void) -> () -> Void {
        source.generate(size: size, ticks: ticks, timescale: timescale) { value, scale, epoch, image in
            reply(value, scale, epoch, image)
        }
    }
}

struct MacMediaThumbnails: PlatformMediaThumbnails {
    func thumbnails(url: URL, contentType: String?, open: @escaping () -> PlatformStoredMedia?) -> PlatformVideoThumbnails? {
        let loader: AssetByteLoader? = url.isFileURL ? nil : AssetByteLoader(label: "org.telegram.MediaBoxAssetResourceLoader", contentType: contentType) {
            open().map { media in AssetByteLoader.Source(size: media.size) { media.read($0, $1) } }
        }
        return MacVideoThumbnails(AssetFile(url: url, options: nil, loader: loader).thumbnails(composition: nil))
    }

    func thumbnails(nativeAsset: AnyObject, composition: AnyObject) -> PlatformVideoThumbnails? {
        AssetThumbnails.fromPlatformAsset(nativeAsset, composition: composition).map { MacVideoThumbnails($0) }
    }
}
