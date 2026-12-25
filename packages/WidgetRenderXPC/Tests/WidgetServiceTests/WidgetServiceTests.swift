import Foundation
import IsolatedProcess
import IsolatedServiceChecks
import PlatformServices
import WidgetRenderContract
import XCTest
@testable import WidgetRenderXPC

private final class Surface: PlatformSurface {
    var frame: CGRect { .zero }
    var isShown: Bool { true }
    var shownOpacity: Float { 1 }
    var fillAlpha: CGFloat { 0 }
    var hasContents: Bool { false }
    var isMoving: Bool { false }
    var parentSurface: PlatformSurface? { nil }
    var childSurfaces: [PlatformSurface] { [] }
}

private final class Host: PlatformRemoteWidgetHost {
    weak var owner: PlatformRemoteWidgetOwner?
    var frame = CGRect(x: 0, y: 0, width: 320, height: 200)
    var isHidden = false
    var alphaValue: CGFloat = 1
    var frames: [PlatformFrameSurface] = []
    let surfaces: PlatformSurface = Surface()

    var windowVisible: Bool { true }
    var viewport: (top: Double, height: Double)? { (top: 0, height: 200) }
    var bounds: CGRect { CGRect(origin: .zero, size: frame.size) }
    var exposedBounds: CGRect { bounds }
    var isConcealed: Bool { false }
    var isFlipped: Bool { true }
    var hostWindow: PlatformWindow? { nil }
    var parentHost: PlatformHost? { nil }
    var subhosts: [PlatformHost] { [] }

    func show(_ surface: PlatformFrameSurface, frame _: CGRect, scale _: CGFloat) { frames.append(surface) }
    func clearContent() {}
    func isWithin(_: PlatformHost) -> Bool { false }
    func point(_ point: CGPoint, toHost _: PlatformHost?) -> CGPoint { point }
    func point(_ point: CGPoint, fromHost _: PlatformHost?) -> CGPoint { point }
    func rect(_ rect: CGRect, toHost _: PlatformHost?) -> CGRect { rect }
    func rect(_ rect: CGRect, fromHost _: PlatformHost?) -> CGRect { rect }
    func attachSlot(_: PlatformHost, below _: PlatformHost?) {}
    func removeFromSuperview() {}
    func deliver(_: PlatformInputEvent) {}
    func observeLayout(_: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
}

final class WidgetServiceTests: XCTestCase {
    private var programs: URL!
    private var channels: IsolatedChannels!

