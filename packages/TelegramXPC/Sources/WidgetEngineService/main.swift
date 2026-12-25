import Foundation
import IsolatedProcess
import PlatformServices
import WidgetEngineServer
import WidgetRenderContract

let folder = URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath().deletingLastPathComponent()
let engines = WidgetEngineService.configured(resources: WidgetEngineService.resources(inFolder: folder))
engines.requiresSandbox = false

ProcessIsolatedHelper.run(WidgetServiceHelper.engineHelper, channels: WidgetServiceHelper.host { role, channel in
    switch role {
    case .engine: return engines.engine(on: channel)
    case .validator: return engines.validator(on: channel)
    case .renderer: return nil
    }
}) { _, _ in .failure(.malformedInput) }
