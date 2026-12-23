import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore

struct ClientGiveawayCard {
    struct Line {
        let key: String
        let spans: Value
        let origin: CGPoint
    }

    static let maxWidth: CGFloat = 300

    let size: CGSize
    private(set) var texts: [Line] = []
    private(set) var peers: [(peer: Peer, frame: CGRect)] = []
    private(set) var button: (title: String, frame: CGRect)?
    private var shapes: [(fields: [String: Value], frame: CGRect)] = []

    static func handles(_ message: Message) -> Bool {
        message.media.count == 1 && message.adAttribute == nil && (message.media.first is TelegramMediaGiveaway || message.media.first is TelegramMediaGiveawayResults)
    }

    init?(_ message: Message, screen: Screen, labels: ClientLabels, avatars: ClientAvatars, incoming: Bool, limit: CGFloat) {
        guard Self.handles(message) else { return nil }
        let side = incoming ? "incoming" : "outgoing", ink = "palette.textBubble_" + side, gray = "palette.grayTextBubble_" + side, activity = "palette.webPreviewActivityBubble_" + side
        var facts: [String: Value], ids: [PeerId], launch = "", until: Int32?
        switch message.media.first {
        case let giveaway as TelegramMediaGiveaway:
            facts = ["newSubscribers": .bool(giveaway.flags.contains(.onlyNewSubscribers)), "description": giveaway.prizeDescription.map(Value.string) ?? .null, "countries": .list(giveaway.countries.map { .string(labels.country($0)) }),
                     "quantity": .int(Int(giveaway.quantity))]
            switch giveaway.prize {
            case let .premium(months): facts["months"] = .int(Int(months))
            case let .stars(amount): facts["stars"] = .int(Int(amount))
            }
            (ids, until) = (giveaway.channelPeerIds, giveaway.untilDate)
        case let results as TelegramMediaGiveawayResults:
            facts = ["results": true, "quantity": .int(Int(results.winnersCount))]
            switch results.prize {
            case let .premium(months): facts["months"] = .int(Int(months))
            case let .stars(amount): facts["stars"] = .int(Int(amount))
            }
            ids = results.winnersPeerIds
            let start = message.attributes.lazy.compactMap { ($0 as? ReplyMessageAttribute)?.messageId }.first ?? results.launchMessageId
            launch = ClientLink.message + "\(start.peerId.toInt64()):\(start.id)"
        default: return nil
        }
        guard let plan = labels.events.giveaway(facts), let sticker = plan["sticker"]?.asString else { return nil }

        func marked(_ name: String, weight: String = "regular") -> ClientParagraph? {
            plan[name]?.asString.map { ClientParagraph(runs: ClientRun.marked($0, weight: weight, color: ink, link: launch, linkColor: "palette.linkBubble_" + side)) }
        }
        func pair(_ size: CGSize?) -> Value { size.map { [.double(Double(ceil($0.width))), .double(Double(ceil($0.height)))] } ?? .null }
        var parts: [String: (paragraph: ClientParagraph, block: TextBlock)] = [:]
        func measure(_ name: String, _ paragraph: ClientParagraph?, _ width: CGFloat) {
            if let paragraph { parts[name] = (paragraph, paragraph.measure(screen, width)) }
        }
        let room = min(limit, Self.maxWidth)
        var winner = marked("winner", weight: until == nil ? "regular" : "medium")
        if let until { winner?.runs.append(ClientRun(text: "\n" + labels.fullDate(until), color: ink)) }
        for (name, paragraph) in [("header", marked("header", weight: "medium")), ("prize", marked("prize")), ("participants", marked("participants")), ("winner", winner)] { measure(name, paragraph, room) }
        let width = parts.values.map { ceil($0.block.size.width) }.max() ?? 0
        measure("country", marked("country"), width)
        measure("description", marked("description"), width)
        if parts["description"] != nil { measure("separator", ClientParagraph(runs: [ClientRun(text: plan["with"]?.asString ?? "", color: gray)]), room) }
        if until != nil { measure("title", ClientParagraph(runs: [ClientRun(text: labels.text("Chat.Message.Giveaway.LearnMore"), weight: "medium", color: activity)]), room) }

        let isPremium = plan["premium"]?.isTruthy == true
        let badge = ClientParagraph(runs: [ClientRun(text: plan["badge"]?.asString ?? "", size: 11, weight: "bold", color: isPremium ? "accentText" : "#ffffff")]), mark = badge.measure(screen, room)
        let plate = CGSize(width: max(ceil(mark.size.width) + 16, ceil(mark.size.height) + 7), height: ceil(mark.size.height) + 7)
        let chips = ids.compactMap { message.peers[$0] }.map { peer -> (peer: Peer, run: ClientRun, size: CGSize) in
            let run = ClientRun(text: labels.title(peer), weight: "medium", color: incoming ? ClientBubble.color(peer) : "palette.accentIconBubble_outgoing").shortened(screen, width - 46, keeping: 0)
            return (peer, run, screen.text([run.span(screen)]).size)
        }
        var sizes = parts.mapValues { pair($0.block.size) }
        sizes["badge"] = pair(plate)
        sizes["border"] = .double(1 / Screen.scale)
        guard let places = labels.events.giveawayFrames([.double(Double(width)), .double(Screen.scale), .record(LoomRecord(sizes)), .list(chips.map { pair($0.size) })]),
              let rows = places["channels"]?.asList, rows.count == chips.count else { return nil }
        func frame(_ value: Value?) -> CGRect? {
            guard let sides = value?.asList?.compactMap(\.asDouble), sides.count == 4 else { return nil }
            return CGRect(x: sides[0], y: sides[1], width: sides[2], height: sides[3])
        }
        size = CGSize(width: width, height: CGFloat(places["height"]?.asDouble ?? 0))

        func fill(_ color: String, _ frame: CGRect, _ radius: CGFloat = 0) { shapes.append((["k": "r", "c": .string(color), "r": .double(Double(radius)), "a": 1, "bw": 0], frame)) }
        func write(_ name: String, _ paragraph: ClientParagraph, _ block: TextBlock, in frame: CGRect) {
            for (index, line) in paragraph.lines(block).enumerated() where !line.runs.isEmpty {
                let place = CGPoint(x: frame.minX + ((frame.width - CGFloat(block.widths[index])) / 2).rounded(), y: frame.minY + CGFloat(block.baselines[index] - block.baselines[0]))
                texts.append(Line(key: "g\(name)\(index)", spans: .list(line.runs.map { $0.value($0.text) }), origin: place))
            }
        }
        if let place = frame(places["sticker"]) { shapes.append((["k": "m", "n": .string("lottie:\(sticker):once")], place)) }
        if let place = frame(places["badge"]) {
            fill("palette.bubbleBackground_" + side, place, place.height / 2)
            fill(isPremium ? "accent" : "#ffac04", place.insetBy(dx: 2, dy: 2), place.height / 2 - 2)
            write("badge", badge, mark, in: CGRect(x: place.minX, y: place.midY - mark.size.height / 2, width: place.width, height: mark.size.height))
        }
        for line in [frame(places["left"]), frame(places["right"])].compactMap({ $0 }) where line.width > 0 { fill(gray + "@0.5", line) }
        if let place = frame(places["action"]) {
            fill(activity + "@0.1", place, 10)
            button = (labels.text("Chat.Message.Giveaway.LearnMore"), place)
        }
        for (name, part) in parts { if let place = frame(places[name]) { write(name, part.paragraph, part.block, in: place) } }
        for (index, (chip, row)) in zip(chips, rows).enumerated() {
            guard let place = frame(row.fields?["chip"]), let face = frame(row.fields?["avatar"]), let label = frame(row.fields?["label"]) else { return nil }
            fill(ClientBubble.color(chip.peer) + "@0.2", place, place.height / 2)
            shapes.append((["k": "i", "n": .string(avatars.name(chip.peer)), "m": "stretch", "r": 9, "a": 1], face))
            texts.append(Line(key: "gpeer\(index)", spans: [chip.run.value(chip.run.text)], origin: label.origin))
            peers.append((chip.peer, place))
        }
    }

