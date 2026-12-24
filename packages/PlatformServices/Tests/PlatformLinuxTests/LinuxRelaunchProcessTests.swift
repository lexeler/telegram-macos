import Foundation
@testable import PlatformLinux
import XCTest
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

#if os(Linux)
final class LinuxRelaunchProcessTests: XCTestCase {
    private static let variable = "RELAUNCH_PROBE"

    func testProbe() throws {
        guard let folder = ProcessInfo.processInfo.environment[Self.variable] else { return }
        let log = URL(fileURLWithPath: folder).appendingPathComponent("log")
        let earlier = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        let arguments = CommandLine.arguments.dropFirst().joined(separator: " ")
        if let first = earlier.split(separator: "\n").first?.split(separator: " ").dropFirst().first.flatMap({ Int32($0) }) {
            let status = (try? String(contentsOfFile: "/proc/\(first)/stat", encoding: .utf8)) ?? ""
            let state = status.split(separator: ")").last?.split(separator: " ").first.map(String.init) ?? "gone"
            try Self.append("again \(getpid()) before-ended=\(state == "gone" || state == "Z" || state == "X") \(arguments)", to: log)
            return
        }
        try Self.append("first \(getpid()) \(arguments)", to: log)
        let relaunch = LinuxRelaunch()
        try relaunch.schedule()
        try relaunch.schedule()
        Thread.sleep(forTimeInterval: 0.7)
        try Self.append("ending", to: log)
        exit(0)
    }

    private static func append(_ line: String, to log: URL) throws {
        let earlier = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        try (earlier + line + "\n").write(to: log, atomically: true, encoding: .utf8)
    }

    private func run(_ environment: [String: String], in folder: URL) throws -> [String] {
        let probe = Process()
        probe.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        probe.arguments = ["PlatformLinuxTests.LinuxRelaunchProcessTests/testProbe"]
        probe.environment = ProcessInfo.processInfo.environment.merging(environment.merging([Self.variable: folder.path]) { $1 }) { $1 }
        probe.standardOutput = FileHandle.nullDevice
        probe.standardError = FileHandle.nullDevice
        try probe.run()
        probe.waitUntilExit()
        let log = folder.appendingPathComponent("log")
        let deadline = Date().addingTimeInterval(30)
        while Date() < deadline, ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").count < 3 { Thread.sleep(forTimeInterval: 0.05) }
        Thread.sleep(forTimeInterval: 2)
        return try String(contentsOf: log, encoding: .utf8).split(separator: "\n").map(String.init)
    }

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("relaunch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func testTheProcessEndsAndComesBackOnceWithTheSameArguments() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let lines = try run([:], in: folder)
        XCTAssertEqual(lines.count, 3, "\(lines)")
        guard lines.count == 3 else { return }
        XCTAssertEqual(lines[1], "ending")
        XCTAssertTrue(lines[2].hasPrefix("again "), lines[2])
        XCTAssertTrue(lines[2].contains(" before-ended=true "), lines[2])
        XCTAssertNotEqual(lines[0].split(separator: " ")[1], lines[2].split(separator: " ")[1])
        XCTAssertTrue(lines[2].hasSuffix(" PlatformLinuxTests.LinuxRelaunchProcessTests/testProbe"), lines[2])
    }

    func testAnAppImageComesBackThroughTheImage() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let image = folder.appendingPathComponent("Made Up.AppImage")
        let log = folder.appendingPathComponent("log").path
        try "#!/bin/sh\necho \"image $*\" >> \"\(log)\"\n".write(to: image, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: image.path)
        let inside = URL(fileURLWithPath: try FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe")).deletingLastPathComponent().path
        let lines = try run(["APPIMAGE": image.path, "APPDIR": inside], in: folder)
        XCTAssertEqual(lines.count, 3, "\(lines)")
        XCTAssertEqual(lines.last, "image PlatformLinuxTests.LinuxRelaunchProcessTests/testProbe")
    }
}
#endif
