import Foundation
import Localization

enum L {
    enum peerInfo {
        static var blockHeader: String { Localization.translate(key: "PeerInfo.Block.Header", hash: 0x398c1bf8b1741add) }
        static var blockOK: String { Localization.translate(key: "PeerInfo.Block.OK", hash: 0xa7d7e7ce8a2f84c0) }
        static func blockText(_ p1: String) -> String { Localization.translate(key: "PeerInfo.Block.Text", hash: 0x6f87fff58bf21adf, [p1]) }
    }

    enum share {
        static var linkCopied: String { Localization.translate(key: "Share.Link.Copied", hash: 0xf3d1d46d7a0b6299) }
    }

    enum unscoped {
        static var unknownError: String { Localization.translate(key: "UnknownError", hash: 0xd3270e8817544a96) }
    }
}