    func elements(at origin: CGPoint) -> [Value] {
        shapes.enumerated().map { index, shape in
            let place = shape.frame.offsetBy(dx: origin.x, dy: origin.y)
            return .record(LoomRecord(shape.fields.merging(["i": .string("giveaway\(index)"), "x": .double(Double(place.minX)), "y": .double(Double(place.minY)), "w": .double(Double(place.width)), "h": .double(Double(place.height))]) { $1 }))
        }
    }

    static func facts(_ info: PremiumGiveawayInfo, _ giveaway: TelegramMediaGiveaway, peer: String) -> [String: Value] {
        var facts: [String: Value] = ["peer": .string(peer), "quantity": .int(Int(giveaway.quantity)), "channels": .int(giveaway.channelPeerIds.count), "onlyNew": .bool(giveaway.flags.contains(.onlyNewSubscribers)),
                                      "prize": giveaway.prizeDescription.map(Value.string) ?? .null, "until": .int(Int(giveaway.untilDate))]
        switch giveaway.prize {
        case let .premium(months): facts.merge(["kind": "premium", "months": .int(Int(months))]) { $1 }
        case let .stars(amount): facts.merge(["kind": "stars", "stars": .int(Int(amount))]) { $1 }
        }
        switch info {
        case let .ongoing(start, status):
            facts.merge(["completed": false, "start": .int(Int(start))]) { $1 }
            switch status {
            case .notQualified: facts["status"] = "notQualified"
            case .participating: facts["status"] = "participating"
            case .almostOver: facts["status"] = "almostOver"
            case let .notAllowed(.joinedTooEarly(date)): facts.merge(["status": "joinedTooEarly", "join": .int(Int(date))]) { $1 }
            case .notAllowed(.channelAdmin): facts["status"] = "channelAdmin"
            case .notAllowed(.disallowedCountry): facts["status"] = "disallowedCountry"
            }
        case let .finished(status, start, finish, _, activated):
            facts.merge(["completed": true, "start": .int(Int(start)), "finish": .int(Int(finish)), "activated": activated.map { .int(Int($0)) } ?? .null]) { $1 }
            switch status {
            case .notWon: facts["status"] = "notWon"
            case let .wonPremium(slug): facts.merge(["status": "wonPremium", "slug": .string(slug)]) { $1 }
            case .wonStars: facts["status"] = "wonStars"
            case .refunded: facts["status"] = "refunded"
            }
        }
        return facts
    }

