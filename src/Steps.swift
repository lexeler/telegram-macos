import Foundation
import InAppSettings
import LoomCore
import Postbox
import Shared
import SwiftSignalKit
import TelegramCore

private func tab(_ dice: inout Dice) -> BrowserTabData.Data {
    let bot = dice.pick(bots), chat = personId(Int64(dice.roll(2) + 1)), message = MessageId(peerId: chat, namespace: 0, id: Int32(dice.roll(3)))
    let url = dice.pick(["a", "b", "c", "d"])
    switch dice.roll(7) {
    case 0: return .mainapp(bot: bot, source: dice.pick([.generic, .settings]))
    case 1: return .webapp(bot: bot, peerId: chat, buttonText: url, url: nil, payload: url, threadId: Int64(dice.roll(2)), replyTo: message, fromMenu: true)
    case 2: return .simple(bot: bot, url: url, buttonText: "", source: .settings)
    case 3: return .straight(bot: bot, peerId: chat, title: url, result: RequestWebViewResult(flags: dice.pick([[], .fullSize]), queryId: Int64(dice.roll(2)), url: url, keepAliveSignal: nil))
    case 4: return .tonsite(url: url)
    case 5: return .instantView(url: url, webPage: TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: Int64(dice.roll(3))), content: .Pending(0, nil)), anchor: dice.pick([nil, "x"]))
    default: return .game(url: url, peerId: chat, messageId: message)
    }
}

private func unique(_ data: BrowserTabData.Data, _ dice: inout Dice) -> BrowserTabData.Unique {
    if case .straight = data { return .webapp(Int64(dice.roll(4))) }
    return data.newUniqueId
}

private func external(_ dice: inout Dice) -> WebpageModalState {
    WebpageModalState(isLoading: dice.roll(2) == 0, favicon: dice.pick([nil, icons[0], icons[1], icons[2]]), title: dice.pick([nil, "one", "two"]), peer: dice.pick([nil, bots[0], bots[2]]))
}

private func text(_ state: WebpageModalState?) -> String {
    guard let state else { return "-" }
    return "\(state.title ?? "-")/\(state.isLoading)/\(icons.firstIndex { $0 === state.favicon } ?? -1)/\(state.peer?.id.toInt64() ?? 0)"
}

private func text(_ data: BrowserTabData.Data) -> String {
    switch data {
    case let .mainapp(bot, source): return "main \(bot.id.toInt64()) \(source)"
    case let .webapp(bot, peerId, a, url, b, thread, reply, menu): return "web \(bot.id.toInt64()) \(peerId.toInt64()) \(a) \(url ?? "-") \(b ?? "-") \(thread ?? -1) \(reply?.id ?? -1) \(menu)"
    case let .simple(bot, url, a, source): return "simple \(bot.id.toInt64()) \(url ?? "-") \(a) \(source)"
    case let .straight(bot, peerId, title, result): return "straight \(bot.id.toInt64()) \(peerId.toInt64()) \(title) \(result.url) \(result.queryId ?? -1) \(result.flags.rawValue)"
    case let .tonsite(url): return "ton \(url)"
    case let .instantView(url, page, anchor): return "article \(url) \(page.webpageId.id) \(anchor ?? "-")"
    case let .game(url, peerId, message): return "game \(url) \(peerId.toInt64()) \(message.id)"
    }
}

private func text(_ tab: BrowserTabData) -> String { "\(tab.index) \(tab.unique) [\(text(tab.data))] \(tab.loadingState) \(text(tab.external)) \(tab.selected) \(tab.peer?.id.toInt64() ?? 0) \(tab.data.canBeRecent)" }

public func storageStepsSIDE(seed: UInt64, count: Int) -> [String] {
    var dice = Dice(seed)
    let secrets = RecordingSecrets()
    let storage = SIDEStorage(secrets: secrets, uuids: ["11", "-22", "333"].map { $0 == "-22" ? "22" : $0 })
    return (0 ..< count).map { _ in
        let who = dice.roll(3), active = dice.pick([[who], [0, 1], [1, 2], [0, 1, 2], [0]]), bot = bots[dice.roll(2)].id
        let key = dice.roll(60) == 0 ? String(repeating: "k", count: 1025) : dice.pick(["", "a", "Key_", "b c", "é"] + (0 ..< 9).map { "k\($0)" })
        secrets.begin(failAt: dice.roll(8) == 0 ? dice.roll(12) + 1 : nil)
        let result: String
        switch dice.roll(20) {
        case 0 ... 8: result = "set " + storage.set(who, active, bot, key, dice.roll(6) == 0 ? nil : dice.pick(["", "v1", "v2", "текст \"q\""]))
        case 9 ... 12: result = "get " + storage.get(who, active, bot, key)
        case 13 ... 15: result = "check " + storage.check(who, active, bot, key)
        case 16 ... 18: result = "transfer " + storage.transfer(who, active, bot, dice.pick(["11", "22", "333", "x", "011"]))
        default: result = "clear " + storage.clear(who, active, bot)
        }
        return ([result] + secrets.calls + ["--", secrets.contents()]).joined(separator: "\n")
    }
}

