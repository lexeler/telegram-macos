import Dispatch
import Foundation

enum LinuxEndSignals {
    static let all = [SIGTERM, SIGHUP, SIGINT]
    private static let pipe = Pipe()
    private static var output: Int32 = -1
    private static var end: () -> Void = {}

    static func follow(_ handler: @escaping () -> Void) {
        end = handler
        output = pipe.fileHandleForWriting.fileDescriptor
        pipe.fileHandleForReading.readabilityHandler = {
            guard !$0.availableData.isEmpty else { return }
            DispatchQueue.main.async { end() }
        }
        let ignored = ignoredSignals()
        for number in all where ignored >> UInt64(number - 1) & 1 == 0 {
            signal(number) { _ in
                let error = errno
                signal(SIGTERM, SIG_DFL)
                signal(SIGHUP, SIG_DFL)
                signal(SIGINT, SIG_DFL)
                var byte: UInt8 = 1
                _ = write(LinuxEndSignals.output, &byte, 1)
                errno = error
            }
        }
    }

    private static func ignoredSignals() -> UInt64 {
        let status = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8)) ?? ""
        return status.split(separator: "\n").first { $0.hasPrefix("SigIgn:") }.flatMap { UInt64($0.dropFirst(7).trimmingCharacters(in: .whitespaces), radix: 16) } ?? 0
    }
}
