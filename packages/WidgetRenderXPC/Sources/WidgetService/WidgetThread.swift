import Foundation

/// The one thread all widgets are drawn on. A locked-down helper can't use dispatch queues: their workers read `/proc`.
final class WidgetThread {
    static let shared = WidgetThread()
    /// The renderer walks a page as deep as it is nested.
    private static let stackBytes = 16 << 20

    private let condition = NSCondition()
    private var jobs: [() -> Void] = []
    private var timers: [Int: (due: Double, job: () -> Void)] = [:]
    private var lastTimer = 0
    private var ranTimer = false

    private init() {
        let thread = Thread { [self] in while true { next()() } }
        thread.stackSize = Self.stackBytes
        thread.start()
    }

    func async(_ job: @escaping () -> Void) {
        condition.withLock {
            jobs.append(job)
            condition.signal()
        }
    }

    /// Runs `job` once the system's uptime reaches `due`, unless it is cancelled before.
    func schedule(at due: Double, _ job: @escaping () -> Void) -> Int {
        condition.withLock {
            lastTimer += 1
            timers[lastTimer] = (due, job)
            condition.signal()
            return lastTimer
        }
    }

    func cancel(_ timer: Int) { condition.withLock { timers[timer] = nil } }

    private func next() -> () -> Void {
        condition.lock()
        defer { condition.unlock() }
        while true {
            let now = ProcessInfo.processInfo.systemUptime, first = timers.min { $0.value.due < $1.value.due }
            // Timers and messages take turns, so that neither holds the other up without end.
            if let first, first.value.due <= now, !ranTimer || jobs.isEmpty {
                ranTimer = true
                timers[first.key] = nil
                return first.value.job
            }
            ranTimer = false
            if !jobs.isEmpty { return jobs.removeFirst() }
            if let first, first.value.due <= now { continue }
            if let first { condition.wait(until: Date(timeIntervalSinceNow: first.value.due - now)) } else { condition.wait() }
        }
    }
}