public func tabStepsSIDE(seed: UInt64, count: Int) -> [String] {
    var dice = Dice(seed)
    var list = SIDETabs()
    return (0 ..< count).map { _ in
        let before = list
        let data = tab(&dice)
        let id = list.tabs.isEmpty || dice.roll(4) == 0 ? unique(data, &dice) : dice.pick(list.tabs).unique
        switch dice.roll(9) {
        case 0 ... 2: list = list.withNewTab(data, unique: unique(data, &dice), external: dice.roll(2) == 0 ? nil : external(&dice)).0
        case 3: list.select(id)
        case 4: list.select(index: dice.roll(8) - 1)
        case 5: list.setLoading(id, dice.pick([.none, .loading, .error(.generic)]))
        case 6: list.setExternal(id, external(&dice))
        case 7: list.pageReadyIds.insert("t\(dice.roll(5))")
        default: list.close(id, id: "t\(dice.roll(5))")
        }
        return "\(before == list) \(list.faviconVersion) \(list.pageReadyIds.sorted()) \(list.selected.map(text) ?? "-")\n" + list.tabs.map(text).joined(separator: "\n")
    }
}

public func equalStepsSIDE(seed: UInt64, count: Int) -> [String] {
    var dice = Dice(seed)
    return (0 ..< count).map { _ in
        let a = tab(&dice), b = tab(&dice)
        let x = external(&dice), y = external(&dice)
        return "\(a == b) \(x == y) \(text(a)) \(text(b)) \(text(x)) \(text(y))"
    }
}

public func recentStepsSIDE(seed: UInt64, count: Int) -> [String] {
    var dice = Dice(seed)
    let recents = SIDERecents()
    var seen: [BrowserTabData] = []
    return (0 ..< count).map { _ in
        let data = tab(&dice)
        let item = BrowserTabData(index: 0, unique: unique(data, &dice), data: data, external: dice.roll(3) == 0 ? external(&dice) : nil, selected: false)
        let known = seen.isEmpty ? item : dice.pick(seen)
        switch dice.roll(4) {
        case 0, 1: seen.append(item); recents.add(item)
        case 2: recents.add(known)
        default: recents.setExternal(known.unique, external(&dice))
        }
        let opened = (0 ..< dice.roll(4)).map { _ in seen.isEmpty ? item : dice.pick(seen) }
        return text(recents.external(known.unique)) + "\n" + recents.full(opened, Apps(&dice)) { opened, used, menu, recommended, recent in
            [opened.map(text), used.map(text), menu.map(text), recommended.map { "\($0.id.toInt64())" }, recent.map { "\($0.id.toInt64())" }].map { $0.joined(separator: "\n") }.joined(separator: "\n==\n")
        }
    }
}

public func permissionStepsSIDE(seed: UInt64, count: Int) -> [String] {
    var dice = Dice(seed)
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("compare-SIDE-\(UUID().uuidString)")
    let postbox = openDatabase(folder)
    defer { Postbox.sharedQueue.sync { try? FileManager.default.removeItem(at: folder) } }
    return (0 ..< count).map { _ in
        let id = dice.pick([1, 2, 9_000_000_000] as [Int64]), kind = dice.roll(5), flags = (dice.roll(2) == 0, dice.roll(2) == 0)
        let result = wait(updatePermissionsSIDE(postbox, personId(id)) { old in
            switch kind {
            case 0: return nil
            case 1, 2: return .init(location: .init(isRequested: flags.0, isAllowed: flags.1), emojiStatus: old?.emojiStatus)
            case 3: return .init(location: old?.location, emojiStatus: .init(isRequested: flags.0))
            default: return old
            }
        })
        let stored = [1, 2, 9_000_000_000].map { (id: Int64) -> String in
            let key = ValueBoxKey(length: 8)
            key.setInt64(0, value: id)
            return wait(postbox.transaction { transaction -> String in
                guard let entry = transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: ApplicationSpecificItemCacheCollectionId.webAppPermissionsState, key: key)) else { return "none" }
                return entry.data.base64EncodedString()
            })
        }
        return result + " " + stored.joined(separator: " ")
    }
}
