//! The Linux side of twidget's portable renderer: its fonts and text widths, in safe Rust on the text library the
//! app's own screens use there. `native/host.cpp` hands the renderer to it.

mod fonts;
mod guard;

pub use ffi::{Host, Metrics, new_host};
pub use fonts::{Platform, prepare};
use guard::admits;

#[cxx::bridge(namespace = "widget_render")]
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

    extern "Rust" {
        type Platform;
        fn create_font(self: &mut Platform, families: &[u8], size: f32, weight: i32, italic: bool, features: &[u8], metrics: &mut Metrics) -> i32;
        fn delete_font(self: &mut Platform, font: i32);
        fn text_width(self: &mut Platform, font: i32, text: &[u8]) -> f32;
        /// Whether a message is within the bounds the renderer is given.
        fn admits(json: &[u8]) -> bool;
    }

    unsafe extern "C++" {
        include!("host.h");
        type Host;
        fn new_host(platform: Box<Platform>, width: f64, scale: f64, dark: bool) -> UniquePtr<Host>;
        /// The renderer's messages for the app (a JSON array), or an error for a message it was not given.
        fn receive(self: Pin<&mut Host>, json: &[u8]) -> Result<String>;
        fn width(self: &Host) -> f64;
        fn height(self: &Host) -> i32;
    }
}