    static func dialog(_ output: Value?) -> ClientDialog? {
        guard let fields = output?.fields, let title = fields["title"]?.asString, let text = fields["text"]?.asString, let ok = fields["ok"]?.asString else { return nil }
        let cancel = fields["cancel"]?.asString ?? "", whole = [text, fields["warning"]?.asString].compactMap { $0 }.joined(separator: "\n\n")
        return ClientDialog(title: title, text: whole.replacingOccurrences(of: "**", with: ""), ok: ok, cancel: cancel, single: cancel.isEmpty)
    }
}

extension ClientMain {
    func history(_ history: ClientHistory, learnMore message: Message) {
        guard history === self.history, let giveaway = message.media.first as? TelegramMediaGiveaway else { return }
        answering.set((giveawayInfo(message) |> take(1) |> deliverOnMainQueue).start(next: { [weak self, weak history] info in
            guard let self, let history, history === self.history else { return }
            let peer = giveaway.channelPeerIds.first.flatMap { message.peers[$0] }.map(self.labels.title) ?? ""
            guard let info, let dialog = ClientGiveawayCard.dialog(self.menus.value("chat.giveaway.presentation", "format", ClientGiveawayCard.facts(info, giveaway, peer: peer), slot: "output")) else { return self.failed() }
            self.app.ask(dialog) { [weak self] in if $0 == "ok", !dialog.single { self?.pages.unavailable() } }
        }))
    }
}
