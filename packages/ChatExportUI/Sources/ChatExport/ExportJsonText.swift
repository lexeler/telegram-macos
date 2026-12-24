import Foundation

package enum ExportJsonText {
    private static let hex = Array("0123456789abcdef".utf8)
    private static let maximumDepth = 64

    package static func prettySorted(_ object: [String: Any]) -> [UInt8]? {
        var writer = Writer()
        guard writer.object(object, level: 0) else { return nil }
        return writer.bytes
    }

    private struct Writer {
        var bytes: [UInt8] = []

        init() {
            bytes.reserveCapacity(512)
        }

        mutating func indent(_ level: Int) {
            for _ in 0 ..< level {
                bytes.append(32)
                bytes.append(32)
            }
        }

        mutating func string(_ value: String) {
            bytes.append(34)
            let source = Array(value.utf8)
            var start = 0
            for index in 0 ..< source.count {
                let byte = source[index]
                guard byte < 32 || byte == 34 || byte == 92 || byte == 47 else { continue }
                bytes.append(contentsOf: source[start ..< index])
                start = index + 1
                bytes.append(92)
                switch byte {
                case 34, 92, 47: bytes.append(byte)
                case 8: bytes.append(98)
                case 12: bytes.append(102)
                case 10: bytes.append(110)
                case 13: bytes.append(114)
                case 9: bytes.append(116)
                default:
                    bytes.append(contentsOf: [117, 48, 48, ExportJsonText.hex[Int(byte >> 4)], ExportJsonText.hex[Int(byte & 15)]])
                }
            }
            bytes.append(contentsOf: source[start...])
            bytes.append(34)
        }

        mutating func integer(_ value: Int64) {
            bytes.append(contentsOf: String(value).utf8)
        }

        mutating func object(_ value: [String: Any], level: Int) -> Bool {
            guard level < ExportJsonText.maximumDepth else { return false }
            if value.isEmpty {
                bytes.append(123)
                bytes.append(10)
                bytes.append(10)
                indent(level)
                bytes.append(125)
                return true
            }
            var keys: [String] = []
            keys.reserveCapacity(value.count)
            for key in value.keys {
                guard ExportJsonText.isPlainKey(key) else { return false }
                keys.append(key)
            }
            keys.sort { $0.utf8.lexicographicallyPrecedes($1.utf8) }
            bytes.append(123)
            bytes.append(10)
            var first = true
            for key in keys {
                if !first {
                    bytes.append(44)
                    bytes.append(10)
                }
                first = false
                indent(level + 1)
                string(key)
                bytes.append(32)
                bytes.append(58)
                bytes.append(32)
                guard let item = value[key], self.value(item, level: level + 1) else { return false }
            }
            bytes.append(10)
            indent(level)
            bytes.append(125)
            return true
        }

        mutating func array(_ value: [Any], level: Int) -> Bool {
            guard level < ExportJsonText.maximumDepth else { return false }
            if value.isEmpty {
                bytes.append(91)
                bytes.append(10)
                bytes.append(10)
                indent(level)
                bytes.append(93)
                return true
            }
            bytes.append(91)
            bytes.append(10)
            var first = true
            for item in value {
                if !first {
                    bytes.append(44)
                    bytes.append(10)
                }
                first = false
                indent(level + 1)
                guard self.value(item, level: level + 1) else { return false }
            }
            bytes.append(10)
            indent(level)
            bytes.append(93)
            return true
        }

        mutating func value(_ value: Any, level: Int) -> Bool {
            let kind = type(of: value)
            if kind == String.self {
                string(value as! String)
            } else if kind == Int.self {
                integer(Int64(value as! Int))
            } else if kind == Int64.self {
                integer(value as! Int64)
            } else if kind == Int32.self {
                integer(Int64(value as! Int32))
            } else if kind == Double.self {
                let number = value as! Double
                let magnitude = number.magnitude
                guard magnitude >= 0.0001, magnitude < 1e15 else { return false }
                var text = number.description
                if text.hasSuffix(".0") { text.removeLast(2) }
                bytes.append(contentsOf: text.utf8)
            } else if kind == Bool.self {
                bytes.append(contentsOf: (value as! Bool) ? [116, 114, 117, 101] : [102, 97, 108, 115, 101])
            } else if kind == [String: Any].self {
                return object(value as! [String: Any], level: level)
            } else if kind == [Any].self {
                return array(value as! [Any], level: level)
            } else if kind == [[String: Any]].self {
                return array(value as! [[String: Any]], level: level)
            } else if kind == [String].self {
                return array(value as! [String], level: level)
            } else if kind == [String: String].self {
                return object(value as! [String: String], level: level)
            } else {
                return false
            }
            return true
        }
    }

    private static func isPlainKey(_ key: String) -> Bool {
        key.utf8.allSatisfy { $0 >= 97 && $0 <= 122 || $0 == 95 }
    }
}
