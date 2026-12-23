@testable import ClientApp
import ClientTestSupport
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientChecklistsTests: XCTestCase {
    private let own = SamplePeers.id(1)
    private let old = TelegramMediaTodo(flags: [.othersCanComplete], text: "Trip", textEntities: [], items: [.init(text: "Tent", entities: [], id: 4), .init(text: "Map", entities: [], id: 2)], completions: [])

    private func change(_ tasks: Value, append: Bool) -> ChecklistChange? {
        ChecklistChange(["title": "Lake", "titleEntities": [["type": "bold", "offset": 0, "length": 4]], "tasks": tasks, "othersCanComplete": true, "othersCanAdd": true], to: old, append: append) { LoomInputRichText.messageEntities($0, $1) }
    }

    func testEditKeepsTheIdsOfItsTasksAndGivesNewOnes() throws {
        guard case let .replace(list)? = change([["text": "Big tent", "taskId": 4], ["text": "Rope", "taskId": .null], ["text": "Stove", "taskId": 99]], append: false) else { return XCTFail("no edit") }
        XCTAssertEqual(list.items.map(\.id), [4, 5, 6])
        XCTAssertEqual(list.items.map(\.text), ["Big tent", "Rope", "Stove"])
        XCTAssertEqual(list.flags, [.othersCanComplete, .othersCanAppend])
        XCTAssertEqual(list.text, "Lake")
        XCTAssertEqual(list.textEntities, [MessageTextEntity(range: 0 ..< 4, type: .Bold)])
    }

    func testAddedTasksNeverReuseAnId() {
        guard case let .append(items)? = change([["text": "Rope", "taskId": 4], ["text": "Stove"]], append: true) else { return XCTFail("no tasks") }
        XCTAssertEqual(items.map(\.id), [5, 6])
        XCTAssertNil(change([["entities": []]], append: true))
    }

    func testDraftBecomesAChecklistOnlyWithATitleAndTasks() throws {
        let list = try XCTUnwrap(NewTodoDraft.media(["title": "Lake", "tasks": [["text": "Tent"], ["text": "Rope"]], "othersCanComplete": true, "othersCanAdd": false]))
        XCTAssertEqual(list.items.map(\.id), [1, 2])
        XCTAssertEqual(list.flags, [.othersCanComplete])
        XCTAssertNil(NewTodoDraft.media(.null))
        guard case let .message(text, _, _, media, threadId, reply, _, _, _, _) = ClientChecklists.message(list, threadId: 5, reply: MessageId(peerId: own, namespace: Namespaces.Message.Cloud, id: 7)) else { return XCTFail("no message") }
        XCTAssertEqual(text, "")
        XCTAssertEqual((media?.media as? TelegramMediaTodo)?.text, "Lake")
        XCTAssertEqual(threadId, 5)
        XCTAssertEqual(reply?.messageId.id, 7)
    }

    private func open(premium: Bool = true, _ peer: PeerId = ClientSample.trip) throws -> SampleApp {
        let sample = try SampleApp(self, premium ? ["--premium"] : [], opensSettings: false)
        try sample.settle("chats") { !sample.chats.isEmpty }
        XCTAssertEqual(sample.app.screens["chats"]?.send("open", [.string("chat-\(peer.toInt64())")]), true)
        try sample.settle("messages") { sample.history?.place.peerId == peer && sample.app.screens["history"]?.count("rows") ?? 0 > 0 }
        return sample
    }

    private func stored(_ sample: SampleApp, _ id: Int32) throws -> Message {
        let place = MessageId(peerId: ClientSample.trip, namespace: Namespaces.Message.Cloud, id: id)
        return try XCTUnwrap(first(sample.account.postbox.transaction { $0.getMessage(place) }) ?? nil)
    }

    private func list(_ sample: SampleApp, _ id: Int32) throws -> TelegramMediaTodo { try XCTUnwrap(stored(sample, id).media.first as? TelegramMediaTodo) }

    private func sent(_ sample: SampleApp) -> [TelegramMediaTodo] {
        (first(sample.account.postbox.transaction { transaction -> [TelegramMediaTodo] in
            var found: [TelegramMediaTodo] = []
            transaction.scanTopMessages(peerId: ClientSample.trip, namespace: Namespaces.Message.Local, limit: 20) { found += $0.media.compactMap { $0 as? TelegramMediaTodo }; return true }
            return found
        }) ?? [])
    }

    private func titles(_ sample: SampleApp) -> [String] { sample.app.window?.value("menu").asList?.compactMap { $0.fields?["title"]?.asString } ?? [] }

    private func attach(_ sample: SampleApp) throws -> [String] {
        _ = sample.app.window?.emitted?("attach", [])
        try sample.settle("attach menu") { !titles(sample).isEmpty }
        return titles(sample)
    }

    private func menu(_ sample: SampleApp, _ id: Int32, task: Int32? = nil) throws -> [String] {
        let main = try XCTUnwrap(sample.app.main), history = try XCTUnwrap(sample.history)
        main.history(history, menu: try stored(sample, id), asGroup: true, task: task)
        sample.draw(2)
        return titles(sample)
    }

    private func sheet(_ sample: SampleApp, _ title: String) throws -> Screen {
        try sample.settle(title) { sample.sheet == title && sample.app.screens["modal"]?.value("data").fields?["ready"] == true }
        return try XCTUnwrap(sample.app.screens["modal"])
    }

    private func write(_ text: String, _ id: String, _ sample: SampleApp) throws {
        try sample.settle(id) { sample.app.screens["modal"]?.focus(on: id) == true }
        sample.type(text)
        sample.draw(2)
    }

    private func texts(_ screen: Screen) -> [String] { screen.value("tasks").asList?.compactMap { $0.fields?["text"]?.asString } ?? [] }

    func testOnlyPremiumAccountsAreOfferedAChecklist() throws {
        XCTAssertEqual(try attach(open(premium: false)), ["Photo", "File", "Poll"])
        XCTAssertEqual(try attach(open()), ["Photo", "File", "Poll", "Checklist"])
        XCTAssertEqual(try attach(open(ClientSample.people[0].peer.id)), ["Photo", "File", "Checklist"])
    }

    func testWrittenChecklistIsSentOnce() throws {
        let sample = try open()
        _ = try attach(sample)
        try sample.pick("Checklist")
        let screen = try sheet(sample, "New Checklist")
        XCTAssertEqual(sample.app.window?.value("modal").fields?["enabled"], false)
        try write("Shopping", "title", sample)
        try write("Bread", "task.1", sample)
        sample.app.window?.key("enter", modifiers: 1)
        try sample.settle("second task") { screen.value("tasks").asList?.count == 2 }
        try sample.settle("focused task") { screen.focus(on: "task.2") }
        sample.app.window?.paste("Milk\nEggs\n\nSalt")
        sample.draw(2)
        XCTAssertEqual(texts(screen), ["Bread", "Milk", "Eggs", "Salt"])
        _ = screen.send("addTask")
        try sample.settle("empty task") { screen.value("tasks").asList?.count == 5 && screen.focus(on: "task.5") }
        sample.app.window?.key("backspace", modifiers: 0)
        try sample.settle("removed task") { texts(screen).count == 4 }
        (0 ..< 3).forEach { _ in _ = sample.app.window?.emitted?("modalPrimary", []) }
        try sample.settle("closed page") { sample.sheet.isEmpty }
        try sample.settle("sent checklist") { !sent(sample).isEmpty }
        sample.draw(5)
        let lists = sent(sample)
        XCTAssertEqual(lists.count, 1)
        XCTAssertEqual(lists.first?.text, "Shopping")
        XCTAssertEqual(lists.first?.items.map(\.text), ["Bread", "Milk", "Eggs", "Salt"])
        XCTAssertEqual(lists.first?.flags, [.othersCanComplete, .othersCanAppend])
    }

    func testMenuFollowsTheRulesOfTheList() throws {
        let sample = try open()
        let shared = try menu(sample, 9, task: 2)
        XCTAssertEqual(shared.first, "Rent a kayak")
        XCTAssertTrue(shared.contains("Add a Task"))
        XCTAssertFalse(shared.contains("Edit"))
        let mine = try menu(sample, 10)
        XCTAssertTrue(mine.contains("Edit") && mine.contains("Add a Task"))
        XCTAssertFalse(mine.contains("Firewood"))

        let limited = ClientChecklists.facts(try stored(sample, 9), task: nil, account: sample.account.peerId, limit: 3, premium: true)
        XCTAssertEqual(limited["addTask"], false)
        let foreign = ClientChecklists.facts(try stored(sample, 10), task: 1, account: SamplePeers.id(70), limit: 30, premium: true)
        XCTAssertEqual(foreign["addTask"], false)
        XCTAssertEqual(foreign["todo"]?.fields?["mine"], false)
        XCTAssertEqual(foreign["todo"]?.fields?["completed"], true)
    }

    func testOwnerEditsTheListAndKeepsWhatIsDone() throws {
        let sample = try open()
        _ = try menu(sample, 10, task: 2)
        try sample.pick("Firewood")
        try sample.settle("task menu") { titles(sample).contains("Delete Item") }
        XCTAssertEqual(titles(sample).suffix(4), ["Check", "Copy", "Edit Item", "Delete Item"])
        try sample.pick("Edit Item")
        let screen = try sheet(sample, "Edit Checklist")
        XCTAssertEqual(texts(screen), ["Tent", "Firewood"])
        try sample.settle("focused task") { screen.editing }
        sample.type(" and matches")
        sample.draw(2)
        _ = screen.send("toggle", ["othersCanComplete"])
        _ = sample.app.window?.emitted?("modalPrimary", [])
        try sample.settle("closed page") { sample.sheet.isEmpty }
        try sample.settle("changed list") { try! list(sample, 10).items.last?.text == "Firewood and matches" }
        let changed = try list(sample, 10)
        XCTAssertEqual(changed.items.map(\.id), [1, 2])
        XCTAssertEqual(changed.completions.map(\.id), [1])
        XCTAssertTrue(changed.flags.contains(.othersCanComplete))
    }

    func testMembersAddTasksWithoutChangingTheOthers() throws {
        let sample = try open()
        _ = try menu(sample, 9)
        try sample.pick("Add a Task")
        let screen = try sheet(sample, "Add Task")
        _ = screen.send("input", ["task.1", "Changed", []])
        XCTAssertEqual(texts(screen), ["Book the cabin", "Rent a kayak", "Check the weather", ""])
        try write("Buy maps", "task.4", sample)
        _ = sample.app.window?.emitted?("modalPrimary", [])
        try sample.settle("added task") { try! list(sample, 9).items.count == 4 }
        XCTAssertEqual(try list(sample, 9).items.map(\.text), ["Book the cabin", "Rent a kayak", "Check the weather", "Buy maps"])
        XCTAssertEqual(try list(sample, 9).completions.map(\.id), [1])
    }

    func testOnlyALockedMenuItemHasALock() {
        let rows = ClientMenus.shown([["title": "Add", "lock": true], ["title": "Add", "lock": false], ["title": "Add"]], back: nil)
        XCTAssertEqual(rows.map { $0.fields?["lock"] }, ["theme:Icon_EmojiLock:text", nil, nil])
        XCTAssertEqual(rows.map { $0.fields?["lockWidth"] }, [16, nil, nil])
    }

    func testAddingNeedsPremium() throws {
        let sample = try open(premium: false)
        _ = try menu(sample, 9)
        try sample.pick("Add a Task")
        try sample.settle("notice") { sample.dialog == "Subscribe to Telegram Premium to unlock Checklists." }
        XCTAssertTrue(sample.sheet.isEmpty)
    }

    func testDeletingATaskAsksFirst() throws {
        let sample = try open()
        func remove(_ answer: String) throws {
            _ = try menu(sample, 10, task: 2)
            try sample.pick("Firewood")
            try sample.pick("Delete Item")
            try sample.settle("question") { sample.dialog == "Are you sure you want to delete this item?" }
            try sample.tap(answer)
            try sample.settle("answer") { sample.dialog.isEmpty }
        }
        try remove("dialog-cancel")
        sample.draw(5)
        XCTAssertEqual(try list(sample, 10).items.count, 2)
        try remove("dialog-ok")
        try sample.settle("removed task") { try! list(sample, 10).items.map(\.text) == ["Tent"] }
    }
}
