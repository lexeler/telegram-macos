import ChatListUI
import ChatUI
import Foundation
import LoomUI
import SettingsUI

/// The shell of the main window. `MainShellCore` leaves the items of the menu of the Settings tab to its subclass, as the Mac's does in `MainViewController`.
final class StartShell: MainShellCore<StartContext> {
    /// A chat is a page of the chat pane: leaving the Settings tab goes back to the last one. The profile of a person joins it with PeerInfoUI.
    override func isChatPane(_ page: LoomScreenHost) -> Bool {
        super.isChatPane(page) || ChatController<StartContext>.binding(page) != nil
    }

    /// The bar of the tabs draws its icons and its colours when it is laid out, so a new theme has to ask for that.
    override func themeChanged() {
        tabController.controller.view.needsLayout = true
    }

    override func performSettingsAction(_ action: String) {
        switch action {
        case "toggleDark": toggleDarkMode(context: context)
        default: break
        }
    }
}
