use crate::{Metrics, canvas::Canvas, images::premultiply};
use cosmic_text::{
    Attrs, AttrsList, CacheKey, CacheKeyFlags, Command, Family, FeatureTag, FontFeatures, FontSystem, Hinting, ShapeLine, Shaping, Style, SwashCache, SwashContent, Weight, Wrap, fontdb,
};
use std::{
    collections::HashMap,
    path::Path,
    sync::{Arc, Mutex, MutexGuard, PoisonError},
};
use tiny_skia::{FillRule, FilterQuality, Mask, Paint, Path as Outline, PathBuilder, Pixmap, PixmapPaint, Shader, Stroke, Transform};

const SANS: [&str; 7] = ["Noto Sans", "DejaVu Sans", "Liberation Sans", "Nimbus Sans", "Cantarell", "Adwaita Sans", "Ubuntu"];
const SERIF: [&str; 4] = ["Noto Serif", "DejaVu Serif", "Liberation Serif", "Nimbus Roman"];
const MONOSPACE: [&str; 5] = ["Noto Sans Mono", "DejaVu Sans Mono", "Liberation Mono", "Nimbus Mono PS", "Ubuntu Mono"];
const EMOJI: [&str; 5] = ["Noto Color Emoji", "Apple Color Emoji", "Twemoji", "JoyPixels", "OpenMojiColor"];

const MAXIMUM_FACES: usize = 2048;
const MAXIMUM_FONTS: usize = 4096;
const MAXIMUM_SIZE: f32 = 4096.0;
/// Longer text is measured in pieces, so one call never shapes more than this at once.
const MAXIMUM_PIECE: usize = 1 << 14;
const MAXIMUM_GLYPHS: usize = 4096;

static SHARED: Mutex<Option<FontSystem>> = Mutex::new(None);

/// Maps every installed font of `directories`. The helper calls it before it gives up its files: afterwards no font
/// can be opened, only the mapped ones are used. Returns how many faces there are.
pub fn prepare<P: AsRef<Path>>(directories: &[P], locale: &str) -> usize {
    let mut database = fontdb::Database::new();
    for directory in directories {
        database.load_fonts_dir(directory);
    }
    let mut system = FontSystem::new_with_locale_and_db(locale.to_owned(), database);
    let faces: Vec<_> = system.db().faces().map(|face| (face.id, face.weight)).collect();
    let mut kept = 0;
    for (id, weight) in faces {
        if kept < MAXIMUM_FACES && system.get_font(id, weight).is_some() { kept += 1 } else { system.db_mut().remove_face(id) }
    }
    *SHARED.lock().unwrap_or_else(PoisonError::into_inner) = Some(system);
    kept
}

fn shared() -> MutexGuard<'static, Option<FontSystem>> {
    SHARED.lock().unwrap_or_else(PoisonError::into_inner)
}

struct Font {
    family: String,
    size: f32,
    weight: Weight,
    style: Style,
    features: FontFeatures,
}

impl Font {
    fn attributes(&self) -> Attrs<'_> {
        Attrs::new().family(Family::Name(&self.family)).weight(self.weight).style(self.style).font_features(self.features.clone())
    }
}

/// A glyph as it is drawn: an outline at the font's size, or the picture of a coloured one with its place.
#[derive(Clone)]
enum Glyph {
    Outline(Arc<Outline>),
    Picture(Arc<Pixmap>, i32, i32),
    Empty,
}

/// The fonts of one widget, by the handles the renderer holds.
#[derive(Default)]
pub struct Platform {
    fonts: HashMap<i32, Font>,
    last: i32,
    glyphs: HashMap<CacheKey, Glyph>,
    pub(crate) images: HashMap<i32, Arc<Pixmap>>,
    pub(crate) canvases: HashMap<i32, Canvas>,
}

