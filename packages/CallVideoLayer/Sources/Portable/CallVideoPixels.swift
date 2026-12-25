import CallParts
import CallVideoCore
import Foundation
import LoomCore

private extension CallVideoSource {
    init?(_ picture: CallPicture) {
        guard case let .planes(planes) = picture.pixels, let layout = CallVideoFrame.I420Layout(width: planes.width, height: planes.height),
              let frame = CallVideoFrame(pixelLayout: .biPlanar(y: layout.luma, uv: layout.chroma), turns: picture.turns, deviceTurns: picture.deviceTurns,
                                         horizontal: picture.isMirroredHorizontally, vertical: picture.isMirroredVertically) else { return nil }
        self.init(frame: frame, pixels: .init(y: [UInt8](planes.y), strideY: planes.strideY, u: [UInt8](planes.u), strideU: planes.strideU,
                                              v: [UInt8](planes.v), strideV: planes.strideV))
    }
}

typealias CallPictureMaker = CallVideoPictureMaker<CallPicture, CallVideoSource, LoomPixelImage>

extension CallVideoPictureMaker where Frame == CallPicture, Source == CallVideoSource, Picture == LoomPixelImage {
    static func platform() -> CallPictureMaker {
        CallPictureMaker(source: { CallVideoSource($0).flatMap { $0.isComplete ? $0 : nil } }, frame: { $0.frame }, picture: { source, size in
            source.upright(size).flatMap { LoomPixelImage(width: $0.width, height: $0.height, bytesPerRow: $0.width * 4, pixels: $0.bytes) }
        }, backdrop: { source in
            CallVideoBackdrop.pixels(of: source).flatMap { LoomPixelImage(width: CallVideoBackdrop.side, height: CallVideoBackdrop.side, bytesPerRow: CallVideoBackdrop.side * 4, pixels: $0) }
        })
    }
}
