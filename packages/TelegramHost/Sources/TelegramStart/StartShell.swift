import ChatListUI
import Foundation
import SettingsUI

/// The shell of the main window. `MainShellCore` leaves the items of the menu of the Settings tab to its subclass, as the Mac's does in `MainViewController`.
final class StartShell: MainShellCore<StartContext> {
    override func performSettingsAction(_ action: String) {
        switch action {
        case "toggleDark": toggleDarkMode(context: context)
        default: break
        }
    }
}
