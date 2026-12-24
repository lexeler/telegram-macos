@testable import ClientApp
import ExportArchive
import Foundation
import LoomCore
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientExportTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("client-export-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private var saved: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() }

    private func settings(_ media: ChatExportMediaTypes = .all, limit: Int64 = .max, from: Int32? = nil, until: Int32? = nil, encrypted: Bool = false) -> ChatExportSettings {
        ChatExportSettings(mediaTypes: media, sizeLimit: limit, path: folder.path, fromTimestamp: from, untilTimestamp: until, encrypted: encrypted)
    }

    private func page(_ name: String, _ file: String = "messages.html") throws -> String {
        try String(contentsOf: folder.appendingPathComponent(name).appendingPathComponent(file), encoding: .utf8)
    }

    private func open(_ sample: SampleApp, _ title: String) throws -> ClientExport {
        try sample.chat(title)
        try sample.settle("chat \(title)") { sample.app.window?.value("chat").fields?["title"]?.asString == title }
        return try XCTUnwrap(sample.app.main?.export)
    }

    private func openSettings(_ sample: SampleApp, _ title: String) throws -> Screen {
        _ = try open(sample, title)
        try sample.tap("chat-menu")
        try sample.pick("Export Chat History…")
        try sample.settle("export settings") { sample.sheet == "Export Chat" }
        let screen = try XCTUnwrap(sample.app.screens["modal"])
        screen.change(0) { $0.set("folder", ["path": .string(folder.path)]) }
        return screen
    }

    private func isRunning(_ sample: SampleApp) -> Bool { sample.app.window?.value("exporting").isTruthy == true }

    private func peer(_ sample: SampleApp, _ id: PeerId) throws -> Peer { try XCTUnwrap(first(sample.account.postbox.transaction { $0.getPeer(id) }) ?? nil) }

    private func export(_ sample: SampleApp, _ id: PeerId, _ settings: ChatExportSettings) throws -> [[String: Any]] {
        let context = try XCTUnwrap(sample.app.main?.export.context()), title = sample.app.main?.labels.title(try peer(sample, id)) ?? ""
        let output = folder.appendingPathComponent("both"), writer = ExportJsonWriter(baseURL: output)
        var updates: [ExportUpdate] = [], isDone = false
        DispatchQueue.global().async {
            try? writer.begin(about: "")
            writer.beginChats(about: "")
            writer.beginChat(name: title, type: "personal_chat", id: 1)
            let run = ChatExportRun(context: context, peerId: id, peerTitle: title, settings: settings, cancelled: Atomic(value: false), outputURL: output, format: .both, jsonSink: writer.appendMessage) { updates.append($0) }
            run.run()
            writer.endChat()
            writer.finish()
            DispatchQueue.main.async { isDone = true }
        }
        try sample.settle("export of \(title)") { isDone }
        XCTAssertEqual(updates.last, .completed(output.appendingPathComponent("messages.html"), encrypted: false))
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: output.appendingPathComponent("result.json"))) as? [String: Any]
        let chat = try XCTUnwrap(((root?["chats"] as? [String: Any])?["list"] as? [[String: Any]])?.first)
        XCTAssertEqual(chat["name"] as? String, title)
        return try XCTUnwrap(chat["messages"] as? [[String: Any]])
    }

    private func bytes(_ path: Any?, in name: String = "both") throws -> Int {
        try Data(contentsOf: folder.appendingPathComponent(name).appendingPathComponent(XCTUnwrap(path as? String))).count
    }

    func testTheChatMenuExportsAPageWithItsMedia() throws {
        let sample = try SampleApp(self, opensSettings: false), screen = try openSettings(sample, "Mira Lindqvist")
        XCTAssertEqual(screen.value("encrypted"), true)
        try sample.tap("encrypted")
        try sample.tap("modal-primary")
        try sample.settle("running export") { sample.sheet == "Exporting Chat History" && self.isRunning(sample) }
        try sample.settle("finished export") { !self.isRunning(sample) && sample.sheet.isEmpty }
        XCTAssertEqual(saved, ["ChatExport_Mira Lindqvist"])
        XCTAssertEqual(sample.app.window?.value("toast").asString, "Chat history exported successfully.")

        let page = try page("ChatExport_Mira Lindqvist")
        for text in ["Morning! Did the Windows build come up?", "Like this one 🙂", "The same build on Linux", "Looks right to me", "Outgoing Call"] { XCTAssertTrue(page.contains(text), text) }
        XCTAssertLessThan(try XCTUnwrap(page.range(of: "Morning!")).lowerBound, try XCTUnwrap(page.range(of: "Looks right to me")).lowerBound)
        XCTAssertFalse(page.contains("{{"))
        let links = page.components(separatedBy: "href=\"").dropFirst().compactMap { $0.components(separatedBy: "\"").first }.filter { !$0.contains(":") && !$0.hasPrefix("#") }
        XCTAssertGreaterThan(links.count, 5)
        for link in links { XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent("ChatExport_Mira Lindqvist/" + link).path), link) }
        let style = try self.page("ChatExport_Mira Lindqvist", "css/style.css")
        XCTAssertTrue(style.contains("#ffffff"))
    }

    func testTheDaysAndTheFolderAreChosenInTheirOwnWindows() throws {
        let sample = try SampleApp(self, opensSettings: false), panels = FakePanels(), services = Platform.current
        Platform.install(Platform.headless(filePanels: panels))
        defer { Platform.install(services) }
        let screen = try openSettings(sample, "Mira Lindqvist"), calendar = Calendar.current
        for (row, other) in [("from", "until"), ("until", "from")] {
            try sample.tap(row)
            try sample.pick("Choose Date…")
            try sample.settle("calendar") { sample.app.screens["modal"] !== screen && sample.shows("day.1") }
            try sample.tap("day.1")
            try sample.settle("settings again") { sample.sheet == "Export Chat" }
            let day = try XCTUnwrap(screen.value(row).fields), start = Date(timeIntervalSince1970: try XCTUnwrap(day["start"]?.asDouble)), next = Date(timeIntervalSince1970: try XCTUnwrap(day["next"]?.asDouble))
            XCTAssertEqual(start, calendar.startOfDay(for: start))
            XCTAssertEqual(next, calendar.date(byAdding: .day, value: 1, to: start))
            XCTAssertEqual(screen.value(other) == .null, row == "from")
        }
        try sample.tap("folder")
        try sample.settle("chosen folder") { screen.value("folder").fields?["path"]?.asString == "/tmp/chosen" }
        XCTAssertEqual(panels.request?.canChooseDirectories, true)
        XCTAssertEqual(panels.request?.canChooseFiles, false)
        panels.result = .failed
        try sample.tap("folder")
        try sample.settle("notice") { !sample.dialog.isEmpty }
        XCTAssertEqual(screen.value("folder").fields?["path"], "/tmp/chosen")
    }

    func testThePageAndTheRecordsDescribeTheSameMessages() throws {
        let sample = try SampleApp(self, opensSettings: false), people = ClientSample.people.map(\.peer.id)
        let messages = try export(sample, people[0], settings()), page = try page("both")
        let stored = try XCTUnwrap(first(sample.account.viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: people[0], threadId: nil), index: .lowerBound, anchorIndex: .lowerBound, count: 100, fixedCombinedReadStates: nil)) { !$0.0.isLoading })
        XCTAssertEqual(messages.map { $0["id"] as? Int }, stored.0.entries.map { Int($0.message.id.id) })
        XCTAssertEqual(messages.map { $0["date_unixtime"] as? String }, stored.0.entries.map { String($0.message.timestamp) })
        for message in messages {
            XCTAssertTrue(page.contains("message\(message["id"] as? Int ?? 0)\""), "\(message)")
            if message["type"] as? String == "message" { XCTAssertTrue(["Mira Lindqvist", "Alex Sample"].contains(message["from"] as? String)) }
        }
        let photo = try XCTUnwrap(messages.first { $0["text"] as? String == "The same build on Linux" })
        XCTAssertEqual([photo["width"] as? Int, photo["height"] as? Int], [1920, 1200])
        XCTAssertGreaterThan(try bytes(photo["photo"]), 1000)
        let video = try XCTUnwrap(messages.first { $0["media_type"] as? String == "video_file" })
        XCTAssertEqual(video["duration"] as? String, "0:04")
        XCTAssertGreaterThan(try bytes(video["file"]), 1000)
        XCTAssertGreaterThan(try bytes(video["thumbnail"]), 1000)
        XCTAssertEqual(messages.filter { $0["media_type"] as? String == "sticker" }.count, 3)
        XCTAssertEqual(messages.filter { $0["type"] as? String == "service" }.count, 1)
    }

    func testSoundsAndRoundVideosGetNamesTheirPlayersKnow() throws {
        let sample = try SampleApp(self, opensSettings: false)
        let messages = try export(sample, ClientSample.people[2].peer.id, settings())
        let files = Dictionary(messages.compactMap { message in (message["media_type"] as? String).map { ($0, message["file"] as? String ?? "") } }) { first, _ in first }
        XCTAssertEqual(files.mapValues { ($0 as NSString).pathExtension }, ["voice_message": "ogg", "audio_file": "mp3", "video_message": "mp4", "video_file": "mp4"])
        for file in files.values { XCTAssertGreaterThan(try bytes(file), 100, file) }
        XCTAssertEqual(messages.first { $0["media_type"] as? String == "audio_file" }?["title"] as? String, "Alex Sample – Morning Tone")
    }

    func testOnlyTheChosenKindsSizesAndDaysAreSaved() throws {
        let sample = try SampleApp(self, opensSettings: false), mira = ClientSample.people[0].peer.id
        let all = try export(sample, mira, settings([.photos])), dates = all.compactMap { ($0["date_unixtime"] as? String).flatMap(Int32.init) }
        XCTAssertTrue(all.contains { ($0["photo"] as? String)?.hasPrefix("photos/") == true })
        for message in all where message["media_type"] != nil { XCTAssertEqual(message["file"] as? String, "(File not included. Change data exporting settings to download.)") }

        let small = try export(sample, mira, settings(.all, limit: 0))
        XCTAssertEqual(small.count, all.count)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("both"))

        let middle = dates[4], last = dates[8]
        let part = try export(sample, mira, settings([], from: middle, until: last))
        XCTAssertEqual(part.map { $0["date_unixtime"] as? String }, dates.filter { $0 >= middle && $0 < last }.map { String($0) })
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("both").path).sorted(), ["css", "js", "messages.html", "photos", "result.json"])
    }

    func testCancellingLeavesNothingBehind() throws {
        let sample = try SampleApp(self, opensSettings: false)
        for encrypted in [false, true] {
            _ = try openSettings(sample, "Noor Haddad")
            if !encrypted { try sample.tap("encrypted") }
            try sample.tap("modal-primary")
            try sample.settle("download") { sample.app.screens["modal"]?.value("data").fields?["media"]?.fields?["name"]?.asString?.isEmpty == false }
            XCTAssertEqual(saved, encrypted ? [] : ["ChatExport_Noor Haddad"])
            try sample.tap("modal-close")
            XCTAssertTrue(isRunning(sample))
            if encrypted { try sample.tap("progress") } else { sample.app.main?.export.show(try peer(sample, ClientSample.people[3].peer.id)) }
            try sample.settle("progress again") { sample.sheet == "Exporting Chat History" }
            try sample.tap("modal-primary")
            try sample.settle("cancelled export") { !self.isRunning(sample) && sample.sheet.isEmpty && self.saved.isEmpty && self.staged(sample).isEmpty }
            XCTAssertEqual(sample.app.window?.value("toast").asString, "")
        }
    }

    func testAnErrorKeepsWhatWasWrittenAndSaysWhy() throws {
        let sample = try SampleApp(self, opensSettings: false), mira = ClientSample.people[0].peer.id, whole = try XCTUnwrap(sample.app.main?.export.context())
        func outcome(refresh: Bool = true, history: Signal<MessageHistoryView, NoError>? = nil) -> ExportUpdate? {
            let context = ChatExportContext(account: whole.account, stagingRoot: whole.stagingRoot, keepsCancelled: whole.keepsCancelled, colors: whole.colors, title: whole.title, fileExtension: whole.fileExtension,
                                            serviceText: whole.serviceText, refresh: { _ in .single(refresh) }, find: whole.find, history: { history ?? whole.history($0, $1, $2) }, status: whole.status, saved: whole.saved)
            return first(exportChatToHtml(context: context, peerId: mira, peerTitle: "Mira", settings: settings([])))  { if case .failed = $0 { true } else { false } }
        }
        XCTAssertEqual(outcome(refresh: false), .failed(ExportFailure(.unverified)))
        XCTAssertEqual(saved, [])
        XCTAssertEqual(outcome(history: .complete()), .failed(ExportFailure(.history)))
        XCTAssertEqual(saved, ["ChatExport_Mira"])
        XCTAssertTrue(try page("ChatExport_Mira").contains("Mira"))
    }

    func testSwitchingTheAccountCancelsAndSaysSo() throws {
        let sample = try SampleApp(self), window = try XCTUnwrap(sample.app.window)
        try sample.tap("addAccount")
        try sample.settle("new account") { !sample.shows("settings") && sample.app.screens["chats"] != nil }
        XCTAssertEqual(window.value("toast"), "")
        try XCTUnwrap(sample.app.main?.export).start(try peer(sample, ClientSample.people[3].peer.id), settings())
        try sample.settle("export") { !self.saved.isEmpty }
        sample.app.session.switchToAccount(sample.account.id)
        try sample.settle("notice") { window.value("toast") == "The export was cancelled." && self.saved.isEmpty }
        XCTAssertFalse(isRunning(sample))
    }

    private func staged(_ sample: SampleApp) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: sample.app.session.root + "/ExportStaging")) ?? [] }

    func testAChatThatForbidsSavingIsNotExported() throws {
        let sample = try SampleApp(self, opensSettings: false), mira = ClientSample.people[0].peer.id
        let quiet = ClientSample.channel(77, "Quiet Channel", .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [.copyProtectionEnabled])
        _ = first(sample.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([quiet]) { $1 }
            transaction.updatePeerCachedData(peerIds: [mira]) { _, data in ((data as? CachedUserData) ?? CachedUserData()).withUpdatedFlags([.myCopyProtectionEnabled]) }
        })
        let export = try open(sample, "Mira Lindqvist")
        try sample.tap("chat-menu")
        try sample.settle("menu") { sample.shows("Clear Chat History") }
        XCTAssertFalse(sample.shows("Export Chat History…"))
        try sample.tap("menu-outside")
        for peer in [quiet, try peer(sample, mira)] {
            export.start(peer, settings())
            try sample.settle("refusal") { !self.isRunning(sample) }
            XCTAssertEqual(sample.app.window?.value("toast").asString, "Sorry, copying from this chat is disabled.")
            XCTAssertEqual(saved, [])
        }
    }

    func testAnEncryptedExportShowsItsPasswordAndHidesTheChat() throws {
        let sample = try SampleApp(self, opensSettings: false), copy = Screen.copy
        var copied = ""
        Screen.copy = { copied = $0; return true }
        defer { Screen.copy = copy }
        _ = try openSettings(sample, "Mira Lindqvist")
        try sample.tap("modal-primary")
        try sample.settle("ready export") { sample.sheet == "Export Ready" }
        let secret = try XCTUnwrap(sample.app.screens["modal"]?.value("secret").asString)
        try sample.tap("modal-close")
        try sample.settle("question") { sample.dialog.contains("You haven't copied the password") }
        try sample.tap("dialog-ok")
        try sample.settle("closed") { sample.sheet.isEmpty }
        XCTAssertEqual(copied, secret)
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(staged(sample), [])
        let output = folder.appendingPathComponent(try XCTUnwrap(saved.first))
        XCTAssertTrue(FileManager.default.fileExists(atPath: output.appendingPathComponent(EncryptedWebExport.viewerFileName).path))
        for file in try FileManager.default.subpathsOfDirectory(atPath: output.path) {
            XCTAssertFalse(file.contains("Mira"), file)
            if let data = try? Data(contentsOf: output.appendingPathComponent(file)) { for text in ["Mira Lindqvist", "Did the Windows build", secret] { XCTAssertNil(data.range(of: Data(text.utf8)), file) } }
        }
    }

    func testFileEndingsComeFromTheTableOfTheApp() throws {
        let sample = try SampleApp(self, opensSettings: false), endings = ClientExport.extensions(sample.app.asset("mime-types.txt"))
        for (type, ending) in ["application/pdf": "pdf", "audio/ogg": "ogg", "image/jpeg": "jpg", "video/mp4": "mp4", "text/plain": "txt", "application/x-tgsticker": "tgs"] { XCTAssertEqual(endings[type], ending, type) }
        XCTAssertNil(endings["application/octet-stream"])
    }
}

private final class FakePanels: PlatformFilePanels, PlatformPanel {
    var request: PlatformOpenPanelRequest?
    var result: PlatformPanelResult<[URL]> = .chosen([URL(fileURLWithPath: "/tmp/chosen")])

    func open(_ request: PlatformOpenPanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<[URL]>) -> Void) -> PlatformPanel {
        self.request = request
        completion(result)
        return self
    }

    func save(_ request: PlatformSavePanelRequest, host: PlatformPanelHost, willPresent: ((PlatformPanel) -> Void)?, completion: @escaping (PlatformPanelResult<URL>) -> Void) -> PlatformPanel { self }
    func cancel() {}
}
