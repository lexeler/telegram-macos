import Foundation
import PlatformServices

public enum ProfileDataFormat {
    public static let current = 1
    public static let markerName = ".data-format"
}

public enum ProfileDataAccess: Equatable {
    case allowed
    case newerFormat(Int)
}

private func parseProfileDataFormat(_ value: String) -> Int? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, trimmed.count <= 9, trimmed.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }), let format = Int(trimmed), format > 0 else {
        return nil
    }
    return format
}

private func marker(in rootPath: String) -> URL { URL(fileURLWithPath: rootPath).appendingPathComponent(ProfileDataFormat.markerName, isDirectory: false) }

public func readProfileDataFormat(rootPath: String) -> Int? {
    guard let file = Platform.current.regularFiles.readFile(marker(in: rootPath), maximumBytes: 64) else { return nil }
    return String(bytes: file.bytes, encoding: .utf8).flatMap(parseProfileDataFormat)
}

public func profileDataAccess(rootPath: String, supported: Int = ProfileDataFormat.current) -> ProfileDataAccess {
    guard let recorded = readProfileDataFormat(rootPath: rootPath), recorded > supported else {
        return .allowed
    }
    return .newerFormat(recorded)
}

public func recordProfileDataFormat(rootPath: String, format: Int = ProfileDataFormat.current) -> Bool {
    guard format > 0 else {
        return false
    }
    let isRecorded = { (readProfileDataFormat(rootPath: rootPath) ?? 0) >= format }
    if isRecorded() {
        return true
    }
    let files = Platform.current.regularFiles, path = marker(in: rootPath).path, staging = path + ".staging-" + UUID().uuidString
    defer { files.removeFile(staging) }
    guard FileManager.default.createFile(atPath: staging, contents: Data("\(format)\n".utf8), attributes: [.posixPermissions: 0o600]), writeToDisk(staging) else {
        return false
    }
    if isRecorded() {
        return true
    }
    guard files.moveFile(staging, replacing: path) else {
        return false
    }
    #if !os(Windows)
    _ = writeToDisk(rootPath)
    #endif
    return isRecorded()
}

private func writeToDisk(_ path: String) -> Bool {
    #if os(Windows)
    guard let file = FileHandle(forWritingAtPath: path) else { return false }
    defer { try? file.close() }
    return (try? file.synchronize()) != nil
    #else
    let descriptor = open(path, O_RDONLY | O_CLOEXEC)
    guard descriptor >= 0 else { return false }
    defer { close(descriptor) }
    #if canImport(Darwin)
    if fcntl(descriptor, F_FULLFSYNC) == 0 { return true }
    #endif
    return fsync(descriptor) == 0
    #endif
}
