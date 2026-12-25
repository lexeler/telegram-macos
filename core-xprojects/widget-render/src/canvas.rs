use crate::{
    ffi::{CanvasStyle, Color, Stop, Stroke},
    fonts::Platform,
    images::premultiply,
    paint::{blur_mask, geometry, gradient, line, solid},
};
use tiny_skia::{BlendMode, FillRule, FilterQuality, IntSize, Mask, MaskType, Paint, Path, Pattern, Pixmap, PixmapPaint, PixmapRef, Rect, Shader, SpreadMode, Transform};

/// The canvases of one widget together.
const MAXIMUM_PIXELS: u64 = 1 << 24;
const MAXIMUM_SIDE: u32 = 1 << 14;

/// The bitmap of a `<canvas>`, and the clip of the operations that run on it.
pub struct Canvas {
    pixels: Pixmap,
    clip: Option<Mask>,
}

impl Canvas {
    pub(crate) fn pixels(&self) -> PixmapRef<'_> { self.pixels.as_ref() }

    /// Runs `draw` with the operation's transparency, shadow and mode, the canvas's own px under it.
    fn composite(&mut self, style: &CanvasStyle, draw: impl FnOnce(&mut Pixmap, Option<&Mask>, BlendMode)) {
        let mode = mode(style.composite);
        let has_shadow = style.shadow_color.a > 0 && (style.shadow_blur > 0.0 || style.shadow_x != 0.0 || style.shadow_y != 0.0);
        // These modes change the canvas where nothing is drawn too, so they take the operation as a whole picture.
        let is_whole = matches!(mode, BlendMode::SourceIn | BlendMode::SourceOut | BlendMode::DestinationIn | BlendMode::DestinationAtop | BlendMode::Source);
        if !has_shadow && !is_whole { return draw(&mut self.pixels, self.clip.as_ref(), mode) }
        let Some(mut layer) = Pixmap::new(self.pixels.width(), self.pixels.height()) else { return };
        draw(&mut layer, None, BlendMode::SourceOver);
        let how = PixmapPaint { blend_mode: mode, ..PixmapPaint::default() };
        if has_shadow && [style.shadow_blur, style.shadow_x, style.shadow_y].iter().all(|value| value.is_finite()) {
            let mut shadow = Mask::from_pixmap(layer.as_ref(), MaskType::Alpha);
            blur_mask(&mut shadow, style.shadow_blur / 2.0);
            if let (Some(mut tinted), Some(all)) = (Pixmap::new(layer.width(), layer.height()), Rect::from_xywh(0.0, 0.0, layer.width() as f32, layer.height() as f32)) {
                tinted.fill_rect(all, &solid(&style.shadow_color), Transform::identity(), Some(&shadow));
                self.pixels.draw_pixmap(0, 0, tinted.as_ref(), &how, Transform::from_translate(style.shadow_x, style.shadow_y), self.clip.as_ref());
            }
        }
        self.pixels.draw_pixmap(0, 0, layer.as_ref(), &how, Transform::identity(), self.clip.as_ref());
    }
}

/// `globalCompositeOperation` in the order of its specification.
fn mode(composite: u8) -> BlendMode {
    use BlendMode::*;
    const MODES: [BlendMode; 26] = [
        SourceOver, SourceIn, SourceOut, SourceAtop, DestinationOver, DestinationIn, DestinationOut, DestinationAtop, Plus, Source, Xor, Multiply, Screen, Overlay, Darken,
        Lighten, ColorDodge, ColorBurn, HardLight, SoftLight, Difference, Exclusion, Hue, Saturation, Color, Luminosity,
    ];
    MODES.get(usize::from(composite)).copied().unwrap_or(SourceOver)
}

fn matrix(style: &CanvasStyle) -> Transform {
    let [a, b, c, d, x, y] = style.matrix;
    Transform::from_row(a, b, c, d, x, y)
}

fn rule(is_even_odd: bool) -> FillRule { if is_even_odd { FillRule::EvenOdd } else { FillRule::Winding } }

/// A canvas's paint: a colour, or a gradient whose kind and places are as `gradient` takes them.
fn paint(style: &CanvasStyle, kind: u8, at: &[f32], stops: &[Stop], color: &Color, transform: Transform) -> Paint<'static> {
    let mut paint = match kind {
        3 => gradient(3, &[at[0].to_degrees(), at[1], at[2]], stops, transform),
        0 => None,
        _ => gradient(kind, at, stops, transform),
    }
    .map_or(solid(color), |shader| Paint { shader, anti_alias: true, ..Paint::default() });
    paint.shader.apply_opacity(style.alpha.clamp(0.0, 1.0));
    paint
}

