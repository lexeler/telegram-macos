import Foundation

package final class RunningExport {
    package final class Preparation {
        package init() {}
    }

    package private(set) var session: AnyObject?

    package init() {}

    package func claim(_ session: AnyObject) -> Bool {
        if self.session != nil {
            return false
        }
        self.session = session
        return true
    }

    package func release(_ session: AnyObject) {
        if self.session === session {
            self.session = nil
        }
    }
}

package let runningExport = RunningExport()