impl Platform {
    pub(crate) fn create_font(&mut self, families: &[u8], size: f32, weight: i32, italic: bool, features: &[u8], metrics: &mut Metrics) -> i32 {
        let mut shared = shared();
        let Some(system) = shared.as_mut().filter(|_| self.fonts.len() < MAXIMUM_FONTS && size.is_finite()) else { return 0 };
        let Some(family) = family(&String::from_utf8_lossy(families), system.db()) else { return 0 };
        let font = Font {
            family,
            size: size.clamp(0.0, MAXIMUM_SIZE),
            weight: Weight(weight.clamp(1, 1000) as u16),
            style: if italic { Style::Italic } else { Style::Normal },
            features: parse_features(&String::from_utf8_lossy(features)),
        };
        let Some(measured) = measure(&font, system) else { return 0 };
        let Some(handle) = self.last.checked_add(1) else { return 0 };
        *metrics = measured;
        self.last = handle;
        self.fonts.insert(handle, font);
        handle
    }

    pub(crate) fn delete_font(&mut self, font: i32) {
        self.fonts.remove(&font);
    }

    pub(crate) fn text_width(&mut self, font: i32, text: &[u8]) -> f32 {
        let mut shared = shared();
        let (Some(system), Some(font)) = (shared.as_mut(), self.fonts.get(&font)) else { return 0.0 };
        width(font, &String::from_utf8_lossy(text), system)
    }
}

impl Platform {
    /// Draws `text` with its baseline at the origin of `transform`; with a `stroke`, its outlines.
    #[allow(clippy::too_many_arguments)]
    pub(crate) fn draw(&mut self, font: i32, text: &[u8], transform: Transform, paint: &Paint, stroke: Option<&Stroke>, pixels: &mut Pixmap, clip: Option<&Mask>) {
        let mut shared = shared();
        let (Some(system), Some(font)) = (shared.as_mut(), self.fonts.get(&font)) else { return };
        let opacity = if let Shader::SolidColor(color) = &paint.shader { color.alpha() } else { 1.0 };
        let mut left = 0.0;
        for line in lines(&String::from_utf8_lossy(text)) {
            let shaped = shape(font, &line, system);
            for layout in shaped.layout(font.size, None, Wrap::None, None, None, Hinting::Disabled) {
                for glyph in &layout.glyphs {
                    let key = CacheKey::new(glyph.font_id, glyph.glyph_id, font.size, (0.0, 0.0), glyph.font_weight, glyph.cache_key_flags | CacheKeyFlags::DISABLE_HINTING).0;
                    if self.glyphs.len() >= MAXIMUM_GLYPHS { self.glyphs.clear() }
                    let place = transform.pre_translate(left + glyph.x + glyph.x_offset * font.size, glyph.y - glyph.y_offset * font.size);
                    match self.glyphs.entry(key).or_insert_with(|| load(key, system)) {
                        Glyph::Outline(outline) => match stroke {
                            Some(stroke) => pixels.stroke_path(outline, paint, stroke, place, clip),
                            None => pixels.fill_path(outline, paint, FillRule::Winding, place, clip),
                        },
                        Glyph::Picture(picture, x, y) => {
                            let how = PixmapPaint { opacity, blend_mode: paint.blend_mode, quality: FilterQuality::Bilinear };
                            pixels.draw_pixmap(*x, *y, (**picture).as_ref(), &how, place, clip);
                        }
                        Glyph::Empty => {}
                    }
                }
                left += layout.w;
            }
        }
    }
}

fn load(key: CacheKey, system: &mut FontSystem) -> Glyph {
    let mut cache = SwashCache::new();
    if let Some(image) = cache.get_image_uncached(system, key).filter(|image| image.content == SwashContent::Color) {
        let mut data = image.data;
        premultiply(&mut data);
        let picture = tiny_skia::IntSize::from_wh(image.placement.width, image.placement.height).and_then(|size| Pixmap::from_vec(data, size));
        return picture.map_or(Glyph::Empty, |picture| Glyph::Picture(Arc::new(picture), image.placement.left, -image.placement.top));
    }
    let Some(commands) = cache.get_outline_commands_uncached(system, key) else { return Glyph::Empty };
    let mut path = PathBuilder::new();
    for command in &commands {
        // Fonts count upwards from the baseline.
        match command {
            Command::MoveTo(p) => path.move_to(p.x, -p.y),
            Command::LineTo(p) => path.line_to(p.x, -p.y),
            Command::QuadTo(a, p) => path.quad_to(a.x, -a.y, p.x, -p.y),
            Command::CurveTo(a, b, p) => path.cubic_to(a.x, -a.y, b.x, -b.y, p.x, -p.y),
            Command::Close => path.close(),
        }
    }
    path.finish().map_or(Glyph::Empty, |path| Glyph::Outline(Arc::new(path)))
}

