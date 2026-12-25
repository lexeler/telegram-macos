// The widget renderer for the helper program: one renderer for each widget, one call at a time.
#ifndef WIDGET_RENDER_H
#define WIDGET_RENDER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifndef __clang__
#define _Nullable
#define _Nonnull
#endif

#ifdef __cplusplus
extern "C" {
#endif

typedef struct widget_render widget_render;

/// Bytes that stay valid until the next call for the same widget; NULL when there are none.
typedef struct {
    const uint8_t *_Nullable bytes;
    size_t count;
} widget_render_bytes;

/// Maps the fonts in `directories`, joined by line breaks, before the process gives up its files. Returns their count.
size_t widget_render_prepare(const uint8_t *_Nonnull directories, size_t count);

widget_render *_Nullable widget_render_new(double width, double scale, bool dark);
void widget_render_free(widget_render *_Nullable widget);

/// False from any of these means that the widget has to end: a message out of bounds, or a failure in the renderer.
bool widget_render_receive(widget_render *_Nonnull widget, const uint8_t *_Nonnull json, size_t count);
bool widget_render_set_width(widget_render *_Nonnull widget, double width);
bool widget_render_set_dark(widget_render *_Nonnull widget, bool dark);
/// `action`: 0 down, 1 drag, 2 up, 3 move, 4 exit. `modifiers`: 1 option, 2 control, 4 command, 8 shift.
bool widget_render_pointer(widget_render *_Nonnull widget, int32_t action, double x, double y, int32_t modifiers);
/// A scroll in CSS px, positive to the right and down.
bool widget_render_wheel(widget_render *_Nonnull widget, double x, double y, double dx, double dy, int32_t modifiers);
bool widget_render_tick(widget_render *_Nonnull widget);

/// The next message for the app (JSON) of those the calls above have left.
widget_render_bytes widget_render_next(widget_render *_Nonnull widget);
/// Seconds until a tick is due: 0 for the next frame, infinity when nothing is scheduled.
double widget_render_next_tick(widget_render *_Nonnull widget);
bool widget_render_is_dirty(widget_render *_Nonnull widget);
widget_render_bytes widget_render_selection(widget_render *_Nonnull widget);
bool widget_render_clear_selection(widget_render *_Nonnull widget);

/// Paints `height` rows of the document from `top` on into premultiplied BGRA without gaps; everything in device px.
widget_render_bytes widget_render_paint(widget_render *_Nonnull widget, uint32_t width, uint32_t height, double top, double scale);

#ifdef __cplusplus
}
#endif

#endif
