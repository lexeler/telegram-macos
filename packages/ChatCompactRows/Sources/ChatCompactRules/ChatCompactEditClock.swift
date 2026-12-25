import Foundation

public enum ChatCompactEditClock {
    public static func date(editedAt: Int32, timeDifference: TimeInterval) -> Date {
        Date(timeIntervalSince1970: TimeInterval(editedAt) - timeDifference)
    }
}
