import Foundation
import LoomCore
import Postbox
import TelegramCore

struct ClientStructure {
    static let pages: [String: (ClientPages, PeerId) -> Void] = [:]

    private let peer: Peer
    private let data: CachedPeerData?
    private let events: ClientEvents

    init?(_ view: PeerView, events: ClientEvents) {
        guard let peer = peerViewMainPeer(view), peer is TelegramChannel || peer is TelegramGroup else { return nil }
        (self.peer, data, self.events) = (peer, view.cachedData, events)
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
        return events.structure(isBroadcast ? "channelProfile" : "groupProfile", [
            "missing": false, "editing": .bool(editing), "basic": .bool(group != nil), "cached": .bool(data != nil), "creator": .bool(isOwner), "admin": .bool(isAdmin),
        ])
    }

    func rows(editing: Bool) -> [Value] {
        let titles = plan(editing: true)?["roles"]?.fields, blocks = plan(editing: editing)?["blocks"]?.asList ?? []
        return blocks.flatMap { $0.fields?["rows"]?.asList ?? [] }.compactMap { row in
            guard let key = row.fields?["key"]?.asString, Self.pages[key] != nil, let role = titles?[key]?.fields else { return nil }
            return ["key": .string(key), "title": role["title"] ?? "", "detail": role["detail"] ?? ""]
        }
    }
}

extension ClientPages {
    func manage(_ key: String, _ id: PeerId) -> Bool { ClientStructure.pages[key]?(self, id) != nil }
}
