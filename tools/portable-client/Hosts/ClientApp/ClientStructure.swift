import Foundation
import LoomCore
import Postbox
import TelegramCore

struct ClientStructure {
    struct Page {
        let icon: String
        var title = ""
        let open: (ClientPages, PeerId) -> Void
    }

    static let pages: [String: Page] = [:]

    private let peer: Peer
    private let data: CachedPeerData?
    private let labels: ClientLabels

    init?(_ view: PeerView, _ labels: ClientLabels) {
        guard let peer = peerViewMainPeer(view), peer is TelegramChannel || peer is TelegramGroup else { return nil }
        (self.peer, data, self.labels) = (peer, view.cachedData, labels)
    }

    private func plan(editing: Bool) -> LoomRecord? {
        let channel = peer as? TelegramChannel, group = peer as? TelegramGroup
        var isOwner = channel?.flags.contains(.isCreator) == true, isAdmin = channel?.adminRights != nil, isBroadcast = false
        switch group?.role {
        case .creator?: isOwner = true
        case .admin?: isAdmin = true
        case .member?, nil: break
        }
        if case .broadcast? = channel?.info { isBroadcast = true }
        return labels.events.structure(isBroadcast ? "channelProfile" : "groupProfile", [
            "missing": false, "editing": .bool(editing), "basic": .bool(group != nil), "cached": .bool(data != nil), "creator": .bool(isOwner), "admin": .bool(isAdmin),
        ])
    }

    func rows(editing: Bool) -> [Value] {
        let roles = plan(editing: true)?["roles"]?.fields, blocks = plan(editing: editing)?["blocks"]?.asList ?? []
        return blocks.flatMap { $0.fields?["rows"]?.asList ?? [] }.compactMap { row in
            guard let key = row.fields?["key"]?.asString, let page = Self.pages[key] else { return nil }
            let role = roles?[key]?.fields
            return ["key": .string(key), "icon": .string("theme:" + page.icon), "title": role?["title"] ?? .string(labels.text(page.title)), "detail": role?["detail"] ?? ""]
        }
    }
}

extension ClientPages {
    func manage(_ key: String, _ id: PeerId) -> Bool { ClientStructure.pages[key]?.open(self, id) != nil }
}