fn width(font: &Font, text: &str, system: &mut FontSystem) -> f32 {
    lines(text)
        .map(|line| shape(font, &line, system).spans.iter().flat_map(|span| &span.words).flat_map(|word| &word.glyphs).map(|glyph| glyph.x_advance * font.size).sum::<f32>())
        .sum()
}

/// `text` in pieces of bounded length. A line break would end the paragraph; the renderer breaks lines itself.
fn lines(text: &str) -> impl Iterator<Item = String> + '_ {
    let mut rest = text;
    std::iter::from_fn(move || {
        let (piece, after) = rest.split_at(rest.floor_char_boundary(MAXIMUM_PIECE));
        rest = after;
        (!piece.is_empty()).then(|| piece.replace(['\n', '\r', '\u{85}', '\u{2028}', '\u{2029}'], " "))
    })
}

fn shape(font: &Font, line: &str, system: &mut FontSystem) -> ShapeLine {
    ShapeLine::new(system, line, &AttrsList::new(&font.attributes()), Shaping::Advanced, 8)
}

fn measure(font: &Font, system: &mut FontSystem) -> Option<Metrics> {
    let families = [Family::Name(&font.family)];
    let id = system.db().query(&fontdb::Query { families: &families, weight: font.weight, stretch: fontdb::Stretch::Normal, style: font.style })?;
    let zero_width = width(font, "0", system);
    system.db().with_face_data(id, |data, index| {
        let face = ttf_parser::Face::parse(data, index).ok()?;
        let scale = font.size / f32::from(face.units_per_em());
        let (ascent, descent) = (f32::from(face.ascender()) * scale, f32::from(face.descender()) * -scale);
        Some(Metrics {
            ascent,
            descent,
            height: ascent + descent + f32::from(face.line_gap()) * scale,
            x_height: face.x_height().map_or(font.size / 2.0, |height| f32::from(height) * scale),
            zero_width,
            typographic_ascent: face.typographic_ascender().map_or(0.0, f32::from),
            typographic_descent: face.typographic_descender().map_or(0.0, |descent| -f32::from(descent)),
        })
    })?
}

/// The first family of a CSS `font-family` list that is installed; the app's text font when none is.
fn family(list: &str, database: &fontdb::Database) -> Option<String> {
    let installed = |name: &str| database.faces().flat_map(|face| &face.families).find(|(family, _)| family.eq_ignore_ascii_case(name)).map(|(family, _)| family.clone());
    let first = |names: &[&str]| names.iter().find_map(|name| installed(name));
    let named = list.split(',').map(|name| name.trim_matches(|c: char| c.is_ascii_whitespace() || c == '"' || c == '\'')).filter(|name| !name.is_empty()).find_map(|name| {
        match name.to_ascii_lowercase().as_str() {
            "-apple-system" | "blinkmacsystemfont" | "system-ui" | "ui-sans-serif" | "sans-serif" | "roboto" | "inter" | "helvetica" | "helvetica neue" => first(&SANS),
            "serif" | "ui-serif" => first(&SERIF),
            "monospace" | "ui-monospace" | "menlo" | "sf mono" => first(&MONOSPACE),
            "emoji" | "apple color emoji" => first(&EMOJI),
            _ => installed(name),
        }
    });
    named.or_else(|| first(&SANS)).or_else(|| database.faces().next().and_then(|face| face.families.first()).map(|(name, _)| name.clone()))
}

/// `tag=value` pairs joined by commas, as the renderer writes them; anything else is left out.
fn parse_features(list: &str) -> FontFeatures {
    let mut features = FontFeatures::new();
    for (tag, value) in list.split(',').filter_map(|pair| pair.split_once('=')).take(32) {
        if let (Ok(tag), Ok(value)) = (<&[u8; 4]>::try_from(tag.trim().as_bytes()), value.trim().parse()) { features.set(FeatureTag::new(tag), value); }
    }
    features
}
