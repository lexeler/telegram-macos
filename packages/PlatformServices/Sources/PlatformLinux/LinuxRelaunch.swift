import Foundation
import PlatformServices
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

public enum LinuxRelaunchError: Error, Equatable {
    case flatpak
    case unknownProgram
    case noWaiter
    case noLock
}

public final class LinuxRelaunch: PlatformRelaunching {
    private static let lock = NSLock()
    private static var held: Int32?

    struct System {
        var environment: [String: String] = ProcessInfo.processInfo.environment
        var arguments: [String] = Array(CommandLine.arguments.dropFirst())
        var executable: () -> String? = { try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe") }
        var exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
        var isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    }

    let system: System

    init(_ system: System = System()) {
        self.system = system
    }

    public static func install() {
        Platform.installRelaunch(LinuxRelaunch())
    }

    public func relaunchAfterExit() throws {
        try schedule()
    }

    func program() throws -> String {
        guard !system.exists("/.flatpak-info") else { throw LinuxRelaunchError.flatpak }
        guard var running = system.executable() else { throw LinuxRelaunchError.unknownProgram }
        let replaced = " (deleted)"
        if running.hasSuffix(replaced), !system.exists(running) { running = String(running.dropLast(replaced.count)) }
        if let image = system.environment["APPIMAGE"], let folder = system.environment["APPDIR"], !folder.isEmpty, running.hasPrefix(folder + "/") {
            guard system.isExecutable(image) else { throw LinuxRelaunchError.unknownProgram }
            return image
        }
        guard system.isExecutable(running) else { throw LinuxRelaunchError.unknownProgram }
        return running
    }

    func command(lockPath: String) throws -> [String] {
        let program = try program()
        guard let waiter = ["/usr/bin/flock", "/bin/flock"].first(where: system.isExecutable) else { throw LinuxRelaunchError.noWaiter }
        return [waiter, "--no-fork", lockPath, program] + system.arguments
    }

    func environment(for program: String) -> [String: String] {
        var environment = system.environment
        guard let folder = bundle(of: program), let libraries = environment["LD_LIBRARY_PATH"] else { return environment }
        let kept = libraries.split(separator: ":").filter { $0 != folder && !$0.hasPrefix(folder + "/") }
        environment["LD_LIBRARY_PATH"] = kept.isEmpty ? nil : kept.joined(separator: ":")
        return environment
    }

    func directory(for program: String, current: String) -> String {
        guard let folder = bundle(of: program), current == folder || current.hasPrefix(folder + "/") else { return current }
        return system.environment["OWD"] ?? "/"
    }

    private func bundle(of program: String) -> String? {
        guard program == system.environment["APPIMAGE"], let folder = system.environment["APPDIR"], !folder.isEmpty else { return nil }
        return folder
    }

    func schedule() throws {
        try Self.lock.withLock {
            guard Self.held == nil else { return }
            let folder = system.environment["XDG_RUNTIME_DIR"].flatMap { system.exists($0) ? $0 : nil } ?? NSTemporaryDirectory()
            let path = URL(fileURLWithPath: folder).appendingPathComponent("relaunch-\(UUID().uuidString).lock").path
            #if os(Linux)
            let command = try command(lockPath: path)
            let descriptor = open(path, O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC, 0o600)
            guard descriptor >= 0 else { throw LinuxRelaunchError.noLock }
            let waiting = Process()
            waiting.executableURL = URL(fileURLWithPath: command[0])
            waiting.arguments = Array(command.dropFirst())
            waiting.environment = environment(for: command[3])
            waiting.currentDirectoryURL = URL(fileURLWithPath: directory(for: command[3], current: FileManager.default.currentDirectoryPath))
            do {
                guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { throw LinuxRelaunchError.noLock }
                try waiting.run()
            } catch {
                close(descriptor)
                unlink(path)
                throw error
            }
            Self.held = descriptor
            #else
            _ = try command(lockPath: path)
            throw LinuxRelaunchError.noWaiter
            #endif
        }
    }
}
