import AppKit
import PlatformServices

final class MacAssetCatalog: PlatformAssetCatalog {
    func data(named name: String) -> Data? { NSDataAsset(name: name)?.data }
}
