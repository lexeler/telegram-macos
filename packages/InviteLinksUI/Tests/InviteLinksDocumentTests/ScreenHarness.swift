import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomTools
import XCTest

enum InviteLinksPackage {
    static let folder: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { url.deleteLastPathComponent() }
        return url
    }()

    static let documents = folder.appendingPathComponent("Sources/InviteLinksUI/Loom")

    static let strings: [String: String] = {
        var url = folder
        for _ in 0..<2 { url.deleteLastPathComponent() }
        return LoomPortableCheck.loadStrings(url.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))
    }()
}

private enum Json: Decodable {
    case null, bool(Bool), int(Int), double(Double), string(String), list([Json]), record([String: Json])

    init(from decoder: Decoder) throws {
        let single = try decoder.singleValueContainer()
        if single.decodeNil() { self = .null }
        else if let value = try? single.decode(Bool.self) { self = .bool(value) }
        else if let value = try? single.decode(Int.self) { self = .int(value) }
        else if let value = try? single.decode(Double.self) { self = .double(value) }
        else if let value = try? single.decode(String.self) { self = .string(value) }
        else if let value = try? single.decode([Json].self) { self = .list(value) }
        else { self = .record(try single.decode([String: Json].self)) }
    }

    var value: Value {
        switch self {
        case .null: return .null
        case let .bool(value): return .bool(value)
        case let .int(value): return .int(value)
        case let .double(value): return .double(value)
        case let .string(value): return .string(value)
        case let .list(items): return .list(items.map(\.value))
        case let .record(fields): return .record(LoomRecord(fields.mapValues(\.value)))
        }
    }
}

func sample(_ json: String) -> Value {
    do { return try JSONDecoder().decode(Json.self, from: Data(json.utf8)).value }
    catch { preconditionFailure("bad sample: \(error)") }
}

extension Value {
    var fields: [String: Value]? {
        if case let .record(fields) = self { return fields.dictionary }
        return nil
    }
}

struct RecordedCall {
    let name: String
    let arguments: [Value]
}

final class ScreenHarness {
    let runtime: LoomRuntime
    private(set) var calls: [RecordedCall] = []
    private var pending: [String: [LoomCall]] = [:]

    init(_ screen: String, probes: String = "", state: [String: Value] = [:], sources: [String: Value] = [:]) throws {
        LoomHostProfile.current = .telegram
        let libraries = LoomTelegramLibraries.registry()
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        let url = InviteLinksPackage.documents.appendingPathComponent("\(screen).loom")
        let document: Document
        if probes.isEmpty {
            document = try Document(data: XCTUnwrap(LoomScreenBuild.compile(file: url, prelude: prelude, libraries: libraries).binary))
        } else {
            let source = try String(contentsOf: url, encoding: .utf8) + "\nstate probeOut = nil\n" + probes + "\n"
            document = try Document(data: LoomCompiler.compile(source, prelude: prelude, libraries: libraries, trust: .app).encoded())
        }
        let box = Box()
        for name in document.functions {
            if libraries.function(name, kind: .async) != nil {
                libraries.implementAsync(name) { arguments, call in
                    call.waiveTimeout()
                    box.owner?.calls.append(RecordedCall(name: name, arguments: arguments))
                    box.owner?.pending[name, default: []].append(call)
                }
            }
            if let function = libraries.function(name) {
                switch function.kind {
                case .action:
                    libraries.implementAction(name) { arguments, _ in box.owner?.calls.append(RecordedCall(name: name, arguments: arguments)) }
                case .source:
                    let value = sources[name] ?? .null
                    libraries.implementSource(name) { _, _, update in update(value); return {} }
                case .pure where name == "format.number" || name == "format.double":
                    libraries.implement(name) { arguments in .string(arguments.first?.asInt.map(String.init) ?? "") }
                default: break
                }
            }
        }
        runtime = LoomRuntime(document: document, environment: DefaultEnvironment(strings: InviteLinksPackage.strings), initialState: state, libraries: libraries, trust: .app)
        box.owner = self
        runtime.activateSources()
        settle()
    }

    private final class Box { weak var owner: ScreenHarness? }

    func settle() {
        for _ in 0..<5 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            _ = runtime.flush()
        }
    }

    func handle(_ name: String, _ arguments: [Value] = []) {
        XCTAssertTrue(runtime.handle(name, arguments), "no handler \(name)")
        settle()
    }

    func answer(_ name: String, _ value: Value) {
        guard let call = pending[name]?.first else { return XCTFail("\(name) was not called") }
        pending[name]?.removeFirst()
        call.reply(value)
        settle()
    }

    func fail(_ name: String, _ error: Value) {
        guard let call = pending[name]?.first else { return XCTFail("\(name) was not called") }
        pending[name]?.removeFirst()
        call.fail(error)
        settle()
    }

    func calls(_ name: String) -> [[Value]] { calls.filter { $0.name == name }.map(\.arguments) }

    func state(_ name: String) -> Value? { runtime.value(of: name) }

    func element(_ id: String) -> Element? {
        var match: Element?
        let root: Element? = runtime.root
        root?.forEachDescendant { if $0.style.id == id { match = $0 } }
        return match
    }

    func texts(_ id: String) -> [String] {
        func collect(_ element: Element) -> [String] { (element.kind == .text ? [element.style.text] : []) + element.children.flatMap(collect) }
        return element(id).map(collect) ?? []
    }

    func menuActions() -> [String] {
        guard let items = calls("ui.menu").last?[1].asList else { return [] }
        return items.compactMap { item in
            guard let id = item.fields?["id"] else { return nil }
            return id.asString ?? id.fields?["action"]?.asString
        }
    }
}
