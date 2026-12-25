import Foundation
import LoomAppsCore
import LoomUI

struct LoomAppRendered: Equatable {
    let width: Int
    let height: Int
    /// Premultiplied BGRA, `width * 4` bytes a row.
    let pixels: Data
}

/// Where the pictures of an app that has no display come from: the app's view is drawn into memory and handed over as pixels.
protocol LoomAppPictureSource: AnyObject {
    func open(size: CGSize)
    func attach(_ view: LoomView)
    func resize(to size: CGSize)
    func deliver(_ input: LoomAppInput)
    func picture(scale: Int) -> LoomAppRendered?
}
