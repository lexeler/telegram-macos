import Foundation

public enum ChatCompactEditClock {
    /// The moment of an edit as the clock of this computer shows it. The server stamps edits with its own clock;
    /// every other time in the chat subtracts the difference to it first.
    public static func date(editedAt: Int32, timeDifference: TimeInterval) -> Date {
        Date(timeIntervalSince1970: TimeInterval(editedAt) - timeDifference)
    }
}
