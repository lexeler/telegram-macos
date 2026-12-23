import Foundation
import LoomCore
import Postbox
import TelegramCore

struct ClientStructure {
    struct Page {
        let icon: String
        var title = ""
        var isForChannels = true
        let open: (ClientPages, PeerId) -> Void
    }

    static let pages: [String: Page] = [
        "reactions": Page(icon: "Icon_PeerInfo_Reactions", isForChannels: false) { $0.openReactions($1) }, "preHistory": Page(icon: "Icon_Profile_Discussion") { $0.openHistory($1) },
        "linkedChannel": Page(icon: "Icon_Profile_Discussion") { $0.openDiscussion($1) }, "discussion": Page(icon: "Icon_Profile_Discussion") { $0.openDiscussion($1) },
    ]

    private let peer: Peer
    private let data: CachedPeerData?
    private let linked: Peer?
    private let labels: ClientLabels
    private let available: AvailableReactions?
    private var editor: [String: Value]?

    init?(_ view: PeerView, _ labels: ClientLabels, available: AvailableReactions? = nil) {
        guard let peer = peerViewMainPeer(view), peer is TelegramChannel || (peer as? TelegramGroup).map({ $0.migrationReference == nil }) == true else { return nil }
        var linked: Peer?
        if case let .known(id?)? = (view.cachedData as? CachedChannelData)?.linkedDiscussionPeerId { linked = view.peers[id] }
        (self.peer, data, self.linked, self.labels, self.available) = (peer, view.cachedData, linked, labels, available)
        editor = plan(editing: true)
    }

    private func plan(editing: Bool) -> [String: Value]? {
        func text(_ value: String?) -> Value { value.map { .string($0) } ?? .null }
        let channel = peer as? TelegramChannel, group = peer as? TelegramGroup, flags = (data as? CachedChannelData)?.flags
        var isOwner = channel?.flags.contains(.isCreator) == true, admin = channel?.adminRights, isBroadcast = false
        switch group?.role {
        case .creator?: isOwner = true
        case let .admin(rights, _)?: admin = rights
        case .member?, nil: break
        }
        if case .broadcast? = channel?.info { isBroadcast = true }
        guard channel == nil || isOwner || admin != nil else { return nil }
        return labels.events.structure(isBroadcast ? "channelProfile" : "groupProfile", [
            "missing": false, "editing": .bool(editing), "basic": .bool(group != nil), "cached": .bool(data != nil), "creator": .bool(isOwner), "admin": .bool(admin != nil),
            "adminCanChangeInfo": .bool(admin?.rights.contains(.canChangeInfo) == true), "changeInfo": .bool(channel?.hasPermission(.changeInfo) == true), "banMembers": .bool(channel?.hasPermission(.banMembers) == true),
            "public": .bool(channel?.username != nil), "historyVisible": .bool(flags?.contains(.preHistoryEnabled) == true),
            "linkedDiscussion": .bool(linked != nil), "linkedAddress": text(linked?.addressName), "linkedTitle": text(linked.map(labels.person)),
        ])
    }

    func rows(editing: Bool) -> [Value] {
        let roles = editor?["roles"]?.fields, blocks = (editing ? editor : plan(editing: false))?["blocks"]?.asList ?? []
        let rows = blocks.flatMap { $0.fields?["rows"]?.asList ?? [] }.compactMap(\.fields), keys = Set(rows.compactMap { $0["key"]?.asString })
        return rows.compactMap { row in
            guard let key = row["key"]?.asString, let page = Self.pages[key], page.isForChannels || labels.isGroup(peer) else { return nil }
            let role = roles?[key]?.fields, footer = key + "Footer", detail = key == "reactions" ? labels.events.reactions(LoomAppDataChatSettings.allowed(data), available) : role?["detail"]
            return ["key": .string(key), "icon": .string("theme:" + page.icon), "title": role?["title"] ?? .string(labels.text(page.title)), "detail": detail ?? "",
                    "context": role?["context"] ?? .null, "footer": (keys.contains(footer) ? roles?[footer]?.fields?["title"] : nil) ?? .null, "section": row["section"] ?? 0]
        }
    }
}

extension ClientPages {
    func manage(_ key: String, _ id: PeerId) -> Bool { ClientStructure.pages[key]?.open(self, id) != nil }
}
