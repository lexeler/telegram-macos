import Foundation
import SwiftSignalKit
@testable import Postbox
import XCTest

private final class PictureResource: MediaResource {
    let id: MediaResourceId
    let size: Int64? = 3000
    init(_ id: String) { self.id = MediaResourceId(id) }
    func isEqual(to other: MediaResource) -> Bool { id == other.id }
}

final class FinishedDownloadTests: XCTestCase {
    private let picture = Data((0 ..< 3000).map { UInt8($0 % 251) })
    private let released = DispatchSemaphore(value: 0), reached = DispatchSemaphore(value: 0)
    private var root: URL!
    private var box: MediaBox!

    override func setUp() {
        TempBox.initializeShared(basePath: NSTemporaryDirectory() + "finished-tempbox", processType: "tests", launchSpecificId: Int64(Date().timeIntervalSince1970 * 1000))
        root = FileManager.default.temporaryDirectory.appendingPathComponent("finished-" + UUID().uuidString)
        box = MediaBox(basePath: root.path, isMainProcess: true)
        let data = picture
        box.fetchResource = { _, _, _ in
            Signal { subscriber in
                subscriber.putNext(.resourceSizeUpdated(Int64(data.count)))
                subscriber.putNext(.dataPart(resourceOffset: 0, data: data, range: 0 ..< Int64(data.count), complete: true))
                subscriber.putCompletion()
                return EmptyDisposable
            }
        }
    }

    override func tearDown() {
        MediaBoxFlusher.shared.beforeFlush = nil
        box.dataQueue.sync {}
        for storageBox in [box.storageBox, box.cacheStorageBox] {
            let ready = DispatchSemaphore(value: 0)
            let disposable = storageBox.get(ids: []).start(completed: { ready.signal() })
            _ = ready.wait(timeout: .now() + 10)
            disposable.dispose()
        }
        box = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func hold(_ count: Int) {
        let seen = Atomic<Int>(value: 0), reached = self.reached, released = self.released
        MediaBoxFlusher.shared.beforeFlush = { _ in
            if seen.modify({ $0 + 1 }) <= count {
                reached.signal()
                released.wait()
            }
        }
    }

    private func name(_ resource: PictureResource) -> String { box.storePathsForId(resource.id).complete }

    private func shown(_ resource: PictureResource, _ done: XCTestExpectation) -> Disposable {
        box.resourceData(resource).start(next: { data in if data.complete { done.fulfill() } })
    }

    func testAFinishedDownloadHasNoNameAndNoReaderUntilItIsOnTheDisk() throws {
        let resource = PictureResource("held"), done = expectation(description: "shown")
        hold(1)
        let running = [box.fetchedResource(resource, parameters: nil).start(), shown(resource, done)]
        XCTAssertEqual(reached.wait(timeout: .now() + 30), .success)
        box.dataQueue.sync {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: name(resource)))
        released.signal()
        wait(for: [done], timeout: 30)
        XCTAssertEqual(FileManager.default.contents(atPath: name(resource)), picture)
        running.forEach { $0.dispose() }
    }

    func testThirtyDownloadsFlushAtTheSameTime() throws {
        let resources = (0 ..< 30).map { PictureResource("many-\($0)") }, done = expectation(description: "all shown")
        done.expectedFulfillmentCount = resources.count
        hold(8)
        let running = resources.flatMap { [box.fetchedResource($0, parameters: nil).start(), shown($0, done)] }
        for _ in 0 ..< 8 { XCTAssertEqual(reached.wait(timeout: .now() + 30), .success) }
        box.dataQueue.sync {}
        XCTAssertTrue(resources.allSatisfy { !FileManager.default.fileExists(atPath: name($0)) })
        for _ in 0 ..< 8 { released.signal() }
        wait(for: [done], timeout: 60)
        for resource in resources { XCTAssertEqual(FileManager.default.contents(atPath: name(resource)), picture) }
        running.forEach { $0.dispose() }
    }

    func testADownloadThatIsDeletedWhileItFlushesNeverGetsItsNameBack() throws {
        let resource = PictureResource("deleted")
        hold(1)
        let fetch = box.fetchedResource(resource, parameters: nil).start()
        XCTAssertEqual(reached.wait(timeout: .now() + 30), .success)
        box.dataQueue.sync {}
        try FileManager.default.removeItem(atPath: box.storePathsForId(resource.id).partial)
        released.signal()
        Thread.sleep(forTimeInterval: 0.2)
        box.dataQueue.sync {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: name(resource)))
        fetch.dispose()
    }

    func testADownloadWhoseContextIsGoneGetsItsNameWhenItIsAskedForAgain() throws {
        let resource = PictureResource("released")
        hold(1)
        let first = box.fetchedResource(resource, parameters: nil).start()
        XCTAssertEqual(reached.wait(timeout: .now() + 30), .success)
        first.dispose()
        box.dataQueue.sync {}
        let again = box.fetchedResource(resource, parameters: nil).start()
        released.signal()
        for _ in 0 ..< 300 where !FileManager.default.fileExists(atPath: name(resource)) { Thread.sleep(forTimeInterval: 0.1) }
        XCTAssertEqual(FileManager.default.contents(atPath: name(resource)), picture)
        again.dispose()
    }
}
