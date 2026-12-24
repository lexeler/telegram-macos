import TelegramCore

public protocol MessageTextContext: AnyObject {
    var appConfiguration: AppConfiguration { get }
    var timestamp: Int32 { get }
}
