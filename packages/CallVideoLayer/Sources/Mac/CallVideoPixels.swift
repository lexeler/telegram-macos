import CallParts
import CallVideoCore
import Foundation
import LoomCore
import PlatformMac
import PlatformRasterMac
import PlatformServices
import TgVoipWebrtc
import YuvConversion

private func copyI420BufferToNV12Buffer(buffer: CallPicture.Planes, layout: CallVideoFrame.I420Layout, pixelBuffer: CVPixelBuffer) -> Bool {
    guard CVPixelBufferGetPixelFormatType(pixelBuffer) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
          CVPixelBufferGetPlaneCount(pixelBuffer) == 2,
          CVPixelBufferGetWidthOfPlane(pixelBuffer, 0) == buffer.width,
          CVPixelBufferGetHeightOfPlane(pixelBuffer, 0) == buffer.height,
          CVPixelBufferGetWidthOfPlane(pixelBuffer, 1) >= layout.chroma.width,
          CVPixelBufferGetHeightOfPlane(pixelBuffer, 1) >= layout.chroma.height,
          CVPixelBufferLockBaseAddress(pixelBuffer, []) == kCVReturnSuccess else { return false }
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }

    let dstStrideY = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
    let dstStrideUV = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)
    guard layout.acceptsNV12(strideY: dstStrideY, strideUV: dstStrideUV),
          let dstY = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0),
          let dstUV = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1) else { return false }

    buffer.y.withUnsafeBytes { srcYBuffer in
        guard let srcY = srcYBuffer.baseAddress else { return }
        buffer.u.withUnsafeBytes { srcUBuffer in
            guard let srcU = srcUBuffer.baseAddress else { return }
            buffer.v.withUnsafeBytes { srcVBuffer in
                guard let srcV = srcVBuffer.baseAddress else { return }
                LibYUVConverter.i420ToNV12(withSrcY: srcY.assumingMemoryBound(to: UInt8.self), srcStrideY: Int32(buffer.strideY), srcU: srcU.assumingMemoryBound(to: UInt8.self), srcStrideU: Int32(buffer.strideU), srcV: srcV.assumingMemoryBound(to: UInt8.self), srcStrideV: Int32(buffer.strideV), dstY: dstY.assumingMemoryBound(to: UInt8.self), dstStrideY: Int32(dstStrideY), dstUV: dstUV.assumingMemoryBound(to: UInt8.self), dstStrideUV: Int32(dstStrideUV), width: Int32(buffer.width), height: Int32(buffer.height))
            }
        }
    }

    return true
}

private func biPlanarLayout(_ pixelBuffer: CVPixelBuffer) -> CallVideoFrame.PixelLayout? {
    guard CVPixelBufferGetPlaneCount(pixelBuffer) == 2 else { return nil }
    return .biPlanar(
        y: .init(width: CVPixelBufferGetWidthOfPlane(pixelBuffer, 0), height: CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)),
        uv: .init(width: CVPixelBufferGetWidthOfPlane(pixelBuffer, 1), height: CVPixelBufferGetHeightOfPlane(pixelBuffer, 1))
    )
}

private final class PixelBufferPool {
    let width: Int
    let height: Int
    let pool: CVPixelBufferPool
    
    init?(width: Int, height: Int) {
        self.width = width
        self.height = height
        
        let bufferOptions = [kCVPixelBufferPoolMinimumBufferCountKey as String: 4 as NSNumber]
        let pixelBufferOptions: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange as NSNumber,
            kCVPixelBufferWidthKey as String: width as NSNumber,
            kCVPixelBufferHeightKey as String: height as NSNumber,
            kCVPixelBufferIOSurfacePropertiesKey as String: [:] as NSDictionary
        ]
        
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, bufferOptions as CFDictionary, pixelBufferOptions as CFDictionary, &pool)
        guard let pool else { return nil }
        self.pool = pool
    }
}

final class CallVideoPixelPool {
    private var pool: PixelBufferPool?
    
    private enum Conversion {
        case converted(CVPixelBuffer)
        case software
        case drop
    }

    private func copy(of buffer: CallPicture.Planes, layout: CallVideoFrame.I420Layout) -> Conversion {
        if self.pool?.width != buffer.width || self.pool?.height != buffer.height {
            self.pool = PixelBufferPool(width: buffer.width, height: buffer.height)
        }
        guard let pool = self.pool else { return .software }
        let auxAttributes: [String: Any] = [kCVPixelBufferPoolAllocationThresholdKey as String: 5 as NSNumber]
        var pixelBuffer: CVPixelBuffer?
        let result = CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(kCFAllocatorDefault, pool.pool, auxAttributes as CFDictionary, &pixelBuffer)
        guard result == kCVReturnSuccess, let pixelBuffer else { return .drop }
        guard copyI420BufferToNV12Buffer(buffer: buffer, layout: layout, pixelBuffer: pixelBuffer) else { return .software }
        return .converted(pixelBuffer)
    }

