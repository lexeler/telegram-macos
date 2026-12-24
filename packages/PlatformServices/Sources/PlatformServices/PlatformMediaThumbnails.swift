import Foundation

public struct PlatformStoredMedia {
    public let size: Int64
    public let read: (_ offset: Int64, _ count: Int) -> Data?

    public init(size: Int64, read: @escaping (_ offset: Int64, _ count: Int) -> Data?) {
        self.size = size
        self.read = read
    }
}

public protocol PlatformVideoThumbnails: AnyObject {
    var duration: (value: Int64, timescale: Int32)? { get }
    func thumbnailTime(at seconds: Double) -> (value: Int64, timescale: Int32)?
    func firstFrame(size: CGSize) -> AnyObject?
    func generate(size: CGSize, ticks: [Int64], timescale: Int32, reply: @escaping (Int64, Int32, Int64, AnyObject?) -> Void) -> () -> Void
}

public protocol PlatformMediaThumbnails {
    func thumbnails(url: URL, contentType: String?, open: @escaping () -> PlatformStoredMedia?) -> PlatformVideoThumbnails?
    func thumbnails(nativeAsset: AnyObject, composition: AnyObject) -> PlatformVideoThumbnails?
}

struct UnavailableMediaThumbnails: PlatformMediaThumbnails {
    func thumbnails(url: URL, contentType: String?, open: @escaping () -> PlatformStoredMedia?) -> PlatformVideoThumbnails? { nil }
    func thumbnails(nativeAsset: AnyObject, composition: AnyObject) -> PlatformVideoThumbnails? { nil }
}
