#pragma once

#include "backend.h"
#include "renderer.h"
#include "rust/cxx.h"

#include <memory>
#include <vector>

namespace widget_renderer {

struct Platform;
struct Painter;

class Host {
public:
    Host(rust::Box<Platform> platform, double width, double scale, bool dark);
    ~Host();

    rust::String receive(rust::Slice<const uint8_t> json);
    std::vector<twidget::Json> take(rust::Slice<const uint8_t> json);
    double width() const { return renderer_->width(); }
    int32_t height() const { return renderer_->viewport_height(); }
    rust::Box<Painter> paint(uint32_t top, uint32_t height);
    rust::Box<Painter> paint(uint32_t width, uint32_t height, float top, float scale);
    twlite::Renderer& renderer() { return *renderer_; }

private:
    class Backend;
    std::unique_ptr<Backend> backend_;
    std::unique_ptr<twlite::Renderer> renderer_;
};

std::unique_ptr<Host> new_host(rust::Box<Platform> platform, double width, double scale, bool dark);

} // namespace widget_renderer
