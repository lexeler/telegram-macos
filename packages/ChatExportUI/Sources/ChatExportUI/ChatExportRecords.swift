import Foundation
import LoomCore

private let unlimitedSizeLimit: Int32 = -1

func sizeLimitBytes(_ mb: Int32) -> Int64 {
    if mb == unlimitedSizeLimit {
        return Int64.max
    }
    return Int64(mb) * 1024 * 1024
}

extension ChatExportSettings {
    private static let mediaById: [String: ChatExportMediaTypes] = [
        "_id_export_photos": .photos,
        "_id_export_video_files": .videoFiles,
        "_id_export_voice": .voiceMessages,
        "_id_export_video_messages": .videoMessages,
        "_id_export_stickers": .stickers,
        "_id_export_gifs": .gifs,
        "_id_export_files": .files,
    ]

    init?(_ result: LoomRecord) {
        guard let media = result["media"]?.asList, let size = result["size"]?.asInt.flatMap(Int32.init(exactly:)),
              let path = result["path"]?.asString, !path.isEmpty else { return nil }
        self.init(
            mediaTypes: ChatExportMediaTypes(media.compactMap { Self.mediaById[$0.text] }),
            sizeLimit: sizeLimitBytes(size), path: path,
            fromTimestamp: result["from"]?.asInt.map { Int32(clamping: $0) },
            untilTimestamp: result["until"]?.asInt.map { Int32(clamping: $0) },
            encrypted: result["encrypted"]?.isTruthy == true
        )
    }
}

extension ExportFailure {
    var value: Value {
        .record(["kind": .string(kind.rawValue), "detail": detail.map(Value.string) ?? .null, "required": required.map { .int(Int($0)) } ?? .null, "available": available.map { .int(Int($0)) } ?? .null])
    }
}

extension ExportState {
    func value(password: String? = nil) -> Value {
        var state: [String: Value] = ["downloadsMedia": .bool(downloadsMedia), "secret": password.map(Value.string) ?? .null]
        if case let .chat(title) = kind {
            state["peerTitle"] = .string(title)
        }
        switch update {
        case let .progress(progress):
            state["phase"] = "progress"
            state["stage"] = progress.stage.map { .string($0.rawValue) } ?? .null
            state["chatIndex"] = .int(progress.chatIndex)
            state["chatCount"] = .int(progress.chatCount)
            state["peerId"] = progress.peerId.map { .string(String($0)) } ?? .null
            state["processed"] = .int(progress.processed)
            state["total"] = .int(progress.total)
            state["media"] = progress.media.map { .record(["name": .string($0.name), "fraction": .double(Double($0.progress))]) } ?? .null
            state["failed"] = failedValue(progress.failedChats)
        case let .encrypting(fraction):
            state["phase"] = "encrypting"
            state["fraction"] = .double(Double(fraction))
        case let .completed(_, failedChats, _):
            state["phase"] = "completed"
            state["failed"] = failedValue(failedChats)
        case let .failed(failure):
            state["phase"] = "failed"
            state["failure"] = failure.value
        case nil:
            state["phase"] = "preparing"
        }
        return .record(LoomRecord(state))
    }

    private func failedValue(_ chats: [ExportFailedChat]) -> Value {
        .list(chats.map { .record(["peerId": .string(String($0.peerId)), "reason": $0.reason.value]) })
    }
}
