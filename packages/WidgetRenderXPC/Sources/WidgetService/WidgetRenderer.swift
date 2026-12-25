import Foundation
import WidgetRendererNative

/// twidget's renderer of one widget. A failure inside it, or a message it does not take, ends the widget.
final class WidgetRenderer {
    struct Failure: Error {}

    enum Pointer: Int32 { case down, drag, up, move, exit }

    private let widget: OpaquePointer

    static func prepare(fonts directories: [String]) {
        let list = Array(directories.joined(separator: "\n").utf8)
        widget_render_prepare(list, list.count)
    }

    init?(width: Double, scale: Double, isDark: Bool) {
        guard let widget = widget_render_new(width, scale, isDark) else { return nil }
        self.widget = widget
    }

    deinit { widget_render_free(widget) }

    private func check(_ isDone: Bool) throws { if !isDone { throw Failure() } }

    func receive(_ json: String) throws {
        let bytes = Array(json.utf8)
        try check(widget_render_receive(widget, bytes, bytes.count))
    }

    func setWidth(_ width: Double) throws { try check(widget_render_set_width(widget, width)) }
    func setDark(_ isDark: Bool) throws { try check(widget_render_set_dark(widget, isDark)) }
    func pointer(_ action: Pointer, x: Double, y: Double, modifiers: Int32) throws { try check(widget_render_pointer(widget, action.rawValue, x, y, modifiers)) }
    func wheel(x: Double, y: Double, dx: Double, dy: Double, modifiers: Int32) throws { try check(widget_render_wheel(widget, x, y, dx, dy, modifiers)) }
    func tick() throws { try check(widget_render_tick(widget)) }

    func nextMessage() -> Data? { copy(widget_render_next(widget)) }
    var secondsToTick: Double { widget_render_next_tick(widget) }
    var isDirty: Bool { widget_render_is_dirty(widget) }
    var selection: String? { copy(widget_render_selection(widget)).map { String(decoding: $0, as: UTF8.self) } }
    func clearSelection() { widget_render_clear_selection(widget) }

    func paint(width: Int, height: Int, top: Double, scale: Double) -> Data? { copy(widget_render_paint(widget, UInt32(width), UInt32(height), top, scale)) }

    private func copy(_ found: widget_render_bytes) -> Data? { found.bytes.map { Data(bytes: $0, count: found.count) } }
}
