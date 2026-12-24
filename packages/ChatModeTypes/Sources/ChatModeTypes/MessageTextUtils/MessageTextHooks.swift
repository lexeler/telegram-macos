import CurrencyFormat
import TelegramContext

public struct MessageTextHooks {
    public let currentContext: () -> (any MessageTextContext)?
    public let formatAmount: (Int64, String) -> String

    public init(currentContext: @escaping () -> (any MessageTextContext)?,
                formatAmount: @escaping (Int64, String) -> String = { amount, currency in
                    return formatCurrencyAmount(amount, currency: currency)
                }) {
        self.currentContext = currentContext
        self.formatAmount = formatAmount
    }

    public static var shared: MessageTextHooks = MessageTextHooks(currentContext: { return nil })
}

public func installMessageTextHooks(_ hooks: MessageTextHooks) {
    MessageTextHooks.shared = hooks
}