    override func setUpWithError() throws {
        programs = try IsolatedHelperFolder.make([WidgetServiceHelper.name: "WidgetService"])
        let platform = Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: programs))
        channels = WidgetServiceHelper.channels { platform.isolatedService(WidgetServiceHelper.helper) }
    }

    override func tearDown() {
        channels = nil
        IsolatedHelperFolder.remove(programs)
    }

    private func widget(_ host: Host) -> RemoteWidgetRenderer {
        RemoteWidgetRenderer(channels: channels, host: host, theme: "light", width: 320, selectsTextByDefault: false)
    }

    private static func page(_ style: String) -> String {
        """
        {"type":"ops","ops":[{"op":"el","id":2,"tag":"html","adopt":"html","attrs":[]},{"op":"el","id":3,"tag":"head","adopt":"head","attrs":[]},
        {"op":"el","id":4,"tag":"body","adopt":"body","attrs":[["style","margin:0"]]},{"op":"el","id":10,"tag":"div","attrs":[["style","width:320px;height:200px;\(style)"]]},
        {"op":"ins","parent":4,"id":10,"before":null}]}
        """
    }

    private func wait(_ what: String, _ isDone: () -> Bool) {
        let limit = Date(timeIntervalSinceNow: 20)
        while !isDone(), Date() < limit { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertTrue(isDone(), what)
    }

    private func mapped(_ helper: HelperProcesses.ID) -> Int {
        (try? HelperProcesses.status("\(helper)"))?["VmSize"].flatMap { $0.split(separator: " ").first }.flatMap { Int($0) }.map { $0 / 1024 } ?? Int.max / 2
    }

    private func middle(_ frame: PlatformFrameSurface?) -> [UInt8] {
        guard let frame, let bytes = frame.copyBytes(offset: 100 * frame.bytesPerRow + 160 * 4, count: 4) else { return [] }
        return [UInt8](bytes)
    }

    func testAWidgetIsDrawnAndDrawnAgainWhenItChanges() {
        let host = Host(), widget = widget(host)
        defer { widget.destroy() }
        widget.send(Self.page("background:#f00"))
        wait("the first frame") { middle(host.frames.last) == [0, 0, 255, 255] }
        let first = host.frames.last
        widget.send(##"{"type":"ops","ops":[{"op":"style","id":10,"name":"background","value":"#00f"}]}"##)
        wait("the changed frame") { middle(host.frames.last) == [255, 0, 0, 255] }
        XCTAssertEqual(middle(first), [0, 0, 255, 255], "a frame the app has stays as it was")
        XCTAssertNil(widget.deathReason)
    }

    func testAWidgetTakesTheColorsOfTheTheme() {
        let host = Host(), widget = widget(host)
        defer { widget.destroy() }
        let luma = [0.299, 0.587, 0.114]
        widget.colorMatrix = luma + luma + luma
        widget.send(Self.page("background:#f00"))
        wait("a gray frame") { middle(host.frames.last) == [76, 76, 76, 255] }
        XCTAssertFalse(host.frames.contains { middle($0) == [0, 0, 255, 255] }, "no frame shows the widget's own colors first")
        widget.colorMatrix = luma + luma.map { $0 * 128 / 255 } + [0, 0, 0]
        wait("a tinted frame, though the widget did not change") { middle(host.frames.last) == [0, 38, 76, 255] }
        widget.colorMatrix = nil
        wait("the widget's own colors") { middle(host.frames.last) == [0, 0, 255, 255] }
        XCTAssertNil(widget.deathReason)
    }

    func testTheRendererAnswersTheWidgetsQuestions() {
        let widget = widget(Host())
        defer { widget.destroy() }
        var answers: [String] = []
        widget.onMessage = { answers.append($0) }
        widget.send(Self.page("background:#f00"))
        widget.send(#"{"type":"query","qid":7,"query":{"q":"rect","id":10}}"#)
        wait("the answer") { answers.contains { $0.contains("\"qid\":7") && $0.contains("320") } }
    }

    func testAMessageOutOfBoundsEndsThatWidgetAlone() {
        let other = Host(), neighbour = widget(other)
        defer { neighbour.destroy() }
        neighbour.send(Self.page("background:#f00"))
        wait("the neighbour's frame") { !other.frames.isEmpty }
        let deep = "{\"type\":" + String(repeating: "[", count: 1000) + String(repeating: "]", count: 1000) + "}"
        for message in [#"{"type":"anim","anims":[{"aid":1e300,"remove":true}]}"#, #"{"type":"ops","ops":[{"op":"rm","id":9000000000}]}"#, deep, "{", "[]"] {
            let host = Host(), hostile = widget(host)
            hostile.send(message)
            wait("the widget ends after \(message.prefix(40))") { hostile.deathReason != nil }
            XCTAssertTrue(host.frames.isEmpty)
            hostile.destroy()
        }
        let count = other.frames.count
        neighbour.send(##"{"type":"ops","ops":[{"op":"style","id":10,"name":"background","value":"#00f"}]}"##)
        wait("the neighbour goes on") { other.frames.count > count && middle(other.frames.last) == [255, 0, 0, 255] }
    }

    private static let canvas = """
    {"type":"ops","ops":[{"op":"el","id":2,"tag":"html","adopt":"html","attrs":[]},{"op":"el","id":4,"tag":"body","adopt":"body","attrs":[]},
    {"op":"el","id":20,"tag":"canvas","attrs":[["width","4096"],["height","4096"],["style","width:64px;height:64px"]]},{"op":"ins","parent":4,"id":20,"before":null},
    {"op":"canvas","id":20,"cmds":[["s","fillStyle","#00ff00"],["c","fillRect",0,0,4096,4096]]}]}
    """

    func testWidgetsThatTakeTooMuchEndAloneAndGiveTheirRoomBack() {
        let earlier = Set(HelperProcesses.running(WidgetServiceHelper.name)), host = Host(), small = widget(host)
        defer { small.destroy() }
        small.send(Self.page("background:#f00"))
        wait("the small widget's frame") { !host.frames.isEmpty }
        let helper = HelperProcesses.running(WidgetServiceHelper.name).filter { !earlier.contains($0) }
        guard let process = helper.first else { return XCTFail("no helper was started") }
        for round in 1...2 {
            var large: [(widget: RemoteWidgetRenderer, host: Host)] = []
            for _ in 0..<20 {
                let host = Host(), widget = widget(host)
                large.append((widget, host))
                widget.send(Self.canvas)
                wait("a large widget is drawn or ends") { !host.frames.isEmpty || widget.deathReason != nil }
            }
            let filled = mapped(process)
            XCTAssertFalse(large[0].host.frames.isEmpty, "there is room for a large widget in round \(round)")
            for item in large { item.widget.send(#"{"type":"query","qid":7,"query":{"q":"rect","id":4}}"#) }
            wait("the ones that took too much end") { large.contains { $0.widget.deathReason != nil } }
            XCTAssertTrue(large.contains { $0.widget.deathReason == nil })
            for item in large { item.widget.destroy() }
            wait("the helper gives the room back after round \(round)") { mapped(process) < filled - 100 }
        }
        small.send(##"{"type":"ops","ops":[{"op":"style","id":10,"name":"background","value":"#00f"}]}"##)
        wait("the small widget goes on") { middle(host.frames.last) == [255, 0, 0, 255] }
        XCTAssertNil(small.deathReason)
        XCTAssertEqual(HelperProcesses.running(WidgetServiceHelper.name).filter { !earlier.contains($0) }, helper, "it is the same helper all the time")
    }

    func testTheHostOfAnAppWithoutViewsShowsWhatTheProgramDraws() throws {
        let previous = Platform.current
        Platform.install(Platform.headless(isolatedHelpers: ProcessIsolatedBackend(directory: programs)))
        PortableRemoteWidgets.install()
        defer {
            Platform.remoteWidgetHost = nil
            RemoteWidgetRenderer.channels = nil
            Platform.install(previous)
        }
        let renderer = try XCTUnwrap(RemoteWidgetRenderer(theme: "light", width: 320, selectsTextByDefault: false))
        defer { renderer.destroy() }
        let host = try XCTUnwrap(renderer.host as? PortableRemoteWidgetHost)
        XCTAssertNil(host.shown)
        host.isOnScreen = true
        renderer.send(Self.page("background:#f00"))
        wait("the host shows a frame") { host.shown != nil }
        XCTAssertEqual(middle(host.shown?.surface), [0, 0, 255, 255])
        XCTAssertEqual(host.shown?.frame.width, 320)
        XCTAssertTrue(host.windowVisible)
        host.isOnScreen = false
        XCTAssertFalse(host.windowVisible)
        XCTAssertTrue(host.exposedBounds.isEmpty)
    }

    func testAKilledHelperIsReplacedForTheNextWidget() throws {
        let earlier = Set(HelperProcesses.running(WidgetServiceHelper.name)), host = Host(), first = widget(host)
        first.send(Self.page("background:#f00"))
        wait("the first frame") { !host.frames.isEmpty }
        let helper = try XCTUnwrap(HelperProcesses.running(WidgetServiceHelper.name).first { !earlier.contains($0) })
        XCTAssertTrue(HelperProcesses.end(helper))
        wait("the widget learns that its helper is gone") { first.deathReason != nil }
        first.destroy()
        let next = Host(), second = widget(next)
        defer { second.destroy() }
        second.send(Self.page("background:#00f"))
        wait("a new helper draws") { middle(next.frames.last) == [255, 0, 0, 255] }
        XCTAssertFalse(HelperProcesses.running(WidgetServiceHelper.name).contains(helper))
    }
}
