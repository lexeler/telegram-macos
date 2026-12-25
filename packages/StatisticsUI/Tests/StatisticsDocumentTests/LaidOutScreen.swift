import Foundation
import LoomCompiler
@_spi(LoomTools) import LoomCore
import LoomTelegram
@_spi(LoomDesktop) import LoomTools
import LoomUI

final class LaidOutScreen: LoomTestScreen {
    static let folder: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<3 { url.deleteLastPathComponent() }
        return url.appendingPathComponent("Sources/StatisticsUI/Loom")
    }()

    private static let english: [String: String] = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return LoomPortableCheck.loadStrings(url.appendingPathComponent("Telegram-Mac/en.lproj/Localizable.strings"))
    }()

    let test: LoomTestState
    let host: LoomLayerHost
    var runtime: LoomRuntime { host.runtime }
    private let loadMore = LoomLoadMoreTracker()
    private weak var focused: Element?

    init(_ document: Document, registry: LoomLibraries, scenario: LoomScenario) throws {
        test = try LoomTestState(scenario, for: document, registry: registry)
        var context = LoomUIContext(theme: .light, localize: { scenario.strings[$0]?.asString ?? Self.english[$0] ?? $0 })
        context.libraries = test.libraries(registry, for: document)
        host = LoomLayerHost(document: document, context: context, initialState: scenario.state, size: test.size(for: document), trust: .app,
                             startsSources: false, rendersInitially: false)
        host.layoutEngine.rightToLeft = scenario.direction == "rtl"
        host.onEmit = { [weak self] name, arguments in self?.test.record(name, arguments) }
        test.installClocks(on: host.runtime)
        host.runtime.activateSources()
        update()
    }

    private static func document(_ name: String) throws -> (Document, LoomLibraries) {
        let file = folder.appendingPathComponent(name + ".loom")
        let registry = try LoomPortableCheck.fixtureRegistry(for: file, base: LoomHostProfile.telegram.libraries())
        let prelude = try LoomCompiler.PreparedPrelude(LoomHostProfile.telegram.prelude ?? "")
        return (try LoomPortableCheck.compileScreen(file, prelude: prelude, registry: registry), registry)
    }

    static func open(_ name: String, _ change: (inout LoomScenario) -> Void) throws -> LaidOutScreen {
        let (document, registry) = try document(name)
        var scenario = try LoomScenarioFile.load(beside: folder.appendingPathComponent(name + ".loom")).resolve(nil)
        change(&scenario)
        return try LaidOutScreen(document, registry: registry, scenario: scenario)
    }

    static func run(_ name: String, block: String) throws -> LoomTestReport {
        try LoomTestReport.run(folder.appendingPathComponent(name + ".test.loom"), filter: block, scenario: nil) { screen in
            let (document, registry) = try document(screen.deletingPathExtension().lastPathComponent)
            return { scenario in try LaidOutScreen(document, registry: registry, scenario: scenario) }
        }
    }

    func update() {
        host.updateNow()
        loadMore.check(runtime) { id in _ = runtime.handle("loadMore", [.string(id)]) }
        host.updateNow()
    }

    func settle() {
        _ = RunLoop.current.run(mode: .default, before: .distantPast)
        update()
    }

    func pinShift(_ element: Element) -> CGFloat { 0 }

    func isVisible(_ element: Element) -> Bool {
        !sequence(first: element, next: { $0.parent }).contains { $0.style.hidden }
    }

    func hiddenReason(_ element: Element) -> String? { isVisible(element) ? nil : "it or a view around it is hidden" }
    func tapProblem(_ element: Element) -> String? { hiddenReason(element) }

    func tap(_ element: Element, at local: CGPoint?) -> Bool {
        guard isVisible(element) else { return false }
        if element.style.disabled { return true }
        guard let owner = tappable(element), let action = owner.style.onTap else { return false }
        runtime.perform(action: action, on: owner, directInput: true)
        return true
    }

    private func tappable(_ element: Element) -> Element? {
        if let above = sequence(first: element, next: { $0.parent }).first(where: { $0.style.onTap != nil }) { return above }
        var below: Element?
        func visit(_ node: Element) {
            guard below == nil, !node.style.hidden else { return }
            if node.style.onTap != nil { below = node; return }
            node.children.forEach(visit)
        }
        element.children.forEach(visit)
        return below
    }

    func enter(_ text: String, into element: Element) -> Bool { false }
    func openMenu(of element: Element, at local: CGPoint?) -> Bool { false }
    func focus(on element: Element) { focused = element }
    func press(_ key: String) -> Bool {
        if key == "return", let focused, tap(focused, at: nil) { return true }
        return runtime.handle("key", [.string(key)])
    }
    func scroll(_ element: Element, by distance: Double) {}
    func select(_ index: Int, in element: Element) -> Bool { false }
    func move(_ element: Element, to index: Int) -> String? { "rows cannot be moved without a window" }

    var shown: [(text: String, frame: CGRect)] {
        var result: [(String, CGRect)] = []
        func visit(_ element: Element) {
            guard !element.style.hidden, element.style.opacity > 0 else { return }
            let frame = host.frame(of: element)
            if !element.style.text.isEmpty, frame.width > 0, frame.height > 0 { result.append((element.style.text, frame)) }
            element.children.forEach(visit)
        }
        visit(runtime.root)
        return result
    }
}
