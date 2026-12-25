import FeatureScreensUI
import Foundation
import InputDataUI
import LoomUI
import PeerInfoUI
import Postbox
import StatisticsUI
import SwiftSignalKit
import TelegramContext
import TelegramHelpers

extension AppHooks {
    static func installPeerInfo() {
        var loadingFragments = Set<PeerId>()
        AppActions.register(.peerInfoOpenFragment) { context, input in
            let (peerId, subject, copy) = input
            guard loadingFragments.insert(peerId).inserted else { return }
            let fragmentSubject: FragmentItemInfoScreenSubject
            switch subject {
            case let .username(value, _): fragmentSubject = .username(value)
            case let .phoneNumber(value): fragmentSubject = .phoneNumber(value)
            }
            let item = FragmentItemInitialData(context: context, peerId: peerId, subject: fragmentSubject)
                |> deliverOnMainQueue
                |> afterDisposed { loadingFragments.remove(peerId) }
            let lookup = peerInfoActionWait()?(item) ?? pendingToast(item, for: context.window)
            _ = lookup.startStandalone(next: { data in
                switch subject {
                case let .username(value, isMain):
                    if !isMain, let data {
                        LoomScreens.present("wallet.collectible", context: context, state: data.screenState)
                    } else {
                        let link = ShareLinkObject(context, link: "https://t.me/\(value)")
                        LoomScreens.present("share.modal", context: link.context, state: ["collectible": data?.usernameDetails ?? .null], native: ["share": link], window: context.window)
                    }
                case let .phoneNumber(value):
                    if let data {
                        LoomScreens.present("fragment.collectible", context: context, state: data.screenState)
                    } else {
                        copy(formatPhoneNumber(context: context, number: value))
                    }
                }
            })
        }
    }
}
