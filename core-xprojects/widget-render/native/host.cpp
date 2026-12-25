#include "host.h"

#include "filters.h"
#include "widget_render/src/lib.rs.h"

#include <algorithm>
#include <array>
#include <stdexcept>

namespace widget_renderer {

namespace {

rust::Slice<const uint8_t> bytes(const std::string& text) { return {reinterpret_cast<const uint8_t*>(text.data()), text.size()}; }
rust::Slice<const uint8_t> steps(const std::vector<twlite::Path::Op>& ops) { return {reinterpret_cast<const uint8_t*>(ops.data()), ops.size()}; }
rust::Slice<const float> floats(const std::vector<float>& values) { return {values.data(), values.size()}; }
Color convert(const twlite::Color& c) { return {c.r, c.g, c.b, c.a}; }

std::vector<Stop> convert(const std::vector<twlite::Stop>& list) {
    std::vector<Stop> out;
    out.reserve(list.size());
    for (const auto& stop : list) out.push_back({stop.offset, convert(stop.color)});
    return out;
}
rust::Slice<const Stop> slice(const std::vector<Stop>& stops) { return {stops.data(), stops.size()}; }

Shape shape(const twlite::Command& c) {
    const auto& q = c.radii;
    return {c.rect.x, c.rect.y, c.rect.w, c.rect.h, {q.tlx, q.tly, q.trx, q.try_, q.brx, q.bry, q.blx, q.bly}, c.has_clip, {c.clip.x, c.clip.y, c.clip.w, c.clip.h}};
}

/// An SVG gradient's x1, y1, x2, y2, r, fx, fy as the painter takes them: a radial one runs from its focus to its circle.
std::array<float, 6> gradient(int kind, const float (&g)[7]) {
    if (kind == 2) return {g[5], g[6], 0, g[0], g[1], g[4]};
    return {g[0], g[1], g[2], g[3], 0, 0};
}

void draw_path(Painter& painter, const twlite::Path& path) {
    if (path.fill) {
        auto at = gradient(path.gradient, {path.x1, path.y1, path.x2, path.y2, path.r, path.fx, path.fy});
        auto stops = convert(path.stops);
        painter.fill_path(steps(path.ops), floats(path.points), path.evenodd, convert(path.fill_color), uint8_t(path.gradient), {at.data(), at.size()}, slice(stops));
    }
    if (path.stroke) {
        auto at = gradient(path.stroke_gradient, path.sg);
        auto stops = convert(path.stroke_stops);
        Stroke stroke{path.stroke_width, path.line_cap, path.line_join, path.miter_limit, path.dash_offset};
        painter.stroke_path(steps(path.ops), floats(path.points), stroke, floats(path.dashes), convert(path.stroke_color), uint8_t(path.stroke_gradient), {at.data(), at.size()}, slice(stops));
    }
}

void run_filters(Painter& painter, const twlite::Filters& filters) {
    auto pixels = painter.filter_pixels();
    if (!pixels.empty()) twlite::filter_pixels(pixels.data(), int(painter.width()), int(painter.height()), size_t(painter.width()) * 4, false, filters, painter.scale());
}

void draw(Painter& painter, Platform& platform, const twlite::DisplayList& list) {
    using twlite::Cmd;
    std::vector<const twlite::Command*> filters;
    for (const auto& c : list) {
        switch (c.kind) {
        case Cmd::FillRect: painter.fill_rect(shape(c), convert(c.color)); break;
        case Cmd::StrokeRect: painter.stroke_rect(shape(c), convert(c.color), c.width); break;
        case Cmd::FillEllipse: painter.ellipse(shape(c), convert(c.color), 0); break;
        case Cmd::StrokeEllipse:
            if (c.width > 0) painter.ellipse(shape(c), convert(c.color), c.width);
            break;
        case Cmd::Text: painter.text(platform, c.font, bytes(c.text), c.x, c.y, convert(c.color)); break;
        case Cmd::Image: painter.image(platform, c.image, c.canvas, shape(c)); break;
        case Cmd::Linear:
        case Cmd::Radial:
        case Cmd::Conic: {
            const float at[] = {c.ax, c.ay, c.bx, c.by};
            auto stops = convert(c.stops);
            painter.gradient_rect(shape(c), uint8_t(int(c.kind) - int(Cmd::Linear) + 1), {at, 4}, slice(stops));
            break;
        }
        case Cmd::ClipPush: {
            static const twlite::Path none;
            const auto& path = c.path ? *c.path : none;
            painter.clip_push(shape(c), steps(path.ops), floats(path.points), path.evenodd);
            break;
        }
        case Cmd::ClipPop: painter.clip_pop(); break;
        case Cmd::Path:
            if (c.path) draw_path(painter, *c.path);
            break;
        case Cmd::GroupPush: painter.group_push({c.matrix[0], c.matrix[1], c.matrix[2], c.matrix[3], c.matrix[4], c.matrix[5]}, c.opacity, c.hidden); break;
        case Cmd::GroupPop: painter.group_pop(); break;
        case Cmd::Shadow: painter.shadow(shape(c), convert(c.color), {c.ax, c.ay, c.bx, c.by}, c.inset); break;
        case Cmd::FilterPush:
            painter.filter_push(false);
            filters.push_back(&c);
            break;
        case Cmd::FilterPop:
            if (filters.empty()) break;
            if (filters.back()->filter) run_filters(painter, *filters.back()->filter);
            painter.filter_pop(shape(*filters.back()), false);
            filters.pop_back();
            break;
        case Cmd::Backdrop:
            painter.filter_push(true);
            if (c.filter) run_filters(painter, *c.filter);
            painter.filter_pop(shape(c), true);
            break;
        }
    }
}

} // namespace

class Host::Backend : public twlite::Backend {
public:
    explicit Backend(rust::Box<Platform> platform) : platform_(std::move(platform)) {}

