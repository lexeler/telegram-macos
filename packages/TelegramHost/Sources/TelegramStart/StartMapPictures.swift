import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramMediaResources

/// The picture of a place on Linux and Windows comes from Telegram's own servers: the engine here keeps the access hash of a point and has
/// the resource that asks for the picture (`MapGeoWebFileMediaResource`); the Mac engine has neither, so only this host installs the hooks.
enum StartMapPictures {
    /// A picture is never bigger than 3072 x 3072 pixels (width and height 1024 at scale 3); what is far beyond that is not a picture.
    static let largestAnswer = 16 * 1024 * 1024

    /// Pictures the server refused or did not give: they are not asked for again for ten minutes (a place on the screen is drawn again and again).
    static let retryAfter: TimeInterval = 600
    private static let missed = Atomic<[String: Date]>(value: [:])
    static var now: () -> Date = { Date() }

    /// For the tests of a run that has asked for the same picture before.
    static func forgetMisses() { _ = missed.swap([:]) }

    static func install() {
        #if DEBUG
        // An offline run (`--sample`) has no server: TG_OFFLINE_MAP_PICTURE names a picture that stands in for its answer to every place.
        if let path = ProcessInfo.processInfo.environment["TG_OFFLINE_MAP_PICTURE"], let picture = FileManager.default.contents(atPath: path) {
            MapPictureHooks.install(MapPictureHooks(serverPoint: { _ in MapSnapshotServerPoint(accessHash: 1, accuracyRadius: nil) }, serverPicture: { _, _, _ in .single(picture) }))
            return
        }
        #endif
        MapPictureHooks.install(hooks())
    }

    static func hooks(fetch: @escaping (Account, TelegramMediaResource) -> Signal<Data?, NoError> = StartMapPictures.fetchedData) -> MapPictureHooks {
        MapPictureHooks(serverPoint: serverPoint, serverPicture: { account, resource, point in picture(resource, point) { fetch(account, $0) } })
    }

    static func serverPoint(_ map: TelegramMediaMap) -> MapSnapshotServerPoint? {
        guard let accessHash = map.accessHash else { return nil }
        guard let accuracy = map.accuracyRadius else { return MapSnapshotServerPoint(accessHash: accessHash, accuracyRadius: nil) }
        // the server counts the radius in whole metres: a radius that is not whole is not the one the hash was made for
        return Int32(exactly: accuracy).map { MapSnapshotServerPoint(accessHash: accessHash, accuracyRadius: $0) }
    }

    /// The request for a picture, nil for what the server's limits do not allow.
    static func request(_ resource: MapSnapshotMediaResource, _ point: MapSnapshotServerPoint) -> MapGeoWebFileMediaResource? {
        guard let size = resource.serverPictureSize else { return nil }
        return MapGeoWebFileMediaResource(latitude: resource.latitude, longitude: resource.longitude, accuracyRadius: point.accuracyRadius, accessHash: point.accessHash,
                                          width: size.width, height: size.height, zoom: size.zoom, scale: size.scale)
    }

    static func picture(_ resource: MapSnapshotMediaResource, _ point: MapSnapshotServerPoint, load: @escaping (TelegramMediaResource) -> Signal<Data?, NoError>) -> Signal<Data?, NoError> {
        guard let request = request(resource, point) else { return .single(nil) }
        let key = request.id.stringRepresentation + "/\(point.accessHash)"
        guard !missed.with({ $0[key].map { now().timeIntervalSince($0) < retryAfter } ?? false }) else { return .single(nil) }
        return load(request) |> take(1) |> map { data -> Data? in
            guard let data, !data.isEmpty, data.count <= largestAnswer else {
                _ = missed.modify { $0.merging([key: now()]) { $1 } }
                return nil
            }
            return data
        }
    }

    /// Asks the server once and reads what came; a refusal or a failed fetch gives nil.
    static func fetchedData(_ account: Account, _ resource: TelegramMediaResource) -> Signal<Data?, NoError> {
        let mediaBox = account.postbox.mediaBox
        let ended = Signal<Data?, NoError> { subscriber in
            return fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .image, reference: .standalone(resource: resource))
            .start(error: { _ in subscriber.putCompletion() }, completed: { subscriber.putCompletion() })
        }
        let read = mediaBox.resourceData(resource, option: .complete(waitUntilFetchStatus: false), attemptSynchronously: true)
        |> take(1)
        |> map { data -> Data? in
            guard data.complete, data.size > 0, data.size <= Int64(largestAnswer) else { return nil }
            return data.read()
        }
        return ended |> then(read)
    }
}
