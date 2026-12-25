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

typedef struct {
    const uint8_t *_Nullable bytes;
    size_t count;
} widget_render_bytes;

size_t widget_render_prepare(const uint8_t *_Nonnull directories, size_t count);

widget_render *_Nullable widget_render_new(double width, double scale, bool dark);
void widget_render_free(widget_render *_Nullable widget);

bool widget_render_receive(widget_render *_Nonnull widget, const uint8_t *_Nonnull json, size_t count);
bool widget_render_set_width(widget_render *_Nonnull widget, double width);
bool widget_render_set_dark(widget_render *_Nonnull widget, bool dark);
bool widget_render_pointer(widget_render *_Nonnull widget, int32_t action, double x, double y, int32_t modifiers);
bool widget_render_wheel(widget_render *_Nonnull widget, double x, double y, double dx, double dy, int32_t modifiers);
bool widget_render_tick(widget_render *_Nonnull widget);

widget_render_bytes widget_render_next(widget_render *_Nonnull widget);
double widget_render_next_tick(widget_render *_Nonnull widget);
bool widget_render_is_dirty(widget_render *_Nonnull widget);
widget_render_bytes widget_render_selection(widget_render *_Nonnull widget);
bool widget_render_clear_selection(widget_render *_Nonnull widget);

widget_render_bytes widget_render_paint(widget_render *_Nonnull widget, uint32_t width, uint32_t height, double top, double scale);

#ifdef __cplusplus
}
#endif

#endif
