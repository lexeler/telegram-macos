import LoomSignalBridge
import Strings

enum StartMenuKeys {
    static func install(in window: PortableWindow, quit: @escaping () -> Void, minimize: @escaping () -> Void, close: @escaping () -> Void) {
        for (key, action) in [(KeyboardKey.Q, quit), (.M, minimize), (.W, close)] {
            window.set(key, .command, with: window) { event in
                guard event.modifiers.isDisjoint(with: [.shift, .option, .control]) else { return .rejected }
                action()
                return .invoked
            }
        }
    }
}
