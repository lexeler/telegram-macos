import Foundation
import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

public struct Dice {
    private var state: UInt64
    public init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    public mutating func roll(_ count: Int) -> Int {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Int((state >> 16) % UInt64(count))
    }
    public mutating func pick<T>(_ values: [T]) -> T { values[roll(values.count)] }
}

public final class RecordingSecrets: PlatformSecrets {
    private let lock = NSLock()
    public private(set) var values: [String: [String: Data]] = [:]
    public private(set) var calls: [String] = []
    public var failAt: Int?
    public init() {}

    public func begin(failAt: Int?) { lock.withLock { calls = []; self.failAt = failAt } }

    private func use<T>(_ name: String, _ body: () throws -> T) throws -> T {
        try lock.withLock {
            calls.append(name)
            if failAt == calls.count { throw PlatformSecretsError.failed }
            return try body()
        }
    }
    public func accounts(service: String) throws -> [String] { try use("accounts \(service)") { (values[service] ?? [:]).keys.sorted() } }
    public func read(service: String, account: String) throws -> Data? { try use("read \(service) \(account)") { values[service]?[account] } }
    public func add(_ secret: Data, service: String, account: String) throws {
        try use("add \(service) \(account)") {
            guard values[service]?[account] == nil else { throw PlatformSecretsError.duplicate }
            values[service, default: [:]][account] = secret
        }
    }
    public func replace(_ secret: Data, service: String, account: String) throws -> Bool {
        try use("replace \(service) \(account)") {
            guard values[service]?[account] != nil else { return false }
            values[service]?[account] = secret
            return true
        }
    }
    public func remove(service: String, account: String) throws { try use("remove \(service) \(account)") { values[service]?[account] = nil } }

    public func contents() -> String {
        lock.withLock {
            var lines: [String] = []
            for service in values.keys.sorted() {
                let stored = values[service]!
                for account in stored.keys.sorted() {
                    let content: String = Self.text(stored[account]!)
                    lines.append("\(service) \(account) \(content)")
                }
            }
            return lines.joined(separator: "\n")
        }
    }

    private struct Record: Decodable { let timestamp: Int32; let accountName: String; let value: String }

    private static func text(_ data: Data) -> String {
        let decoder = JSONDecoder()
        guard let record: Record = try? decoder.decode(Record.self, from: data) else { return data.base64EncodedString() }
        let names: [String] = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any]).map { Array($0.keys) } ?? []
        return "\(names.sorted()) \(record.accountName) \(record.value)"
    }
}

public func wait<T, E>(_ signal: Signal<T, E>) -> String {
    let done = DispatchSemaphore(value: 0)
    let result = Atomic<[String]>(value: [])
    let note: (String) -> Void = { line in _ = result.modify { (lines: [String]) -> [String] in lines + [line] } }
    let disposable = signal.start(next: { value in note("next \(value)") }, error: { error in note("error \(error)"); done.signal() }, completed: { note("completed"); done.signal() })
    let late = done.wait(timeout: .now() + 20) == .timedOut
    disposable.dispose()
    return result.with { $0 }.joined(separator: "; ") + (late ? "; never finished" : "")
}

public func personId(_ id: Int64) -> PeerId { PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)) }

private func makeBot(_ id: Int64) -> EnginePeer {
    let name: String = id == 3 ? "age" : "bot\(id)"
    let flags: BotUserInfoFlags = id == 6 ? [] : [.hasWebApp]
    let info: BotUserInfo? = id == 5 ? nil : BotUserInfo(flags: flags, inlinePlaceholder: nil)
    return EnginePeer(TelegramUser(id: personId(id), accessHash: nil, firstName: "Bot \(id)", lastName: nil, username: name, phone: nil, photo: [],
                                   botInfo: info, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                                   storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
}

public let bots: [EnginePeer] = (1 ... 14).map { makeBot(Int64($0)) }

public let icons: [LoomPixelImage] = (0 ..< 3).map { _ in LoomPixelImage(width: 1, height: 1, bytesPerRow: 4, pixels: [0, 0, 0, 255])! }

public func openDatabase(_ folder: URL) -> Postbox {
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(repeating: 1, count: 32))!, salt: .init(data: Data(repeating: 2, count: 16))!)
    let box = Atomic<Postbox?>(value: nil)
    let done = DispatchSemaphore(value: 0)
    _ = openPostbox(basePath: folder.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 0,
                    isMainProcess: true, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: true).start(next: { result in
        if case let .postbox(postbox) = result { _ = box.swap(postbox); done.signal() }
    })
    done.wait()
    return box.with { $0! }
}

public struct Apps {
    public var recommended: [Int64]?
    public var recent: [Int64]
    public var hidden: Set<Int64>
    public var unknown: Set<Int64>

    public init(_ dice: inout Dice) {
        func ids(_ limit: Int) -> [Int64] { var left = Array(1 ... Int64(bots.count)), out: [Int64] = []; for _ in 0 ..< dice.roll(limit) { out.append(left.remove(at: dice.roll(left.count))) }; return out }
        recommended = dice.roll(5) == 0 ? nil : ids(14)
        recent = ids(14)
        hidden = Set(ids(4))
        unknown = Set(ids(4))
    }

    public func peers(_ ids: [PeerId]) -> [PeerId: EnginePeer] {
        Dictionary(uniqueKeysWithValues: Set(ids).filter { !unknown.contains($0.id._internalGetInt64Value()) }.map { id in (id, bots.first { $0.id == id }!) })
    }
}
