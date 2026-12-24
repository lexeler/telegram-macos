import GIFTiming
import LoomUI
import SwiftSignalKit

public final class SampleBufferLayer {
    private let lease: GIFLayerLease<LoomVideoLayer>
    let display: GIFVideoDisplay
    var layer: LoomVideoLayer { lease.layer }

    init(layer: LoomVideoLayer) {
        let display = GIFVideoDisplay(layer: layer)
        self.display = display
        lease = GIFLayerLease(
            layer: layer,
            schedule: { Queue.mainQueue().async($0) },
            flush: { _ in display.flushAndRemoveImage() },
            resetTransform: { $0.setAffineTransform(.identity) }
        )
    }
}

func takeSampleBufferLayer() -> SampleBufferLayer {
    SampleBufferLayer(layer: LoomEffects.videoLayer())
}
