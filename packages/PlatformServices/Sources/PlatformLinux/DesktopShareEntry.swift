import Foundation

/// "Send files with Telegram" for the file managers of Linux: an entry of the application menu that starts the program with `--share` and the files, written once.
///
/// It has no `MimeType=` on purpose. An entry of the person's own folder with a type becomes the program that opens that type, also where another program had it (checked with
/// `xdg-mime` and `gio mime`: a `image/png` entry in `~/.local/share/applications` won over an installed viewer, and `NoDisplay=true` did not prevent it). Without a type nothing is
/// opened by it, and the file managers list it where they list all programs ("Open With", "Other Application").
public struct DesktopShareEntry {
    public static let name = "org.telegram.ShareFiles.desktop"

    private let executable: String, icon: String?, marker: String
    private let files = FileManager.default
    var environment = ProcessInfo.processInfo.environment
    var home = NSHomeDirectory()
    var flatpakInfo = "/.flatpak-info"

    public init(executable: String, icon: String? = nil, marker: String) {
        (self.executable, self.icon, self.marker) = (executable, icon, marker)
    }

    /// True when the entry was written now. Nothing is written in a sandbox, for a path that the format cannot hold, or when the mark of an earlier start is there (a person who removed the entry keeps it removed).
    @discardableResult
    public func writeOnce() -> Bool {
        guard environment["SNAP"]?.isEmpty != false, !files.fileExists(atPath: flatpakInfo), !files.fileExists(atPath: marker), Self.isPath(executable), !executable.contains("=") else { return false }
        let data = environment["XDG_DATA_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home + "/.local/share"
        let path = data + "/applications/" + Self.name
        if !files.fileExists(atPath: path) {
            let argument = Self.escaped(executable, ["%": "%%", "\\": #"\\\\"#, "\"": #"\\""#, "`": #"\\`"#, "$": #"\\$"#])
            let picture = icon.flatMap { Self.isPath($0) ? "Icon=\(Self.escaped($0, ["\\": #"\\"#]))\n" : nil } ?? ""
            let entry = """
            [Desktop Entry]
            Type=Application
            Name=Send files with Telegram
            TryExec=\(Self.escaped(executable, ["\\": #"\\"#]))
            Exec="\(argument)" --share %F
            \(picture)Terminal=false
            StartupWMClass=telegram

            """
            do {
                try files.createDirectory(atPath: data + "/applications", withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                try Data(entry.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
            } catch {
                return false
            }
            files.createFile(atPath: marker, contents: Data())
            return true
        }
        files.createFile(atPath: marker, contents: Data())
        return false
    }

    private static func isPath(_ text: String) -> Bool {
        text.hasPrefix("/") && !text.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
    }

    private static func escaped(_ text: String, _ replacements: [Unicode.Scalar: String]) -> String {
        text.unicodeScalars.map { replacements[$0] ?? String($0) }.joined()
    }
}
