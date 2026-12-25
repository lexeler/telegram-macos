import Foundation
import PlatformServices

/// The part of the desktop portal's ScreenCast interface that the app needs: which kinds of sources it can offer.
public protocol PortalScreenCastBus: AnyObject {
    /// The `AvailableSourceTypes` of `org.freedesktop.portal.ScreenCast` (1 monitors, 2 windows, 4 virtual), or nil without the portal.
    func availableSourceTypes(reply: @escaping (_ types: UInt32?) -> Void)
}

/// Under Wayland a program can't list screens. The call engine shares the one fixed source `desktop_capturer_pipewire`,
/// and the desktop portal then asks the person which screen or window it is.
public final class LinuxWaylandScreenSharing: PlatformScreenSharing {
    public static let sourceID = "desktop_capturer_pipewire"

    public static func isWaylandSession(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        environment["XDG_SESSION_TYPE"]?.hasPrefix("wayland") == true && environment["WAYLAND_DISPLAY"] != nil
    }

    private let lock = NSLock()
    private var current: [PlatformShareSource] = []
    private var observers: [UInt64: ([PlatformShareSource]) -> Void] = [:]
    private var lastObserver: UInt64 = 0

    public init(bus: PortalScreenCastBus) {
        bus.availableSourceTypes { [weak self] in self?.receive($0) }
    }

    public func sources() -> [PlatformShareSource] { lock.withLock { current } }

    public func observeSources(_ handler: @escaping ([PlatformShareSource]) -> Void) -> PlatformObservation {
        let (id, sources): (UInt64, [PlatformShareSource]) = lock.withLock {
            lastObserver += 1
            observers[lastObserver] = handler
            return (lastObserver, current)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.lock.withLock({ self.observers[id] != nil }) else { return }
            handler(sources)
        }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.observers[id] = nil } }
    }

    public func preview(of id: String, _ settings: PlatformSharePreviewSettings) -> PlatformSharePreview? { nil }

    private func receive(_ types: UInt32?) {
        let offered: [PlatformShareSource]
        switch types.map({ $0 & 3 }) {
        case let bits? where bits != 0:
            offered = [PlatformShareSource(id: Self.sourceID, kind: .screen, title: bits & 2 != 0 ? "Screen or window" : "Screen", pixelWidth: 0, pixelHeight: 0)]
        default:
            offered = []
        }
        let handlers: [([PlatformShareSource]) -> Void] = lock.withLock {
            guard current != offered else { return [] }
            current = offered
            return Array(observers.values)
        }
        guard !handlers.isEmpty else { return }
        DispatchQueue.main.async { handlers.forEach { $0(offered) } }
    }
}
