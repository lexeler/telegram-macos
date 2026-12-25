import Foundation
import XCTest

final class AccountHooksTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("telegram-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("sample"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: folder) }

    private func run(_ arguments: [String], wait: Int) throws -> (status: Int32, elements: [[String: Any]], log: String) {
        let tree = folder.appendingPathComponent("tree.json"), output = Pipe(), process = Process()
        try? FileManager.default.removeItem(at: tree)
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Telegram")
        process.arguments = ["--root", folder.appendingPathComponent("root").path, "--sample", folder.appendingPathComponent("sample").path, "--day", "--wait", String(wait)]
            + arguments + ["--shot", folder.appendingPathComponent("shot.png").path, "--tree", tree.path]
        process.environment = ProcessInfo.processInfo.environment.merging(["HOME": folder.path, "XDG_CONFIG_HOME": folder.path, "XDG_DATA_HOME": folder.path]) { $1 }
        process.standardError = output
        try process.run()
        let log = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        let saved = try? JSONSerialization.jsonObject(with: Data(contentsOf: tree)) as? [[String: Any]]
        return (process.terminationStatus, saved ?? [], log)
    }

    private func start(_ arguments: String..., until row: String) throws -> [[String: Any]] {
        var last: (status: Int32, elements: [[String: Any]], log: String) = (0, [], "")
        for seconds in [4, 10, 30] {
            last = try run(arguments, wait: seconds)
            if last.status == 0 && last.elements.contains(where: { $0["id"] as? String == row }) { return last.elements }
        }
        XCTFail("\(row) is not on the page: \(last.status) \(last.log)")
        return last.elements
    }

    private func isOn(_ id: String, _ elements: [[String: Any]]) -> Bool? {
        let row = elements.drop { $0["id"] as? String != id }
        return (row.first { $0["kind"] as? String == "toggle" }?["value"] as? NSNumber)?.boolValue
    }

    private func isChosen(_ id: String, _ elements: [[String: Any]]) -> Bool? {
        let row = elements.drop { $0["id"] as? String != id }.dropFirst()
        return row.first { $0["role"] as? String == "radioButton" }?["visible"] as? Bool
    }

    func testANotificationSwitchIsKeptForTheNextStart() throws {
        let page = ["--open", "settings.notifications"]
        XCTAssertEqual(isOn("messagePreviews", try start(page[0], page[1], until: "messagePreviews")), true)
        _ = try start(page[0], page[1], "--tap", "messagePreviews", "--wait", "1", until: "messagePreviews")
        XCTAssertEqual(isOn("messagePreviews", try start(page[0], page[1], until: "messagePreviews")), false)
        _ = try start(page[0], page[1], "--tap", "messagePreviews", "--wait", "1", until: "messagePreviews")
        XCTAssertEqual(isOn("messagePreviews", try start(page[0], page[1], until: "messagePreviews")), true)
    }

    func testANotificationToneIsKeptForTheNextStart() throws {
        let page = ["--open", "settings.notificationsound"]
        XCTAssertEqual(isChosen("modern.3", try start(page[0], page[1], until: "modern.3")), false)
        _ = try start(page[0], page[1], "--tap", "modern.3", "--wait", "1", until: "modern.3")
        let next = try start(page[0], page[1], until: "modern.3")
        XCTAssertEqual(isChosen("modern.3", next), true)
        XCTAssertEqual(isChosen("default", next), false)
    }

    func testTheNightModeIsKeptForTheNextStart() throws {
        let page = ["--open", "settings.autonight"]
        XCTAssertEqual(isChosen("system", try start(page[0], page[1], until: "system")), true)
        _ = try start(page[0], page[1], "--tap", "disabled", "--wait", "1", until: "disabled")
        let off = try start(page[0], page[1], until: "disabled")
        XCTAssertEqual(isChosen("disabled", off), true)
        XCTAssertEqual(isChosen("system", off), false)
        _ = try start(page[0], page[1], "--tap", "scheduled", "--wait", "1", until: "scheduled")
        let hours = try start(page[0], page[1], until: "scheduled")
        XCTAssertEqual(isChosen("scheduled", hours), true)
        XCTAssertEqual(isChosen("disabled", hours), false)
    }
}
