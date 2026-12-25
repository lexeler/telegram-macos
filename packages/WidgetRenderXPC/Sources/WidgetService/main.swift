import Foundation
import IsolatedProcess
import PlatformLinux
import PlatformServices
import WidgetRenderContract
import WidgetRenderCore

ProcessIsolatedHelper.run(WidgetServiceHelper.helper, prepare: { WidgetRenderer.prepare(fonts: LinuxFonts.directories()) }, channels: WidgetServiceHelper.host { role, channel in
    // The widget's scripts need an engine, which this program does not have yet.
    guard role == .renderer else { return nil }
    let session = WidgetSession(client: WidgetRenderClientChannel(channel)) { [weak channel] in channel?.close() }
    return IsolatedChannel.Handlers(onMessage: { [weak channel] message in
        if !WidgetRenderChannel.receive(message, for: session) { channel?.close() }
    }, onEnd: session.destroy)
}) { request, _ in
    guard case let .decodePayload(payload, gzipOnly)? = WidgetRenderRequest(.decodePayload, body: request.payload) else { return .failure(.malformedInput) }
    return WidgetPayload.decode(payload, gzipOnly: gzipOnly).flatMap { WidgetRenderReply.payload($0).encode() }.map(Result.success) ?? .failure(.malformedInput)
}
