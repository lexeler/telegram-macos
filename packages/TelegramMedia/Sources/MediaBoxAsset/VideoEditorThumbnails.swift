import Foundation
import LoomCore
import LoomUI
import PlatformServices
import SwiftSignalKit
import TelegramMediaImages

private struct PlatformThumbnailSource: VideoThumbnailSource {
    let thumbnails: PlatformVideoThumbnails

    var duration: Time? { thumbnails.duration }

    func thumbnailTime(at seconds: Double) -> Time? {
        thumbnails.thumbnailTime(at: seconds)
    }

    func generate(size: CGSize, ticks: [Int64], timescale: Int32, reply: @escaping Reply) -> () -> Void {
        thumbnails.generate(size: size, ticks: ticks, timescale: timescale) { value, scale, epoch, image in
            reply(value, scale, epoch, image as? LoomPixelImage)
        }
    }
}

func generateVideoScrubberThumbs(for thumbnails: PlatformVideoThumbnails, size: CGSize, count: Int, gradually: Bool, blur: Bool) -> Signal<([LoomPixelImage], Bool), NoError> {
    PlatformThumbnailSource(thumbnails: thumbnails).scrubber(size: size, count: count, gradually: gradually, blur: blur)
}

public func generatePlatformVideoScrubberThumbs(asset: AnyObject, composition: AnyObject, size: CGSize, count: Int) -> Signal<([LoomPixelImage], Bool), NoError>? {
    Platform.current.mediaThumbnails.thumbnails(nativeAsset: asset, composition: composition).map {
        PlatformThumbnailSource(thumbnails: $0).scrubber(size: size, count: count, gradually: true, blur: true)
    }
}

public func generatePlatformVideoAvatarPreview(asset: AnyObject, composition: AnyObject, highSize: CGSize, lowSize: CGSize, seconds: Double) -> Signal<(LoomPixelImage?, LoomPixelImage?), NoError>? {
    Platform.current.mediaThumbnails.thumbnails(nativeAsset: asset, composition: composition).map {
        PlatformThumbnailSource(thumbnails: $0).avatarPreview(highSize: highSize, lowSize: lowSize, at: seconds)
    }
}
