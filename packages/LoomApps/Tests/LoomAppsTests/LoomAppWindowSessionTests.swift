import Glibc
@testable import LoomAppsBridge
@testable import LoomAppsCore
import LoomCore
import LoomTelegramAPI
import PlatformServices
import XCTest

/// An app with a window on Linux, with the real helper in its locked down process and a window that is a recorder.
final class LoomAppWindowSessionTests: XCTestCase {
    private final class Window: LoomAppWindowPresenter {
        var scale = 1
        var onInput: ((LoomAppInput) -> Void)?
        var onResize: ((Int, Int, Int) -> Void)?
        var onClose: (() -> Void)?
        var pictures: [LoomAppPicture] = []
        var requests: [LoomAppWindowRequest] = []
        var closed = 0
        func show(_ picture: LoomAppPicture) { pictures.append(picture) }
        func setDark(_ dark: Bool) {}
        func close() { closed += 1 }
    }

    private var root: URL!
    private var window: Window!
    private var manager: LoomAppsManager!

    private var helper: URL {
        URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("loom-app-host")
    }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("loomapps-window-\(UUID().uuidString)", isDirectory: true)
        guard FileManager.default.isExecutableFile(atPath: helper.path) else { throw XCTSkip("Build the loom-app-host product first: swift build --product loom-app-host") }
        window = Window()
        let hooks = LoomAppsHooks(readBackend: { TelegramReadMockBackend(mode: .populated) }, consent: { _, _, done in done(true) }, compile: LoomAppsSmokeTests.compile,
                                  openWindow: { [weak self] request in
                                      self?.window.requests.append(request)
                                      return self?.window
                                  })
        manager = LoomAppsManager(store: LoomAppStore(root: root), hooks: hooks, helper: helper)
    }

    override func tearDownWithError() throws {
        manager?.stopAll()
        waitFor(10) { self.manager.running.isEmpty }
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func waitFor(_ timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    private func probe(_ session: LoomAppSession) -> [String: Value] {
        var result: [String: Value]?
        session.probe { result = $0 }
        waitFor(10) { result != nil }
        return result ?? [:]
    }

    private func taps(_ session: LoomAppSession) -> String? {
        for case let .record(row) in probe(session)["elements"]?.asList ?? [] where row["id"]?.asString == "taps" { return row["text"]?.asString }
        return nil
    }

    private func start(width: Int = 360, height: Int = 520) throws -> LoomAppSession {
        try manager.store.save(LoomAppManifest(id: "visible", title: "Visible", width: width, height: height), source: """
        state taps = 0
        VStack {
            Text(str(taps)).id("taps")
        }.fillWidth().fillHeight().onTap { taps = taps + 1 }.id("area")
        """)
        var outcome: Result<LoomAppSession, LoomAppStoreError>?
        manager.run("visible") { outcome = $0 }
        XCTAssertTrue(waitFor(5) { outcome != nil })
        let session = try XCTUnwrap(outcome).get()
        XCTAssertTrue(waitFor(30) { session.phase == .running && session.documentsSent >= 1 && !self.window.pictures.isEmpty }, "log: \(session.log)")
        return session
    }

    func testAVisibleAppSendsItsPictureToTheWindow() throws {
        let session = try start()
        XCTAssertEqual(window.requests, [LoomAppWindowRequest(manifest: session.manifest, dark: false)])
        XCTAssertEqual(window.requests.first?.title, "Visible")
        let picture = try XCTUnwrap(window.pictures.last)
        XCTAssertEqual([picture.pixelWidth, picture.pixelHeight], [360, 520])
        XCTAssertEqual(picture.pixels.count, 360 * 520 * 4)
        XCTAssertGreaterThan(Set(picture.pixels).count, 1)
        XCTAssertEqual(probe(session)["sandboxed"], .bool(true))
        XCTAssertEqual(session.phase, .running)
    }

    func testAPressInTheWindowReachesTheApp() throws {
        let session = try start()
        XCTAssertEqual(taps(session), "0")
        var down = LoomAppInput(.down), up = LoomAppInput(.up)
        (down.x, down.y, up.x, up.y) = (180, 260, 180, 260)
        window.onInput?(LoomAppInput(.move))
        window.onInput?(down)
        window.onInput?(up)
        XCTAssertTrue(waitFor(10) { self.taps(session) == "1" }, "\(probe(session))")
    }

    func testAnInputThatIsOutOfBoundsIsNotAppliedByTheApp() throws {
        let session = try start()
        var down = LoomAppInput(.down), up = LoomAppInput(.up)
        (down.x, down.y, up.x, up.y) = (9_000, 9_000, 9_000, 9_000)
        window.onInput?(down)
        window.onInput?(up)
        var inside = LoomAppInput(.down), release = LoomAppInput(.up)
        (inside.x, inside.y, release.x, release.y) = (10, 10, 10, 10)
        window.onInput?(inside)
        window.onInput?(release)
        XCTAssertTrue(waitFor(10) { self.taps(session) == "1" })
    }

    func testAResizeAndAScaleChangeGiveNewPictures() throws {
        let session = try start()
        window.pictures.removeAll()
        window.onResize?(480, 300, 1)
        XCTAssertTrue(waitFor(10) { self.window.pictures.last.map { [$0.pixelWidth, $0.pixelHeight] } == [480, 300] }, "log: \(session.log)")
        window.onResize?(480, 300, 2)
        XCTAssertTrue(waitFor(10) { self.window.pictures.last.map { [$0.pixelWidth, $0.pixelHeight] } == [960, 600] }, "log: \(session.log)")
        window.onResize?(10, 10_000, 9)
        XCTAssertTrue(waitFor(10) { self.window.pictures.last.map { [$0.pixelWidth, $0.pixelHeight] } == [480, 2400] }, "log: \(session.log)")
        XCTAssertEqual(session.phase, .running)
    }

    func testClosingTheWindowEndsTheApp() throws {
        let session = try start()
        window.onClose?()
        XCTAssertTrue(waitFor(15) { self.manager.running.isEmpty }, "log: \(session.log)")
        XCTAssertEqual(window.closed, 1)
    }

    func testAnAppThatIsKilledInTheMiddleClosesTheWindow() throws {
        let session = try start()
        kill(session.processIdentifier, SIGKILL)
        XCTAssertTrue(waitFor(15) { self.manager.running.isEmpty }, "log: \(session.log)")
        XCTAssertEqual(session.phase, .ended("crashed (signal 9)"))
        XCTAssertEqual(window.closed, 1)
    }

    /// 600 x 450 points are 1.08 MB: two bands, so that one of them can be out of order
    private func badFrames() -> [(String, LoomAppFrame)] {
        XCTAssertEqual(LoomAppPictureBands.frames(epoch: 1, width: 600, height: 450, pixels: Data(count: 600 * 450 * 4))?.count, 2)
        let good = LoomAppPictureBands.frames(epoch: 1, width: 600, height: 450, pixels: Data(count: 600 * 450 * 4))!
        var longer = good[0].fields
        longer["rows"] = .int(520)
        return [
            ("a short blob", LoomAppFrame(.picture, good[0].fields, blob: good[0].blob.dropLast())),
            ("rows that do not fit the blob", LoomAppFrame(.picture, longer, blob: good[0].blob)),
            ("another size", LoomAppFrame(.picture, good[0].fields.merging(["width": .int(601)], uniquingKeysWith: { $1 }), blob: good[0].blob)),
            ("a huge size", LoomAppFrame(.picture, good[0].fields.merging(["width": .int(100_000), "height": .int(100_000)], uniquingKeysWith: { $1 }), blob: good[0].blob)),
            ("an epoch that does not exist yet", LoomAppFrame(.picture, good[0].fields.merging(["epoch": .int(99)], uniquingKeysWith: { $1 }), blob: good[0].blob)),
            ("a band out of order", good[1]),
            ("fields of another type", LoomAppFrame(.picture, ["epoch": .string("1")])),
            ("a message that only Telegram sends", LoomAppFrame(.input, ["kind": .string("move")])),
        ]
    }

    func testAPictureThatBreaksTheRulesEndsTheApp() throws {
        for (name, frame) in badFrames() {
            window = Window()
            let session = try start(width: 600, height: 450)
            let shown = window.pictures.count
            session.handle(frame)
            XCTAssertTrue(waitFor(15) { self.manager.running.isEmpty }, "\(name): \(session.log)")
            XCTAssertTrue(session.log.contains { $0.contains("refused") || $0.contains("unexpected") }, "\(name): \(session.log)")
            XCTAssertGreaterThanOrEqual(window.pictures.count, shown, name)
            XCTAssertEqual(window.closed, 1, name)
            manager = LoomAppsManager(store: manager.store, hooks: manager.hooks, helper: helper)
        }
    }

    func testPicturesThatComeTooFastEndTheApp() throws {
        let session = try start()
        let frames = LoomAppPictureBands.frames(epoch: 1, width: 360, height: 520, pixels: Data(count: 360 * 520 * 4))!
        for _ in 0..<(LoomAppPictureAssembler.maximumPicturesPerSecond + 5) { frames.forEach(session.handle) }
        XCTAssertTrue(waitFor(15) { self.manager.running.isEmpty }, "log: \(session.log)")
        XCTAssertTrue(session.log.contains { $0.contains("tooFast") }, "\(session.log)")
    }
}
