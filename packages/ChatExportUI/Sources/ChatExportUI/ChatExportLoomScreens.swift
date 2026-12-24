import Foundation
import InputDataUI
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

public extension AppAction where Input == (PeerId, MessageHistoryAnchorIndex, Int, Atomic<ChatLocationContextHolder?>, ChatLocationInput), Output == Signal<MessageHistoryView, NoError> {
    static var chatExportLoadHistoryPage: Self { .init("chatExport.loadHistoryPage") }
}

public extension AppAction where Input == Message, Output == (String, [MessageTextEntity]) {
    static var chatExportServiceMessageText: Self { .init("chatExport.serviceMessageText") }
}

public extension AppAction where Input == (Message, TelegramMediaFile), Output == Signal<MediaResourceStatus, NoError> {
    static var chatExportFileStatus: Self { .init("chatExport.fileStatus") }
}

public enum ChatExportLoomScreens {
    private static let sectionsById: [String: FullExportSections] = [
        "personal": .personalInfo,
        "contacts": .contacts,
        "stories": .stories,
        "personal_chats": .personalChats,
        "bot_chats": .botChats,
        "private_groups": .privateGroups,
        "private_channels": .privateChannels,
        "public_groups": .publicGroups,
        "public_channels": .publicChannels,
        "sessions": .sessions,
        "other": .otherData,
    ]

    static var initialState: [String: Value] {
        guard let path = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path else { return [:] }
        return ["folder": .record(["path": .string(path)])]
    }

    static func exportChat(_ context: any AccountContextProtocol, peer: Peer, _ value: Value) {
        guard case let .record(result) = value, let settings = ChatExportSettings(result) else { return }
        startChatExport(context: context, peerId: peer.id, peerTitle: peer.displayTitle, settings: settings)
    }

    static func exportAccount(_ context: any AccountContextProtocol, _ value: Value) {
        guard case let .record(result) = value, let options = ChatExportSettings(result), let sections = result["sections"]?.asList,
              let format = result["format"]?.asInt.flatMap(Int32.init(exactly:)).flatMap(ExportFormat.init(rawValue:)) else { return }
        let settings = FullExportSettings(sections: FullExportSections(sections.compactMap { sectionsById[$0.text] }), mediaTypes: options.mediaTypes, sizeLimit: options.sizeLimit, path: options.path, format: format, encrypted: options.encrypted)
        beginFullExport(context: context, settings: settings)
    }
}
