import Foundation
import PlatformServices

/// Files that another program hands to Telegram (`Telegram --share <files>`): at the first start, or through the second start of a running copy.
/// This is only the way in. What happens with the files (the choice of a chat, the window that asks before anything is sent) belongs to the one that connects with `connect`.
final class StartShare {
    struct Files: Equatable {
        var urls: [URL] = []
        var problems: [String] = []
    }

    private let warn: (String) -> Void, activate: () -> Void
    private var handler: (([URL]) -> Void)?
    private var waiting: [[URL]] = []

    init(warn: @escaping (String) -> Void, activate: @escaping () -> Void = { Platform.current.application.activate(ignoringOtherApps: true) }) {
        (self.warn, self.activate) = (warn, activate)
    }

    /// The files of a list of absolute paths that this process can read. A folder is kept: a drop into a chat takes it too.
    static func readable(_ paths: [String], files: FileManager = .default) -> Files {
        var result = Files()
        for path in paths {
            guard PlatformShareMessage.isAbsolutePath(path) else { result.problems.append("\(path) is not an absolute path") ; continue }
            guard files.fileExists(atPath: path) else { result.problems.append("\(path) does not exist"); continue }
            guard files.isReadableFile(atPath: path) else { result.problems.append("\(path) can't be read"); continue }
            result.urls.append(URL(fileURLWithPath: path))
        }
        return result
    }

    /// Called on the main queue.
    func receive(_ paths: [String]) {
        let files = Self.readable(paths)
        files.problems.forEach { warn("Not shared: \($0)") }
        guard !files.urls.isEmpty else { return }
        activate()
        guard let handler else { return waiting.append(files.urls) }
        handler(files.urls)
    }

    func connect(_ handler: @escaping ([URL]) -> Void) {
        self.handler = handler
        let early = waiting
        waiting = []
        early.forEach(handler)
    }

    var isWaiting: Bool { !waiting.isEmpty }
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
        case let .notAPath(path): return "\(path.debugDescription) is not a path that every program can read."
        }
    }
}
