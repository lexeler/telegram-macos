import AppWiring
import CallsUI
import GroupCallScreenUI
import TelegramContext

extension SharedAccountContext: PhoneCallScreenHost {}

func installCallUIHooks() {
    installCalls(shared: { appDelegate?.sharedApplicationContextValue?.sharedContext }, accountContext: { appDelegate?.accountContext(for: $0) }, activeWindow: { appDelegate?.activeContext(for: nil)?.window }, started: observeAIAssistantCall, pickScreen: { devices, microIsOff, context, select in
        presentDesktopCapturerWindow(mode: .screencast, select: { select($0.deviceIdKey(), $1) }, devices: devices, microIsOff: microIsOff, context: context)?.window
    })
}

extension AccountContextProtocol {
    var concrete: AccountContext {
        guard let value = self as? AccountContext else {
            preconditionFailure("call packages are always driven by a concrete AccountContext")
        }
        return value
    }
}

extension SharedAccountContextProtocol {
    var concrete: SharedAccountContext {
        guard let value = self as? SharedAccountContext else {
            preconditionFailure("call packages are always driven by a concrete SharedAccountContext")
        }
        return value
    }
}
