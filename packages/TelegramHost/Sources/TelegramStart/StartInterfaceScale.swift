import InAppSettings
import LoomNavigation
import SwiftSignalKit

/// The slider "Interface scale" of the settings scales the main window, at the start and with every change.
final class StartInterfaceScale {
    private let subscription: Disposable

    init() {
        subscription = (FastSettings.interfaceScaleSignal |> deliverOnMainQueue).start(next: LoomWindowScale.shared.setPercent)
    }

    deinit {
        subscription.dispose()
    }
}
