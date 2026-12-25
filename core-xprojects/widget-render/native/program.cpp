#include "../include/widget_render.h"
#include "host.h"
#include "widget_render/src/lib.rs.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <deque>
#include <exception>
#include <string>

#include <malloc.h>

using widget_renderer::Host;

struct widget_render {
    std::unique_ptr<Host> host;
    std::deque<std::string> messages;
    std::string text;
    std::vector<uint8_t> pixels;
    /// What the heap grew by in this widget's calls.
    int64_t held = 0;
};

namespace {

constexpr double MAXIMUM_WIDTH = 4096, MAXIMUM_HEIGHT = 16384, MAXIMUM_SCALE = 4, MAXIMUM_PLACE = 1 << 20;

/// All widgets share one process of 1 GiB. The program itself maps about 270 MB of it and the fonts up to 192 MB; this is
/// what the documents, canvases and pictures may hold together, and the rest is for the one call that runs.
constexpr int64_t MAXIMUM_HEAP = int64_t(288) << 20;

std::vector<widget_render*> widgets;

int64_t heap() {
    auto info = mallinfo2();
    return int64_t(info.uordblks) + int64_t(info.hblkhd);
}

/// Counts what a call leaves behind towards its widget. Past the limit the largest widget ends, and the others go on.
struct Account {
    widget_render* widget;
    int64_t before = heap();
    explicit Account(widget_render* widget) : widget(widget) {}
    ~Account() {
        int64_t now = heap();
        widget->held += now - before;
        if (now <= MAXIMUM_HEAP) return;
        auto largest = std::max_element(widgets.begin(), widgets.end(), [](auto* a, auto* b) { return a->held < b->held; });
        if (largest == widgets.end()) return;
        (*largest)->host = nullptr;
        (*largest)->messages = {};
        (*largest)->held = 0;
        malloc_trim(0);
    }
};

/// Runs `body` on the renderer. An exception ends the widget and never leaves this library.
template <typename Body>
bool guarded(widget_render* widget, Body body) {
    widget->pixels = {};
    if (!widget->host) return false;
    Account account(widget);
    try {
        std::vector<twidget::Json> out = body(*widget->host);
        for (const auto& message : out) widget->messages.push_back(message.dump());
        return true;
    } catch (const std::exception& error) {
        std::fprintf(stderr, "widget_render: %s\n", error.what());
    } catch (...) {
        std::fprintf(stderr, "widget_render: an unknown exception\n");
    }
    return false;
}

bool fits(double value, double maximum) { return std::isfinite(value) && std::fabs(value) <= maximum; }
widget_render_bytes view(const std::string& text) { return {reinterpret_cast<const uint8_t*>(text.data()), text.size()}; }

} // namespace

extern "C" {

size_t widget_render_prepare(const uint8_t* directories, size_t count) {
    // One arena, so that the heap can be measured as a whole.
    mallopt(M_ARENA_MAX, 1);
    return widget_renderer::prepare_fonts({directories, count});
}

widget_render* widget_render_new(double width, double scale, bool dark) {
    if (!fits(width, MAXIMUM_WIDTH) || width <= 0 || !fits(scale, MAXIMUM_SCALE) || scale < 1) return nullptr;
    auto widget = std::make_unique<widget_render>();
    widget->host = widget_renderer::new_host(widget_renderer::new_platform(), width, scale, dark);
    // The app limits the height of a bubble itself.
    std::vector<twidget::Json> out;
    widget->host->renderer().set_max_height(MAXIMUM_HEIGHT, out);
    widgets.push_back(widget.get());
    return widget.release();
}

void widget_render_free(widget_render* widget) {
    widgets.erase(std::remove(widgets.begin(), widgets.end(), widget), widgets.end());
    delete widget;
}

bool widget_render_receive(widget_render* widget, const uint8_t* json, size_t count) {
    return guarded(widget, [&](Host& host) { return host.take({json, count}); });
}

bool widget_render_set_width(widget_render* widget, double width) {
    if (!fits(width, MAXIMUM_WIDTH) || width <= 0) return false;
    return guarded(widget, [&](Host& host) {
        std::vector<twidget::Json> out;
        host.renderer().set_width(width, out);
        return out;
    });
}

bool widget_render_set_dark(widget_render* widget, bool dark) {
    return guarded(widget, [&](Host& host) {
        std::vector<twidget::Json> out;
        host.renderer().set_theme(dark, out);
        return out;
    });
}

bool widget_render_pointer(widget_render* widget, int32_t action, double x, double y, int32_t modifiers) {
    if (!fits(x, MAXIMUM_PLACE) || !fits(y, MAXIMUM_PLACE)) return true;
    return guarded(widget, [&](Host& host) {
        if (action >= 3) return host.renderer().hover(action - 3, x, y, modifiers & 15);
        return host.renderer().touch(std::max(action, 0), x, y, 1, true, true, modifiers & 15);
    });
}

bool widget_render_wheel(widget_render* widget, double x, double y, double dx, double dy, int32_t modifiers) {
    if (!fits(x, MAXIMUM_PLACE) || !fits(y, MAXIMUM_PLACE) || !fits(dx, MAXIMUM_PLACE) || !fits(dy, MAXIMUM_PLACE)) return true;
    return guarded(widget, [&](Host& host) { return host.renderer().wheel(x, y, dx, dy, 0, modifiers & 15); });
}

bool widget_render_tick(widget_render* widget) {
    return guarded(widget, [](Host& host) { return host.renderer().tick(); });
}

widget_render_bytes widget_render_next(widget_render* widget) {
    if (widget->messages.empty()) return {nullptr, 0};
    widget->text = std::move(widget->messages.front());
    widget->messages.pop_front();
    return view(widget->text);
}

double widget_render_next_tick(widget_render* widget) {
    widget->pixels = {};
    // An ended widget is due at once: its next tick says so.
    if (!widget->host) return 0;
    auto& renderer = widget->host->renderer();
    return renderer.wants_tick() ? 0 : std::max(renderer.next_tick_in(), 0.0);
}

bool widget_render_is_dirty(widget_render* widget) { return widget->host && widget->host->renderer().dirty(); }

widget_render_bytes widget_render_selection(widget_render* widget) {
    widget->text.clear();
    guarded(widget, [&](Host& host) {
        if (host.renderer().may_have_selection()) widget->text = host.renderer().selected_text();
        return std::vector<twidget::Json>();
    });
    return widget->text.empty() ? widget_render_bytes{nullptr, 0} : view(widget->text);
}

bool widget_render_clear_selection(widget_render* widget) { return widget->host && widget->host->renderer().clear_selection(); }

widget_render_bytes widget_render_paint(widget_render* widget, uint32_t width, uint32_t height, double top, double scale) {
    if (!fits(top, 1 << 24) || !fits(scale, MAXIMUM_SCALE) || scale <= 0) return {nullptr, 0};
    std::vector<uint8_t> pixels;
    guarded(widget, [&](Host& host) {
        auto painter = host.paint(width, height, float(top), float(scale));
        auto data = painter->data();
        if (painter->width() != width || painter->height() != height) return std::vector<twidget::Json>();
        pixels.assign(data.begin(), data.end());
        for (size_t at = 0; at + 3 < pixels.size(); at += 4) std::swap(pixels[at], pixels[at + 2]);
        return std::vector<twidget::Json>();
    });
    widget->pixels = std::move(pixels);
    if (widget->pixels.empty()) return {nullptr, 0};
    return {widget->pixels.data(), widget->pixels.size()};
}

} // extern "C"
