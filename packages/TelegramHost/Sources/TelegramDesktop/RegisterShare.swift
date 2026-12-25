import Foundation
#if os(Linux)
import PlatformLinux
#elseif os(Windows)
import PlatformWindows
#endif

/// Other programs can send files to Telegram: "Telegram" in the Send to menu of the Windows Explorer, "Send files with Telegram" in the menus of the Linux file managers.
/// Each is written once; `folder` is the folder of this copy, where the mark that it was written is kept.
func registerShare(in folder: URL) {
    guard let program = Bundle.main.executablePath else { return }
    #if os(Windows)
    WindowsSendTo(folder: WindowsSendTo.folder(), program: program, marker: folder.appendingPathComponent("send-to-written").path).installOnce()
    #elseif os(Linux)
    let script = URL(fileURLWithPath: program).deletingLastPathComponent().appendingPathComponent("Telegram").path
    let icon = URL(fileURLWithPath: program).deletingLastPathComponent().appendingPathComponent("Logo_64.png").path
    DesktopShareEntry(executable: FileManager.default.isExecutableFile(atPath: script) ? script : program,
                      icon: FileManager.default.fileExists(atPath: icon) ? icon : nil, marker: folder.appendingPathComponent("share-entry-written").path).writeOnce()
    #endif
}
