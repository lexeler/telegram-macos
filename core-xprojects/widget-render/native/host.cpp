#include "host.h"

#include "widget_render/src/lib.rs.h"

#include <stdexcept>

namespace widget_render {

namespace {

rust::Slice<const uint8_t> bytes(const std::string& text) { return {reinterpret_cast<const uint8_t*>(text.data()), text.size()}; }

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
    bool load_image(int, const std::string&, float&, float&) override { return false; }

private:
    rust::Box<Platform> platform_;
};

Host::Host(rust::Box<Platform> platform, double width, double scale, bool dark)
    : backend_(std::make_unique<Backend>(std::move(platform))), renderer_(std::make_unique<twlite::Renderer>(width, scale, dark, *backend_)) {}

Host::~Host() = default;

rust::String Host::receive(rust::Slice<const uint8_t> json) {
    if (!admits(json)) throw std::invalid_argument("a message out of bounds");
    auto message = twidget::Json::parse(std::string_view(reinterpret_cast<const char*>(json.data()), json.size()));
    if (!message) throw std::invalid_argument("an unreadable message");
    twidget::Json answers = twidget::Json::array();
    for (auto& answer : renderer_->receive(*message)) answers.push(std::move(answer));
    return rust::String::lossy(answers.dump());
}

std::unique_ptr<Host> new_host(rust::Box<Platform> platform, double width, double scale, bool dark) {
    return std::make_unique<Host>(std::move(platform), width, scale, dark);
}

} // namespace widget_render
