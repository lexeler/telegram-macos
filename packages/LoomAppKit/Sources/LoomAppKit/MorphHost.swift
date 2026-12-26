import AppKit
import LoomUI

extension MacHosts {
    func morphLayer(of host: PlatformHost) -> LoomHostLayer? { (host as? LoomHost)?.appKitView?.layer }

    func morphImage(of host: PlatformHost) -> LoomPixelImage? {
        if let control = host as? LoomInteractionView { return control.elementSnapshot }
        guard let contents = (host as? LoomHost)?.appKitView?.layer?.contents, CFGetTypeID(contents as CFTypeRef) == CGImage.typeID else { return nil }
        return (contents as! CGImage)
    }

    func windowImage(of window: PlatformWindow, _ done: @escaping (LoomPixelImage?) -> Void) { done((window as? Window)?.windowImageShot()) }
}
