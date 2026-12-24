import Foundation

public protocol PlatformAssetCatalog: AnyObject {
    func data(named name: String) -> Data?
}
