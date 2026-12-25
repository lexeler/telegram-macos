import CallParts
import Foundation
import InputDataUI
import LoomCore
import LoomUI

private let callVideoDocument: Document = {
    guard let document = try? LoomScreenSource.bundled(id: "call.video", bundle: .module).bundledDocument() else {
        preconditionFailure("Missing call video document")
    }
    return document
}()

/// The Loom view that holds the layer of a call video (`PictureCallVideo.make` gives it).
public func CallVideoMakeView(_ video: LoomHostedLayer) -> LoomView {
    let view = LoomView(document: callVideoDocument, frame: CGRect(x: 0, y: 0, width: 300, height: 300), layers: { _ in video }, trust: .app, rendersInitially: false)
    view.passesThroughNonInteractive = true
    return view
}