    int create_font(const std::string& families, float size, int weight, bool italic, const std::string& features, twlite::FontMetrics& out) override {
        Metrics metrics{};
        int font = platform_->create_font(bytes(families), size, weight, italic, bytes(features), metrics);
        out.ascent = metrics.ascent;
        out.descent = metrics.descent;
        out.height = metrics.height;
        out.x_height = metrics.x_height;
        out.zero_width = metrics.zero_width;
        twlite::set_em_box(out, metrics.typographic_ascent, metrics.typographic_descent, size);
        return font;
    }

    void delete_font(int font) override { platform_->delete_font(font); }
    float text_width(int font, const std::string& text) override { return platform_->text_width(font, bytes(text)); }
    bool load_image(int id, const std::string& url, float& w, float& h) override { return platform_->load_image(id, bytes(url), w, h); }

    void canvas_run(int id, int w, int h, const std::vector<twlite::CanvasOp>& ops) override {
        using twlite::CanvasOp;
        const std::vector<twlite::CanvasClip>* clips = nullptr;
        platform_->canvas_unclip(id);
        for (const CanvasOp& op : ops) {
            if (op.kind == CanvasOp::Reset) {
                platform_->canvas_reset(id, w, h);
                clips = nullptr;
                continue;
            }
            if (op.kind == CanvasOp::PutImage) {
                if (op.rgba) platform_->canvas_put(id, int(std::clamp(op.dx, -65536.0f, 65536.0f)), int(std::clamp(op.dy, -65536.0f, 65536.0f)), op.w, op.h, {op.rgba->data(), op.rgba->size()});
                continue;
            }
            if (op.clips.get() != clips) {
                clips = op.clips.get();
                platform_->canvas_unclip(id);
                if (clips)
                    for (const auto& clip : *clips) platform_->canvas_clip(id, steps(clip.path.ops), floats(clip.path.points), clip.evenodd);
            }
            const float* m = op.matrix;
            CanvasStyle style{{m[0], m[1], m[2], m[3], m[4], m[5]}, op.alpha, uint8_t(op.composite), convert(op.shadow_color), op.shadow_blur, op.shadow_x, op.shadow_y};
            Stroke stroke{op.line_width, op.line_cap, op.line_join, op.miter_limit, op.dash_offset};
            const float* a = op.paint.args;
            const std::array<float, 6> at{a[0], a[1], a[2], a[3], a[4], a[5]};
            auto stops = convert(op.paint.stops);
            auto color = convert(op.paint.color);
            auto kind = uint8_t(op.paint.kind);
            switch (op.kind) {
            case CanvasOp::Fill: platform_->canvas_fill(id, style, steps(op.path.ops), floats(op.path.points), op.evenodd, kind, at, slice(stops), color); break;
            case CanvasOp::Stroke: platform_->canvas_stroke(id, style, steps(op.path.ops), floats(op.path.points), stroke, floats(op.dashes), kind, at, slice(stops), color); break;
            case CanvasOp::Clear: platform_->canvas_clear(id, steps(op.path.ops), floats(op.path.points)); break;
            case CanvasOp::Text:
                platform_->canvas_text(id, style, op.font, bytes(op.text), {op.x, op.y, op.scale_x, op.text_dx}, op.stroke_text, stroke, floats(op.dashes), kind, at, slice(stops), color);
                break;
            case CanvasOp::Image:
                platform_->canvas_image(id, style, op.image, op.canvas, {op.sx, op.sy, op.sw, op.sh}, {op.dx, op.dy, op.dw, op.dh}, op.smoothing);
                break;
            default: break;
            }
        }
    }

    bool canvas_read(int id, int x, int y, int w, int h, std::vector<uint8_t>& rgba) override {
        auto read = platform_->canvas_read(id, x, y, w, h);
        rgba.assign(read.begin(), read.end());
        return !rgba.empty();
    }

    void canvas_release(int id) override { platform_->canvas_release(id); }
    Platform& platform() { return *platform_; }

private:
    rust::Box<Platform> platform_;
};

Host::Host(rust::Box<Platform> platform, double width, double scale, bool dark)
    : backend_(std::make_unique<Backend>(std::move(platform))), renderer_(std::make_unique<twlite::Renderer>(width, scale, dark, *backend_)) {}

Host::~Host() = default;

rust::String Host::receive(rust::Slice<const uint8_t> json) {
    twidget::Json answers = twidget::Json::array();
    for (auto& answer : take(json)) answers.push(std::move(answer));
    return rust::String::lossy(answers.dump());
}

std::vector<twidget::Json> Host::take(rust::Slice<const uint8_t> json) {
    if (!admits(json)) throw std::invalid_argument("a message out of bounds");
    auto message = twidget::Json::parse(std::string_view(reinterpret_cast<const char*>(json.data()), json.size()));
    if (!message) throw std::invalid_argument("an unreadable message");
    return renderer_->receive(*message);
}

rust::Box<Painter> Host::paint(uint32_t top, uint32_t height) { return paint(renderer_->px_width(), height, float(top), float(renderer_->dpr())); }

rust::Box<Painter> Host::paint(uint32_t width, uint32_t height, float top, float scale) {
    auto painter = new_painter(width, height, scale, top);
    draw(*painter, backend_->platform(), renderer_->paint());
    return painter;
}

std::unique_ptr<Host> new_host(rust::Box<Platform> platform, double width, double scale, bool dark) {
    return std::make_unique<Host>(std::move(platform), width, scale, dark);
}

} // namespace widget_renderer
