import Foundation
import LoomCore; import LoomUI
import TelegramRust
import TelegramUtils

final class AIDuckFrost {
    static let erosion: CGFloat = 3
    static let imagePrefix = "duck-frost:"

    private static let maskQueue = DispatchQueue(label: "telegram.ai-duck.frost-mask", qos: .userInitiated)

    var stillSource: (AIDuckStyle, AIDuckPose) -> LoomPixelImage? = { style, pose in
        return AIDuckRigStore.shared.still(style, pose)
    }
    var onChange: (() -> Void)?

    let size: CGSize
    private var applied: String?
    private(set) var pending: String?
    private var ready: (request: String, mask: LoomPixelImage?)?
    private var generation: UInt64 = 0
    private var last: (style: AIDuckStyle, pose: AIDuckPose, mirrored: Bool)?
    private var observer: NSObjectProtocol?
    private(set) var mask: LoomPixelImage?
    private(set) var imageName = ""
    var isHidden = true {
        didSet {
            publish()
        }
    }

    init(size: CGSize) {
        self.size = size
        observer = NotificationCenter.default.addObserver(forName: AIDuckRigStore.stillsChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, let last = self.last else {
                return
            }
            self.update(style: last.style, pose: last.pose, mirrored: last.mirrored)
        }
    }

    deinit {
        observer.map(NotificationCenter.default.removeObserver)
    }

    private func apply(_ mask: LoomPixelImage, request: String) {
        self.mask = mask
        applied = request
        publish()
    }

    private func publish() {
        let name = isHidden || mask == nil ? "" : AIDuckFrost.imagePrefix + (applied ?? "")
        guard name != imageName else {
            return
        }
        imageName = name
        onChange?()
    }

    func image(named name: String) -> LoomPixelImage? {
        return name == imageName && !name.isEmpty ? mask : nil
    }

    static func usesFrost(_ style: AIDuckStyle) -> Bool {
        return style != .yellow
    }

    func update(style: AIDuckStyle, pose: AIDuckPose, mirrored: Bool) {
        last = (style, pose, mirrored)
        guard AIDuckFrost.usesFrost(style), size.width > 0, size.height > 0 else {
            cancelPendingMask()
            isHidden = true
            return
        }
        let suffix = "@\(size.width)x\(size.height)"
        let direction = mirrored ? "-mirrored" : ""
        let key = pose.key(style)
        if applied == key + direction + suffix {
            cancelPendingMask()
            isHidden = false
            return
        }
        let exact = stillSource(style, pose)
        guard let still = exact ?? stillSource(style, .rest) else {
            cancelPendingMask()
            isHidden = true
            return
        }
        let base = exact == nil ? AIDuckPose.rest.key(style) : key
        let request = base + direction + suffix
        if let ready = self.ready, ready.request == request {
            self.ready = nil
            guard let mask = ready.mask else {
                isHidden = true
                return
            }
            apply(mask, request: request)
            isHidden = false
            return
        }
        if applied == base + (mirrored ? "" : "-mirrored") + suffix,
           let current = mask,
           let flipped = AIDuckFrost.mirrored(current) {
            cancelPendingMask()
            apply(flipped, request: request)
            isHidden = false
            return
        }
        if applied != request {
            requestMask(still, request: request, size: size, mirrored: mirrored)
        } else {
            cancelPendingMask()
        }
        isHidden = applied == nil
    }

    private func cancelPendingMask() {
        if pending != nil {
            pending = nil
            generation &+= 1
        }
        ready = nil
    }

    private func requestMask(_ still: LoomPixelImage, request: String, size: CGSize, mirrored: Bool) {
        guard pending != request else {
            return
        }
        pending = request
        ready = nil
        generation &+= 1
        let token = generation
        AIDuckFrost.maskQueue.async { [weak self] in
            let mask = AIDuckFrost.mask(still, size: size, mirrored: mirrored)
            DispatchQueue.main.async {
                guard let self, self.generation == token else {
                    return
                }
                self.pending = nil
                self.ready = (request, mask)
                if let last = self.last {
                    self.update(style: last.style, pose: last.pose, mirrored: last.mirrored)
                }
            }
        }
    }

    static func mirrored(_ mask: LoomPixelImage) -> LoomPixelImage? {
        picture(mask, mirrored: true).image()
    }

    private static func picture(_ image: LoomPixelImage, mirrored: Bool = false) -> LoomPictureDrawing {
        var picture = LoomPictureDrawing(size: image.pixelSize, space: image.colorSpace ?? LoomColorSpace(name: LoomColorSpace.sRGB))
        if mirrored { picture.mirror(horizontally: true) }
        picture.draw(image, in: picture.bounds, quality: .none, blend: .copy)
        return picture
    }

    static func mask(_ still: LoomPixelImage, size: CGSize, mirrored: Bool = false) -> LoomPixelImage? {
        guard size.width > 0 else {
            return nil
        }
        let radius = erosion * CGFloat(still.width) / size.width
        return picture(still, mirrored: mirrored).image { pixels, width, height, row in
            let words = [UInt64(width), UInt64(height), UInt64(row), Double(radius).bitPattern]
            let input = words.flatMap { word in (0 ..< 8).map { UInt8(truncatingIfNeeded: word >> ($0 * 8)) } } + pixels
            if telegram_frost_mask(0, input, input.count, &pixels, pixels.count) != TELEGRAM_RUST_DONE {
                pixels = [UInt8](repeating: 0, count: pixels.count)
            }
        }
    }
}

final class AIDuckImages: LoomLayeredImageSource {
    private let prefix: String
    private let image: (String) -> LoomPixelImage?
    let fallback: LoomImageSource?

    init(prefix: String, image: @escaping (String) -> LoomPixelImage?, fallback: LoomImageSource? = nil) {
        self.prefix = prefix
        self.image = image
        self.fallback = fallback
    }

    func owns(_ name: String) -> Bool { name.hasPrefix(prefix) }

    func loadOwn(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        update(image(name), false)
        return nil
    }
}