#[allow(clippy::too_many_arguments)]
impl Platform {
    /// Makes canvas `id` anew, transparent; without a bitmap when it is too large.
    pub(crate) fn canvas_reset(&mut self, id: i32, width: i32, height: i32) {
        self.canvases.remove(&id);
        let kept: u64 = self.canvases.values().map(|canvas| u64::from(canvas.pixels.width()) * u64::from(canvas.pixels.height())).sum();
        let (Ok(width), Ok(height)) = (u32::try_from(width), u32::try_from(height)) else { return };
        if width > MAXIMUM_SIDE || height > MAXIMUM_SIDE || kept + u64::from(width) * u64::from(height) > MAXIMUM_PIXELS { return }
        if let Some(pixels) = Pixmap::new(width, height) { self.canvases.insert(id, Canvas { pixels, clip: None }); }
    }

    pub(crate) fn canvas_release(&mut self, id: i32) { self.canvases.remove(&id); }

    pub(crate) fn canvas_unclip(&mut self, id: i32) { if let Some(canvas) = self.canvases.get_mut(&id) { canvas.clip = None } }

    pub(crate) fn canvas_clip(&mut self, id: i32, steps: &[u8], points: &[f32], is_even_odd: bool) {
        let Some(canvas) = self.canvases.get_mut(&id) else { return };
        let path = geometry(steps, points);
        let mut mask = canvas.clip.take();
        match (&mut mask, &path) {
            (Some(mask), Some(path)) => mask.intersect_path(path, rule(is_even_odd), true, Transform::identity()),
            _ => {
                mask = Mask::new(canvas.pixels.width(), canvas.pixels.height());
                if let (Some(mask), Some(path)) = (&mut mask, &path) { mask.fill_path(path, rule(is_even_odd), true, Transform::identity()) }
            }
        }
        canvas.clip = mask;
    }

    pub(crate) fn canvas_fill(&mut self, id: i32, style: &CanvasStyle, steps: &[u8], points: &[f32], is_even_odd: bool, kind: u8, at: &[f32; 6], stops: &[Stop], color: &Color) {
        let (Some(canvas), Some(path)) = (self.canvases.get_mut(&id), geometry(steps, points)) else { return };
        let mut paint = paint(style, kind, at, stops, color, matrix(style));
        canvas.composite(style, |pixels, clip, mode| {
            paint.blend_mode = mode;
            pixels.fill_path(&path, &paint, rule(is_even_odd), Transform::identity(), clip);
        });
    }

    pub(crate) fn canvas_stroke(
        &mut self, id: i32, style: &CanvasStyle, steps: &[u8], points: &[f32], stroke: &Stroke, dashes: &[f32], kind: u8, at: &[f32; 6], stops: &[Stop], color: &Color,
    ) {
        // The pen is round in user space: the path goes back there and is stroked under the matrix.
        let transform = matrix(style);
        let path = geometry(steps, points).and_then(|path| Path::transform(path, transform.invert()?));
        let (Some(canvas), Some(path)) = (self.canvases.get_mut(&id), path) else { return };
        let mut paint = paint(style, kind, at, stops, color, Transform::identity());
        let line = line(stroke, dashes);
        if line.width.is_nan() || line.width <= 0.0 { return }
        canvas.composite(style, |pixels, clip, mode| {
            paint.blend_mode = mode;
            pixels.stroke_path(&path, &paint, &line, transform, clip);
        });
    }

    pub(crate) fn canvas_clear(&mut self, id: i32, steps: &[u8], points: &[f32]) {
        let (Some(canvas), Some(path)) = (self.canvases.get_mut(&id), geometry(steps, points)) else { return };
        let paint = Paint { shader: Shader::SolidColor(tiny_skia::Color::BLACK), blend_mode: BlendMode::DestinationOut, anti_alias: true, ..Paint::default() };
        canvas.pixels.fill_path(&path, &paint, FillRule::Winding, Transform::identity(), canvas.clip.as_ref());
    }

