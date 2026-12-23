import Foundation
import LoomCore

final class ClientMenus {
    private unowned let app: ClientApp
    private var documents: [String: Screen] = [:]

    init(_ app: ClientApp) { self.app = app }

    private func document(_ id: String) -> Screen? {
        if let known = documents[id] { return known }
        do {
            let made = try app.screen(id, libraries: { _ in })
            documents[id] = made
            return made
        } catch {
            Log.warn("\(error)")
            return nil
        }
    }

    func ask(_ id: String, _ handler: String, _ arguments: [Value], from slot: String = "output") -> Value {
        guard let screen = document(id), screen.send(handler, arguments) else { return .null }
        return screen.value(slot)
    }

    func items(_ id: String, _ facts: [String: Value], supported: Set<String>, custom: [String: [Value]] = [:], handler: String = "menu") -> [Value] {
        Self.kept(ask(id, handler, [.record(LoomRecord(facts))], from: "items").asList ?? [], supported, custom)
    }

    static func name(_ id: Value?) -> String { id?.asString ?? id?.asList?.first?.asString ?? "" }

    static func kept(_ items: [Value], _ supported: Set<String>, _ custom: [String: [Value]] = [:]) -> [Value] {
        var result: [Value] = []
        for item in items {
            guard var fields = item.fields else { continue }
            if fields["separator"]?.isTruthy == true {
                if let last = result.last, last.fields?["separator"] == nil { result.append(item) }
                continue
            }
            if let rows = fields["custom"]?.asString.flatMap({ custom[$0] }) {
                result += rows
                continue
            }
            if let inner = fields["items"]?.asList {
                let inner = kept(inner, supported)
                fields["items"] = inner.isEmpty ? nil : .list(inner)
                if inner.isEmpty, fields["id"] ?? .null == .null { continue }
            } else if fields["custom"] != nil || !supported.contains(name(fields["id"])) {
                continue
            }
            result.append(.record(LoomRecord(fields)))
        }
        if result.last?.fields?["separator"] != nil { result.removeLast() }
        return result
    }

    static func shown(_ items: [Value], back: String?) -> [Value] {
        let rows = items.map { item -> Value in
            guard let fields = item.fields else { return ["title": item] }
            var row = fields
            row["key"] = nil
            row["icon"] = nil
            if let icon = fields["icon"]?.asString, icon.hasPrefix("menu_") { row["lottie"] = .string(icon) }
            return .record(LoomRecord(row))
        }
        return back.map { [["title": .string($0), "image": "theme:Icon_NavigationBack:text"], ["separator": true]] + rows } ?? rows
    }
}
