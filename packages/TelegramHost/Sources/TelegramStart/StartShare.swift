import Foundation
import PlatformServices

/// Files that another program hands to Telegram (`Telegram --share <files>`): at the first start, or through the second start of a running copy.
/// This is only the way in. What happens with the files (the choice of a chat, the window that asks before anything is sent) belongs to the one that connects with `connect`.
final class StartShare {
    struct Files: Equatable {
        var urls: [URL] = []
        var problems: [String] = []
    }

    /// At most this many paths of one message are looked at, and this many lists wait for a window that is not ready.
    static let pathLimit = 500, waitingLimit = 8

    private let warn: (String) -> Void, activate: () -> Void, inspect: (String) -> String?, seconds: TimeInterval, queue: DispatchQueue
    private var handler: (([URL]) -> Void)?
    private var waiting: [[URL]] = []

    /// `inspect` answers nil for a path that can be read, else what is wrong with it. It runs off the main queue: a path on a network drive that does not answer cannot freeze the window,
    /// it is given up after `seconds`.
    init(warn: @escaping (String) -> Void, activate: @escaping () -> Void = { Platform.current.application.activate(ignoringOtherApps: true) },
         inspect: @escaping (String) -> String? = { StartShare.problem($0) }, within seconds: TimeInterval = 3, queue: DispatchQueue = .global(qos: .userInitiated)) {
        (self.warn, self.activate, self.inspect, self.seconds, self.queue) = (warn, activate, inspect, seconds, queue)
    }

    static func problem(_ path: String, files: FileManager = .default) -> String? {
        guard PlatformShareMessage.isAbsolutePath(path) else { return "\(path) is not an absolute path" }
        guard files.fileExists(atPath: path) else { return "\(path) does not exist" }
        guard files.isReadableFile(atPath: path) else { return "\(path) can't be read" }
        return nil
    }

    /// The files of a list of absolute paths that this process can read. A folder is kept: a drop into a chat takes it too.
    static func readable(_ paths: [String], files: FileManager = .default) -> Files {
        var result = Files()
        for path in paths {
            if let problem = Self.problem(path, files: files) { result.problems.append(problem) } else { result.urls.append(URL(fileURLWithPath: path)) }
        }
        return result
    }

    private final class Answers: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [String??]
        init(count: Int) { stored = Array(repeating: nil, count: count) }
        func set(_ index: Int, _ problem: String?) { lock.lock(); stored[index] = .some(problem); lock.unlock() }
        var all: [String??] { lock.lock(); defer { lock.unlock() }; return stored }
    }

    /// Called on the main queue. The paths are looked at off it; what was found when the last one answered, or after the time, arrives on the main queue.
    func receive(_ paths: [String]) {
        if paths.count > Self.pathLimit { warn("Not shared: only the first \(Self.pathLimit) of \(paths.count) files are taken") }
        let paths = Array(paths.prefix(Self.pathLimit)), answers = Answers(count: paths.count), group = DispatchGroup(), inspect = self.inspect
        for (index, path) in paths.enumerated() {
            group.enter()
            queue.async {
                answers.set(index, inspect(path))
                group.leave()
            }
        }
        var isDone = false
        let finish = { [weak self] in
            guard !isDone else { return }
            isDone = true
            self?.arrived(paths, answers.all)
        }
        group.notify(queue: .main, execute: finish)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: finish)
    }

    private func arrived(_ paths: [String], _ answers: [String??]) {
        var urls: [URL] = []
        for (path, answer) in zip(paths, answers) {
            switch answer {
            case .none: warn("Not shared: \(path) did not answer in time")
            case let .some(problem?): warn("Not shared: \(problem)")
            case .some(nil): urls.append(URL(fileURLWithPath: path))
            }
        }
        guard !urls.isEmpty else { return }
        activate()
        guard let handler else {
            waiting.append(urls)
            if waiting.count > Self.waitingLimit {
                waiting.removeFirst()
                warn("Not shared: too many lists of files wait for the share window, the oldest was dropped")
            }
            return
        }
        handler(urls)
    }

    func connect(_ handler: @escaping ([URL]) -> Void) {
        self.handler = handler
        let early = waiting
        waiting = []
        early.forEach(handler)
    }

    var isConnected: Bool { handler != nil }

    /// Runs `action` only when something is connected to take the files. The menus of the system that offer Telegram for files are written under this guard: a person who used one
    /// of them with nothing behind it would see the window come forward and nothing else.
    func whenConnected(_ action: () -> Void) { if handler != nil { action() } }

    var isWaiting: Bool { !waiting.isEmpty }
    var waitingLists: Int { waiting.count }
}

extension TelegramStart {
    public struct ShareRefused: Error, CustomStringConvertible {
        public let description: String
    }

    /// `--share` and everything after it are files, whatever they look like (a name may start with `-`). Taken only before a `--` mark, which makes the rest of a command line data.
    public static func takeShare(from arguments: inout [String]) -> [String]? {
        guard let option = arguments.firstIndex(of: "--share"), arguments.firstIndex(of: "--").map({ $0 > option }) ?? true else { return nil }
        defer { arguments.removeSubrange(option...) }
        var files = Array(arguments[(option + 1)...])
        if files.first == "--" { files.removeFirst() }
        return files
    }

    /// For the start of the program (see `StartLinks.handOver`): true when the files are in the running copy and this start has nothing left to do.
    public static func handOver(files: [String], to folder: URL) throws -> Bool { try StartLinks.handOver(files: files, to: folder) }

    /// What a start with `--share` carries: absolute paths of what exists, and one line for every word that is not shared. Nothing is sent by this.
    public static func sharedFiles(_ arguments: [String], in folder: String = FileManager.default.currentDirectoryPath) throws -> (paths: [String], problems: [String]) {
        var paths: [String] = [], problems: [String] = []
        for argument in PlatformShareMessage.resolve(arguments, in: folder) {
            switch argument {
            case let .file(path): paths.append(path)
            case let .refused(text, reason): problems.append("\(text.debugDescription) \(reason)")
            }
        }
        let files = StartShare.readable(paths)
        problems += files.problems
        let usable = files.urls.map(\.path)
        guard !usable.isEmpty else { throw ShareRefused(description: "No file to share. " + (problems.isEmpty ? "Name the files after --share." : problems.joined(separator: "; ") + ".")) }
        if case let .failure(refusal) = PlatformShareMessage.encode(usable) { throw ShareRefused(description: describe(refusal)) }
        return (usable, problems)
    }

    static func describe(_ refusal: PlatformShareMessage.Refusal) -> String {
        switch refusal {
        case .noFiles: return "No file to share."
        case let .tooLong(bytes, limit): return "Too many files to hand over at once: the list takes \(bytes) bytes and \(limit) is the most. Share fewer files, or a folder."
        case let .tooMany(count, limit): return "Too many files to hand over at once: \(count) is more than the \(limit) that Telegram takes. Share fewer files, or a folder."
        case let .notAPath(path): return "\(path.debugDescription) is not a path that every program can read."
        }
    }
}
