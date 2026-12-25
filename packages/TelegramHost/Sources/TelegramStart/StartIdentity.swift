/// Who the program is to the system: Windows shows its notifications under this name and keeps its secrets and its links under this id.
public enum StartIdentity {
    public static let id = "org.telegram.desktop"
    public static let name = "Telegram"
    /// The id under which the program kept its secrets while it was still LoomDesktop. The key of the databases of such a profile is found there and copied.
    public static let earlierID = "org.telegram.loom.desktop"
}
