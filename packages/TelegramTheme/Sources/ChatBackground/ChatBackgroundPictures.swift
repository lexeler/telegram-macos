import Foundation

public final class ChatBackgroundPictures {
    public static let maximumBytes = 48 << 20

    public struct Request: Hashable {
        public let background: ChatBackground
        public let size: CGSize
        public let scale: CGFloat

        public init(_ background: ChatBackground, size: CGSize, scale: CGFloat) { (self.background, self.size, self.scale) = (background, size, scale) }

        public static func == (lhs: Request, rhs: Request) -> Bool { lhs.size == rhs.size && lhs.scale == rhs.scale && lhs.background == rhs.background }

        public func hash(into hasher: inout Hasher) {
            hasher.combine(size.width)
            hasher.combine(size.height)
            hasher.combine(scale)
            hasher.combine(background)
        }
    }

    private let limit: Int
    private let mix: (@escaping () -> Void) -> Void
    private let deliver: (@escaping () -> Void) -> Void
    private let ready: () -> Void
    private var pictures: [(request: Request, picture: ChatBackgroundPicture)] = []
    private var running: Request?
    private var waiting: Request?

    public convenience init(ready: @escaping () -> Void) {
        let queue = DispatchQueue(label: "org.telegram.ChatBackground", qos: .userInitiated)
        self.init(limit: Self.maximumBytes, mix: { queue.async(execute: DispatchWorkItem(block: $0)) }, deliver: { DispatchQueue.main.async(execute: DispatchWorkItem(block: $0)) }, ready: ready)
    }

    init(limit: Int, mix: @escaping (@escaping () -> Void) -> Void, deliver: @escaping (@escaping () -> Void) -> Void, ready: @escaping () -> Void) {
        (self.limit, self.mix, self.deliver, self.ready) = (limit, mix, deliver, ready)
    }

    public var bytes: Int { pictures.reduce(0) { $0 + $1.picture.rgba.count } }

    public func picture(_ request: Request) -> ChatBackgroundPicture? {
        if let index = pictures.firstIndex(where: { $0.request == request }) {
            let known = pictures.remove(at: index)
            pictures.append(known)
            waiting = nil
            return known.picture
        }
        if running == nil { start(request) } else { waiting = request == running ? nil : request }
        return pictures.last { $0.request.background == request.background }?.picture
    }

    private func start(_ request: Request) {
        running = request
        mix { [weak self, deliver] in
            let picture = request.background.picture(size: request.size, scale: request.scale)
            deliver { self?.finish(request, picture) }
        }
    }

    private func finish(_ request: Request, _ picture: ChatBackgroundPicture?) {
        running = nil
        if let picture, picture.rgba.count <= limit {
            pictures.append((request, picture))
            while bytes > limit { pictures.removeFirst() }
            ready()
        }
        guard let next = waiting else { return }
        waiting = nil
        start(next)
    }
}
