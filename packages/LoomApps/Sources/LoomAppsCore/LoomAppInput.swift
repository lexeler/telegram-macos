import Foundation
import LoomCore

/// A pointer, wheel, key or text event that Telegram passes on to a windowed app. Positions are in points of the app's window.
public struct LoomAppInput: Equatable {
    public enum Kind: String, CaseIterable {
        case move, down, up, leave, wheel, key, keyUp, text
    }

    public static let maximumTextCharacters = 64
    public static let maximumWheel = 10_000.0
    public static let keyNames: Set<String> = Set(["enter", "backspace", "delete", "left", "right", "up", "down", "home", "end", "tab", "escape", "pageup", "pagedown", "space", "menu"]
        + "abcdefghijklmnopqrstuvwxyz0123456789".map(String.init))

    public var kind: Kind
    public var x = 0.0
    public var y = 0.0
    public var button = 0
    public var clicks = 1
    /// shift 1, control 2, option 4, command 8
    public var modifiers = 0
    public var dx = 0.0
    public var dy = 0.0
    public var precise = false
    public var key = ""
    public var text = ""

    public init(_ kind: Kind) { self.kind = kind }

    public var frame: LoomAppFrame {
        var fields: [String: Value] = ["kind": .string(kind.rawValue)]
        switch kind {
        case .move, .leave:
            fields["x"] = .double(x)
            fields["y"] = .double(y)
            fields["mods"] = .int(modifiers)
        case .down, .up:
            fields["x"] = .double(x)
            fields["y"] = .double(y)
            fields["button"] = .int(button)
            fields["clicks"] = .int(clicks)
            fields["mods"] = .int(modifiers)
        case .wheel:
            fields["x"] = .double(x)
            fields["y"] = .double(y)
            fields["dx"] = .double(dx)
            fields["dy"] = .double(dy)
            fields["precise"] = .bool(precise)
        case .key, .keyUp:
            fields["key"] = .string(key)
            fields["mods"] = .int(modifiers)
        case .text:
            fields["text"] = .string(text)
        }
        return LoomAppFrame(.input, fields)
    }

    /// Nil unless every field is in range: finite positions inside the window, a known key, at most 64 characters of text without control characters.
    public init?(_ frame: LoomAppFrame, windowWidth: Int, windowHeight: Int) {
        guard frame.message == .input, let name = frame.string("kind"), let kind = Kind(rawValue: name) else { return nil }
        self.init(kind)
        func point() -> Bool {
            guard let px = frame.double("x"), let py = frame.double("y"), px.isFinite, py.isFinite,
                  px >= 0, py >= 0, px <= Double(windowWidth), py <= Double(windowHeight) else { return false }
            (x, y) = (px, py)
            return true
        }
        func flags() -> Bool {
            guard let mods = frame.exactInt("mods"), (0...15).contains(mods) else { return false }
            modifiers = mods
            return true
        }
        switch kind {
        case .move, .leave:
            guard point(), flags() else { return nil }
        case .down, .up:
            guard point(), flags(), let button = frame.exactInt("button"), (0...2).contains(button), let clicks = frame.exactInt("clicks"), (1...3).contains(clicks) else { return nil }
            (self.button, self.clicks) = (button, clicks)
        case .wheel:
            guard point(), let dx = frame.double("dx"), let dy = frame.double("dy"), dx.isFinite, dy.isFinite,
                  abs(dx) <= Self.maximumWheel, abs(dy) <= Self.maximumWheel, let precise = frame.bool("precise") else { return nil }
            (self.dx, self.dy, self.precise) = (dx, dy, precise)
        case .key, .keyUp:
            guard let key = frame.string("key"), Self.keyNames.contains(key), flags() else { return nil }
            self.key = key
        case .text:
            guard let text = frame.string("text"), !text.isEmpty, text.count <= Self.maximumTextCharacters,
                  !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else { return nil }
            self.text = text
        }
    }
}