    /// `place`: x, y, the factor of a narrowed text, and its alignment before that factor.
    pub(crate) fn canvas_text(
        &mut self, id: i32, style: &CanvasStyle, font: i32, text: &[u8], place: &[f32; 4], is_stroke: bool, stroke: &Stroke, dashes: &[f32], kind: u8, at: &[f32; 6], stops: &[Stop],
        color: &Color,
    ) {
        let Some(mut canvas) = self.canvases.remove(&id) else { return };
        let [x, y, factor, shift] = *place;
        let transform = matrix(style).pre_translate(x, y).pre_scale(factor, 1.0).pre_translate(shift, 0.0);
        let to_text = Transform::from_translate(x, y).pre_scale(factor, 1.0).pre_translate(shift, 0.0).invert();
        let mut paint = paint(style, kind, at, stops, color, to_text.unwrap_or_default());
        let line = line(stroke, dashes);
        if transform.is_finite() {
            canvas.composite(style, |pixels, clip, mode| {
                paint.blend_mode = mode;
                self.draw(font, text, transform, &paint, is_stroke.then_some(&line), pixels, clip);
            });
        }
        self.canvases.insert(id, canvas);
    }

    /// `from` and `to`: x, y, width and height in the source's px and in user space; a negative source width takes all.
    pub(crate) fn canvas_image(&mut self, id: i32, style: &CanvasStyle, image: i32, source: i32, from: &[f32; 4], to: &[f32; 4], is_smooth: bool) {
        let copy = if source != 0 { self.canvases.get(&source).map(|canvas| canvas.pixels.clone()) } else { self.images.get(&image).map(|image| (**image).clone()) };
        let (Some(copy), Some(canvas)) = (copy, self.canvases.get_mut(&id)) else { return };
        let [sx, sy, sw, sh] = if from[2] < 0.0 { [0.0, 0.0, copy.width() as f32, copy.height() as f32] } else { *from };
        let [dx, dy, dw, dh] = *to;
        let Some(target) = Rect::from_ltrb(dx.min(dx + dw), dy.min(dy + dh), dx.max(dx + dw), dy.max(dy + dh)).filter(|_| sw > 0.0 && sh > 0.0) else { return };
        let placed = Transform::from_translate(dx, dy).pre_scale(dw / sw, dh / sh).pre_translate(-sx, -sy);
        let quality = if is_smooth { FilterQuality::Bilinear } else { FilterQuality::Nearest };
        let shader = Pattern::new(copy.as_ref(), SpreadMode::Pad, quality, style.alpha.clamp(0.0, 1.0), placed);
        let mut paint = Paint { shader, anti_alias: true, ..Paint::default() };
        canvas.composite(style, |pixels, clip, mode| {
            paint.blend_mode = mode;
            pixels.fill_rect(target, &paint, matrix(style), clip);
        });
    }

    pub(crate) fn canvas_put(&mut self, id: i32, x: i32, y: i32, width: i32, height: i32, rgba: &[u8]) {
        let mut pixels = rgba.to_vec();
        premultiply(&mut pixels);
        let size = u32::try_from(width).ok().zip(u32::try_from(height).ok()).and_then(|(width, height)| IntSize::from_wh(width, height));
        let (Some(canvas), Some(picture)) = (self.canvases.get_mut(&id), size.and_then(|size| Pixmap::from_vec(pixels, size))) else { return };
        canvas.pixels.draw_pixmap(x, y, picture.as_ref(), &PixmapPaint { blend_mode: BlendMode::Source, ..PixmapPaint::default() }, Transform::identity(), None);
    }

    /// Straight RGBA of a region; what lies outside the canvas is transparent. Empty when there is no such canvas.
    pub(crate) fn canvas_read(&self, id: i32, x: i32, y: i32, width: i32, height: i32) -> Vec<u8> {
        let (Some(canvas), Ok(columns), Ok(rows)) = (self.canvases.get(&id), u32::try_from(width), u32::try_from(height)) else { return Vec::new() };
        if u64::from(columns) * u64::from(rows) > MAXIMUM_PIXELS { return Vec::new() }
        let mut rgba = vec![0; columns as usize * rows as usize * 4];
        for (index, pixel) in rgba.chunks_exact_mut(4).enumerate() {
            let at = |origin: i32, offset: usize| u32::try_from(i64::from(origin) + offset as i64).unwrap_or(u32::MAX);
            let Some(found) = canvas.pixels.pixel(at(x, index % columns as usize), at(y, index / columns as usize)) else { continue };
            let color = found.demultiply();
            pixel.copy_from_slice(&[color.red(), color.green(), color.blue(), color.alpha()]);
        }
        rgba
    }
}
