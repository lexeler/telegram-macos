import Foundation
#if os(Linux)
import PlatformServices
import WidgetEngineXPC
import WidgetRenderContract
import WidgetRenderXPC
#endif

enum StartWidgets {
    static func install() {
        #if os(Linux)
        PortableRemoteWidgets.install()
        let folder = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath().deletingLastPathComponent()
        if FileManager.default.isExecutableFile(atPath: folder.appendingPathComponent(WidgetServiceHelper.engineName).path) {
            WidgetEngineXPC.install(channels: WidgetServiceHelper.engineChannels)
        }
        #endif
    }
}
