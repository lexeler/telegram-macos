//! The Linux side of twidget's portable renderer: its fonts, text widths, pictures, canvases and painting, in safe Rust
//! on the text and drawing libraries the app's own screens use there. `native/host.cpp` hands the renderer to it.

mod canvas;
mod fonts;
mod guard;
mod images;
mod paint;

pub use ffi::{Host, Metrics, new_host};
pub use fonts::{Platform, prepare};
use guard::admits;
pub use paint::Painter;
use paint::new_painter;

fn new_platform() -> Box<Platform> { Box::default() }

fn prepare_fonts(directories: &[u8]) -> usize {
    let directories = String::from_utf8_lossy(directories);
    prepare(&directories.lines().filter(|line| !line.is_empty()).collect::<Vec<_>>(), "en-US")
}

#[cxx::bridge(namespace = "widget_renderer")]
mod ffi {
    /// A font's measures in CSS px, and its typographic ascent and descent in the font's own units.
    #[derive(Clone, Copy, Debug, Default, PartialEq)]
    struct Metrics {
        ascent: f32,
        descent: f32,
        height: f32,
        x_height: f32,
        zero_width: f32,
        typographic_ascent: f32,
        typographic_descent: f32,
    }

    #[derive(Clone, Copy, Debug, Default)]
    struct Color {
        r: u8,
        g: u8,
        b: u8,
        a: u8,
    }

    #[derive(Clone, Copy, Debug, Default)]
    struct Stop {
        offset: f32,
        color: Color,
    }

    /// A box with its corners (x and y of each, clockwise from the top left) and the clip of its layer (x, y, w, h).
    #[derive(Clone, Copy, Debug, Default)]
    struct Shape {
        x: f32,
        y: f32,
        w: f32,
        h: f32,
        radii: [f32; 8],
        has_clip: bool,
        clip: [f32; 4],
    }

    /// `cap`: butt, round, square. `join`: miter, round, bevel.
    #[derive(Clone, Copy, Debug, Default)]
    struct Stroke {
        width: f32,
        cap: i32,
        join: i32,
        miter_limit: f32,
        dash_offset: f32,
    }

    /// What every drawing of a canvas has: its matrix, opacity, `globalCompositeOperation` and shadow.
    #[derive(Clone, Copy, Debug, Default)]
    struct CanvasStyle {
        matrix: [f32; 6],
        alpha: f32,
        composite: u8,
        shadow_color: Color,
        shadow_blur: f32,
        shadow_x: f32,
        shadow_y: f32,
    }

    extern "Rust" {
        /// Whether a message is within the bounds the renderer is given.
        fn admits(json: &[u8]) -> bool;

        /// Maps the fonts of the directories, one in each line.
        fn prepare_fonts(directories: &[u8]) -> usize;
        type Platform;
        fn new_platform() -> Box<Platform>;
        fn create_font(self: &mut Platform, families: &[u8], size: f32, weight: i32, italic: bool, features: &[u8], metrics: &mut Metrics) -> i32;
        fn delete_font(self: &mut Platform, font: i32);
        fn text_width(self: &mut Platform, font: i32, text: &[u8]) -> f32;
        fn load_image(self: &mut Platform, id: i32, url: &[u8], width: &mut f32, height: &mut f32) -> bool;
        fn canvas_reset(self: &mut Platform, id: i32, width: i32, height: i32);
        fn canvas_release(self: &mut Platform, id: i32);
        fn canvas_unclip(self: &mut Platform, id: i32);
        fn canvas_clip(self: &mut Platform, id: i32, steps: &[u8], points: &[f32], is_even_odd: bool);
        fn canvas_fill(self: &mut Platform, id: i32, style: &CanvasStyle, steps: &[u8], points: &[f32], is_even_odd: bool, kind: u8, at: &[f32; 6], stops: &[Stop], color: &Color);
        fn canvas_stroke(
            self: &mut Platform, id: i32, style: &CanvasStyle, steps: &[u8], points: &[f32], stroke: &Stroke, dashes: &[f32], kind: u8, at: &[f32; 6], stops: &[Stop], color: &Color,
        );
        fn canvas_clear(self: &mut Platform, id: i32, steps: &[u8], points: &[f32]);
        fn canvas_text(
            self: &mut Platform, id: i32, style: &CanvasStyle, font: i32, text: &[u8], place: &[f32; 4], is_stroke: bool, stroke: &Stroke, dashes: &[f32], kind: u8, at: &[f32; 6],
            stops: &[Stop], color: &Color,
        );
        fn canvas_image(self: &mut Platform, id: i32, style: &CanvasStyle, image: i32, source: i32, from: &[f32; 4], to: &[f32; 4], is_smooth: bool);
        fn canvas_put(self: &mut Platform, id: i32, x: i32, y: i32, width: i32, height: i32, rgba: &[u8]);
        fn canvas_read(self: &Platform, id: i32, x: i32, y: i32, width: i32, height: i32) -> Vec<u8>;

        type Painter;
        fn new_painter(width: u32, height: u32, scale: f32, top: f32) -> Box<Painter>;
        fn data(self: &Painter) -> &[u8];
        fn width(self: &Painter) -> u32;
        fn height(self: &Painter) -> u32;
        fn scale(self: &Painter) -> f32;
        fn fill_rect(self: &mut Painter, shape: &Shape, color: &Color);
        fn stroke_rect(self: &mut Painter, shape: &Shape, color: &Color, width: f32);
        /// Filled when `width` is 0.
        fn ellipse(self: &mut Painter, shape: &Shape, color: &Color, width: f32);
        fn gradient_rect(self: &mut Painter, shape: &Shape, kind: u8, at: &[f32], stops: &[Stop]);
        fn fill_path(self: &mut Painter, steps: &[u8], points: &[f32], is_even_odd: bool, color: &Color, kind: u8, at: &[f32], stops: &[Stop]);
        fn stroke_path(self: &mut Painter, steps: &[u8], points: &[f32], stroke: &Stroke, dashes: &[f32], color: &Color, kind: u8, at: &[f32], stops: &[Stop]);
        fn text(self: &mut Painter, platform: &mut Platform, font: i32, text: &[u8], x: f32, y: f32, color: &Color);
        fn image(self: &mut Painter, platform: &Platform, image: i32, canvas: i32, shape: &Shape);
        fn clip_push(self: &mut Painter, shape: &Shape, steps: &[u8], points: &[f32], is_even_odd: bool);
        fn clip_pop(self: &mut Painter);
        fn group_push(self: &mut Painter, matrix: &[f32; 6], opacity: f32, is_hidden: bool);
        fn group_pop(self: &mut Painter);
        fn shadow(self: &mut Painter, shape: &Shape, color: &Color, at: &[f32; 4], is_inset: bool);
        fn filter_push(self: &mut Painter, with_backdrop: bool);
        fn filter_pixels(self: &mut Painter) -> &mut [u8];
        fn filter_pop(self: &mut Painter, shape: &Shape, is_backdrop: bool);
    }

    unsafe extern "C++" {
        include!("host.h");
        type Host;
        fn new_host(platform: Box<Platform>, width: f64, scale: f64, dark: bool) -> UniquePtr<Host>;
        /// The renderer's messages for the app (a JSON array), or an error for a message it was not given.
        fn receive(self: Pin<&mut Host>, json: &[u8]) -> Result<String>;
        fn width(self: &Host) -> f64;
        fn height(self: &Host) -> i32;
        /// Draws `height` rows of the document from `top` on, in device px.
        fn paint(self: Pin<&mut Host>, top: u32, height: u32) -> Result<Box<Painter>>;
    }
}