    func pixels(of picture: CallPicture) -> CallVideoPixels? {
        let buffer: CVPixelBuffer?
        let layout: CallVideoFrame.PixelLayout
        switch picture.pixels {
        case let .native(handle):
            let native = handle as! CVPixelBuffer
            let format = CVPixelBufferGetPixelFormatType(native)
            let isColor = format == kCVPixelFormatType_32ARGB || format == kCVPixelFormatType_32BGRA
            guard let planes = isColor ? .bgra(.init(width: CVPixelBufferGetWidth(native), height: CVPixelBufferGetHeight(native))) : biPlanarLayout(native) else { return nil }
            (buffer, layout) = (native, planes)
        case let .planes(source):
            guard let planes = CallVideoFrame.I420Layout(width: source.width, height: source.height),
                  planes.acceptsI420(y: (source.y.count, source.strideY), u: (source.u.count, source.strideU), v: (source.v.count, source.strideV)) else { return nil }
            switch copy(of: source, layout: planes) {
            case let .converted(copy):
                guard let planes = biPlanarLayout(copy) else { return nil }
                (buffer, layout) = (copy, planes)
            case .software: (buffer, layout) = (nil, .biPlanar(y: planes.luma, uv: planes.chroma))
            case .drop: return nil
            }
        }
        return CallVideoFrame(pixelLayout: layout, turns: picture.turns, deviceTurns: picture.deviceTurns,
                              horizontal: picture.isMirroredHorizontally, vertical: picture.isMirroredVertically)
            .map { CallVideoPixels(frame: $0, buffer: buffer, source: picture) }
    }

    func clear() { pool = nil }
}

struct CallVideoPixels {
    let frame: CallVideoFrame
    let buffer: CVPixelBuffer?
    let source: CallPicture

    var software: CallVideoFrame.Pixels? {
        guard case let .planes(buffer) = source.pixels else { return nil }
        return .init(y: Array(buffer.y), strideY: buffer.strideY, u: Array(buffer.u), strideU: buffer.strideU, v: Array(buffer.v), strideV: buffer.strideV)
    }
}

typealias CallPictureMaker = CallVideoPictureMaker<CallPicture, CallVideoPixels, LoomPixelImage>

extension CallVideoPictureMaker where Frame == CallPicture, Source == CallVideoPixels, Picture == LoomPixelImage {
    static func platform() -> CallPictureMaker {
        let pool = CallVideoPixelPool()
        var converters: [CallVideoPictureSize: MacVideoPictures] = [:]
        var small: (size: CallVideoPictureSize, converter: MacVideoPictures)?
        return CallPictureMaker(source: { pool.pixels(of: $0) }, frame: { $0.frame }, picture: { pixels, size in
            guard let buffer = pixels.buffer else { return pixels.software.flatMap { CallVideoFrame(pixelLayout: pixels.frame.pixelLayout)?.render($0) }?.cgImage }
            if converters[size] == nil { converters[size] = MacVideoPictures(width: size.width, height: size.height) }
            return converters[size]?.picture(of: buffer)
        }, keep: { sizes in converters = converters.filter { sizes.contains($0.key) } }, backdrop: { pixels in
            // The blur is made on the CPU by the rule every system shares. A frame that is only a pixel buffer is first brought to a small bitmap.
            var blurred: [UInt8]?
            if let software = pixels.software {
                blurred = CallVideoBackdrop.pixels(of: CallVideoSource(frame: pixels.frame, pixels: software), order: .rgba)
            } else if let buffer = pixels.buffer {
                let size = CallVideoPictureSizes.fitted(pixels.frame.resolution, covering: CGSize(width: CallVideoBackdrop.side, height: CallVideoBackdrop.side))
                if small?.size != size { small = MacVideoPictures(width: size.width, height: size.height).map { (size, $0) } }
                if let image = small?.converter.picture(of: buffer), let data = image.bytes(in: CGColorSpaceCreateDeviceRGB(), .rgba, limit: .max),
                   let bitmap = CallVideoBitmap(width: size.width, height: size.height, order: .rgba, packed: [UInt8](data)) {
                    blurred = CallVideoBackdrop.pixels(of: bitmap)
                }
            }
            return blurred.flatMap { PlatformImage(width: CallVideoBackdrop.side, height: CallVideoBackdrop.side, pixels: PlatformPixels(premultipliedRGBA: Data($0)))?.cgImage }
        })
    }
}
