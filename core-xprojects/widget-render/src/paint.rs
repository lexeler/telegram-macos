use crate::{
    ffi::{Color, Shape, Stop, Stroke},
    fonts::Platform,
};
use std::sync::Arc;
use tiny_skia::{
    BlendMode, FillRule, FilterQuality, GradientStop, LineCap, LineJoin, LinearGradient, Mask, Paint, Path, PathBuilder, Pattern, Pixmap, PixmapPaint, Point, RadialGradient, Rect, Shader,
    SpreadMode, StrokeDash, SweepGradient, Transform,
};

/// The frame and the bitmaps of open groups, filters and clips together. Past it a group is drawn without its opacity or
/// filter, and what an unaffordable clip should cut is not drawn.
const MAXIMUM_BYTES: usize = 160 << 20;
/// Open groups; what goes deeper is not drawn.
const MAXIMUM_DEPTH: usize = 512;
const MAXIMUM_SIDE: u32 = 1 << 14;
/// As many as a frame may bring to the app.
const MAXIMUM_PIXELS: u64 = 1 << 23;

/// What closing a group or a filter gives back.
struct Layer {
    transform: Transform,
    /// The pixels under a group that has a bitmap of its own, and its opacity.
    below: Option<(Pixmap, f32)>,
    is_hidden: bool,
    clips: usize,
    refused_clips: usize,
}

/// Draws one display list into premultiplied RGBA.
pub struct Painter {
    pixels: Pixmap,
    transform: Transform,
    /// Without a mask nothing is cut.
    clips: Vec<Option<Arc<Mask>>>,
    layers: Vec<Layer>,
    is_hidden: bool,
    /// Clips there was no room for: nothing is drawn while one is open.
    refused_clips: usize,
}

pub(crate) fn new_painter(width: u32, height: u32, scale: f32, top: f32) -> Box<Painter> {
    let fits = width <= MAXIMUM_SIDE && height <= MAXIMUM_SIDE && u64::from(width) * u64::from(height) <= MAXIMUM_PIXELS;
    let pixels = Pixmap::new(width, height).filter(|_| fits).unwrap_or_else(|| Pixmap::new(1, 1).expect("a pixel"));
    // `top`: the first row of the document that is seen, in device px.
    let base = Transform::from_row(scale, 0.0, 0.0, scale, 0.0, -top);
    Box::new(Painter { pixels, transform: base, clips: Vec::new(), layers: Vec::new(), is_hidden: !fits, refused_clips: 0 })
}

fn color(color: &Color) -> tiny_skia::Color {
    tiny_skia::Color::from_rgba8(color.r, color.g, color.b, color.a)
}

pub(crate) fn solid(value: &Color) -> Paint<'static> {
    Paint { shader: Shader::SolidColor(color(value)), anti_alias: true, ..Paint::default() }
}

fn stops(list: &[Stop]) -> Vec<GradientStop> {
    let mut last = 0.0;
    list.iter()
        .map(|stop| {
            last = f32::max(last, stop.offset.clamp(0.0, 1.0));
            GradientStop::new(last, color(&stop.color))
        })
        .collect()
}

fn rect(x: f32, y: f32, w: f32, h: f32) -> Option<Rect> {
    Rect::from_xywh(x, y, w, h).filter(|rect| rect.width() > 0.0 && rect.height() > 0.0)
}

/// A rectangle with CSS corners: when two of them exceed a side, all shrink by the same factor.
pub(crate) fn rounded(shape: &Shape) -> Option<Path> {
    let bounds = rect(shape.x, shape.y, shape.w, shape.h)?;
    let r = shape.radii.map(|radius| if radius.is_finite() { radius.max(0.0) } else { 0.0 });
    if r.iter().all(|radius| *radius == 0.0) { return Some(PathBuilder::from_rect(bounds)) }
    let factor = [(shape.w, r[0] + r[2]), (shape.w, r[6] + r[4]), (shape.h, r[1] + r[7]), (shape.h, r[3] + r[5])]
        .into_iter()
        .filter(|(side, sum)| sum > side)
        .fold(1.0, |factor: f32, (side, sum)| factor.min(side / sum));
    let [tlx, tly, trx, top_right, brx, bry, blx, bly] = r.map(|radius| radius * factor);
    let (x0, y0, x1, y1) = (bounds.left(), bounds.top(), bounds.right(), bounds.bottom());
    let mut path = PathBuilder::new();
    let corner = |path: &mut PathBuilder, from: (f32, f32), at: (f32, f32), to: (f32, f32)| {
        const K: f32 = 0.552_284_8;
        path.cubic_to(from.0 + (at.0 - from.0) * K, from.1 + (at.1 - from.1) * K, to.0 + (at.0 - to.0) * K, to.1 + (at.1 - to.1) * K, to.0, to.1);
    };
    path.move_to(x0 + tlx, y0);
    path.line_to(x1 - trx, y0);
    corner(&mut path, (x1 - trx, y0), (x1, y0), (x1, y0 + top_right));
    path.line_to(x1, y1 - bry);
    corner(&mut path, (x1, y1 - bry), (x1, y1), (x1 - brx, y1));
    path.line_to(x0 + blx, y1);
    corner(&mut path, (x0 + blx, y1), (x0, y1), (x0, y1 - bly));
    path.line_to(x0, y0 + tly);
    corner(&mut path, (x0, y0 + tly), (x0, y0), (x0 + tlx, y0));
    path.close();
    path.finish()
}

/// The renderer's path: a byte for each step (0 move, 1 line, 2 quad, 3 cubic, 4 close) and its points.
pub(crate) fn geometry(steps: &[u8], points: &[f32]) -> Option<Path> {
    let mut path = PathBuilder::new();
    let mut rest = points;
    let mut is_open = false;
    for step in steps {
        let count = match step { 0 | 1 => 2, 2 => 4, 3 => 6, _ => 0 };
        let Some((p, after)) = rest.split_at_checked(count) else { break };
        rest = after;
        match step {
            0 => path.move_to(p[0], p[1]),
            1 if is_open => path.line_to(p[0], p[1]),
            2 if is_open => path.quad_to(p[0], p[1], p[2], p[3]),
            3 if is_open => path.cubic_to(p[0], p[1], p[2], p[3], p[4], p[5]),
            4 if is_open => path.close(),
            _ => {}
        }
        is_open = *step != 4 && (is_open || *step == 0);
    }
    path.finish()
}

pub(crate) fn line(stroke: &Stroke, dashes: &[f32]) -> tiny_skia::Stroke {
    let has_dashes = dashes.iter().any(|dash| *dash > 0.0) && dashes.iter().all(|dash| dash.is_finite());
    let pattern = |dashes: &[f32]| dashes.repeat(1 + dashes.len() % 2).iter().map(|dash| dash.max(1e-3)).collect::<Vec<_>>();
    tiny_skia::Stroke {
        width: stroke.width,
        miter_limit: stroke.miter_limit,
        line_cap: match stroke.cap { 1 => LineCap::Round, 2 => LineCap::Square, _ => LineCap::Butt },
        line_join: match stroke.join { 1 => LineJoin::Round, 2 => LineJoin::Bevel, _ => LineJoin::Miter },
        dash: if has_dashes { StrokeDash::new(pattern(dashes), stroke.dash_offset) } else { None },
    }
}

/// 1 linear (x0, y0, x1, y1); 2 radial, from the circle (x0, y0, r0) to (x1, y1, r1); 3 conic, from an angle in degrees
/// clockwise from three o'clock around (x, y).
pub(crate) fn gradient(kind: u8, at: &[f32], list: &[Stop], transform: Transform) -> Option<Shader<'static>> {
    let last = color(&list.last()?.color);
    let point = |index: usize| Point::from_xy(at[index], at[index + 1]);
    let stops = stops(list);
    match kind {
        1 if at.len() >= 4 => LinearGradient::new(point(0), point(2), stops, SpreadMode::Pad, transform),
        2 if at.len() >= 6 => RadialGradient::new(point(0), at[2].max(0.0), point(3), at[5].max(0.0), stops, SpreadMode::Pad, transform),
        3 if at.len() >= 3 => SweepGradient::new(point(1), 0.0, 360.0, stops, SpreadMode::Pad, transform.pre_rotate_at(at[0], at[1], at[2])),
        _ => None,
    }
    // A gradient without extent is its last colour.
    .or(Some(Shader::SolidColor(last)))
}

impl Painter {
    pub fn data(&self) -> &[u8] { self.pixels.data() }

    fn is_drawing(&self) -> bool { !self.is_hidden && self.refused_clips == 0 }

    /// Whether `count` more bytes fit beside the bitmaps that are open now.
    fn has_room(&self, count: usize) -> bool {
        let bitmaps = 1 + self.layers.iter().filter(|layer| layer.below.is_some()).count();
        let mut masks: Vec<_> = self.clips.iter().flatten().map(Arc::as_ptr).collect();
        masks.dedup();
        bitmaps * self.pixels.data().len() + masks.len() * self.pixels.data().len() / 4 + count <= MAXIMUM_BYTES
    }

    fn clip(&self) -> Option<&Mask> { self.clips.last().and_then(Option::as_deref) }

    fn fill(&mut self, path: &Path, paint: &Paint, rule: FillRule) {
        if !self.is_drawing() { return }
        self.pixels.fill_path(path, paint, rule, self.transform, self.clips.last().and_then(Option::as_deref));
    }

    fn stroke(&mut self, path: &Path, paint: &Paint, stroke: &tiny_skia::Stroke) {
        if !self.is_drawing() || stroke.width <= 0.0 { return }
        self.pixels.stroke_path(path, paint, stroke, self.transform, self.clips.last().and_then(Option::as_deref));
    }

    /// Draws with the background layer's own clip, when it has one.
    fn clipped(&mut self, shape: &Shape, draw: impl FnOnce(&mut Self)) {
        if !self.is_drawing() { return }
        if !shape.has_clip { return draw(self) }
        let Some(clip) = rect(shape.clip[0], shape.clip[1], shape.clip[2], shape.clip[3]) else { return };
        if !self.intersect(Some(PathBuilder::from_rect(clip)), FillRule::Winding) { return }
        draw(self);
        self.clips.pop();
    }

    /// Pushes the current clip cut to `path`; nothing is left of it without a path. False when there is no room for it.
    fn intersect(&mut self, path: Option<Path>, rule: FillRule) -> bool {
        let (width, height) = (self.pixels.width(), self.pixels.height());
        // A box around the whole frame cuts nothing: the clip stays the one before.
        let whole = path.as_ref().filter(|path| path.len() == 5 && self.transform.is_scale_translate() && **path == PathBuilder::from_rect(path.bounds()));
        if whole.and_then(|path| path.bounds().transform(self.transform)).is_some_and(|b| b.left() <= 0.0 && b.top() <= 0.0 && b.right() >= width as f32 && b.bottom() >= height as f32) {
            self.clips.push(self.clips.last().cloned().flatten());
            return true;
        }
        if !self.has_room(self.pixels.data().len() / 4) { return false }
        let Some(mut mask) = Mask::new(width, height) else { return false };
        if let Some(path) = &path {
            mask.fill_path(path, rule, true, self.transform);
            if let Some(before) = self.clip() { multiply(&mut mask, before) }
        }
        self.clips.push(Some(Arc::new(mask)));
        true
    }

    pub(crate) fn fill_rect(&mut self, shape: &Shape, color: &Color) {
        self.clipped(shape, |painter| if let Some(path) = rounded(shape) { painter.fill(&path, &solid(color), FillRule::Winding) });
    }

    pub(crate) fn stroke_rect(&mut self, shape: &Shape, color: &Color, width: f32) {
        self.clipped(shape, |painter| if let Some(path) = rounded(shape) { painter.stroke(&path, &solid(color), &tiny_skia::Stroke { width, ..Default::default() }) });
    }

    pub(crate) fn ellipse(&mut self, shape: &Shape, color: &Color, width: f32) {
        let Some(path) = rect(shape.x, shape.y, shape.w, shape.h).and_then(PathBuilder::from_oval) else { return };
        if width > 0.0 { self.stroke(&path, &solid(color), &tiny_skia::Stroke { width, ..Default::default() }) } else { self.fill(&path, &solid(color), FillRule::Winding) }
    }

    pub(crate) fn gradient_rect(&mut self, shape: &Shape, kind: u8, at: &[f32], stops: &[Stop]) {
        let Some(path) = rounded(shape) else { return };
        // The renderer gives a radial gradient's two radii: the circle is squeezed into its ellipse.
        let shader = match (kind, at) {
            (2, [x, y, rx, ry]) if *rx > 0.0 && *ry > 0.0 => gradient(2, &[0.0, 0.0, 0.0, 0.0, 0.0, 1.0], stops, Transform::from_row(*rx, 0.0, 0.0, *ry, *x, *y)),
            (3, [x, y, angle, ..]) => gradient(3, &[*angle - 90.0, *x, *y], stops, Transform::identity()),
            (1, _) => gradient(1, at, stops, Transform::identity()),
            _ => stops.last().map(|stop| Shader::SolidColor(color(&stop.color))),
        };
        let Some(shader) = shader else { return };
        self.clipped(shape, |painter| painter.fill(&path, &Paint { shader, anti_alias: true, ..Paint::default() }, FillRule::Winding));
    }

    pub(crate) fn fill_path(&mut self, steps: &[u8], points: &[f32], is_even_odd: bool, color: &Color, kind: u8, at: &[f32], stops: &[Stop]) {
        let Some(path) = geometry(steps, points) else { return };
        let paint = Paint { shader: gradient(kind, at, stops, Transform::identity()).filter(|_| kind > 0).unwrap_or(solid(color).shader), anti_alias: true, ..Paint::default() };
        self.fill(&path, &paint, if is_even_odd { FillRule::EvenOdd } else { FillRule::Winding });
    }

    pub(crate) fn stroke_path(&mut self, steps: &[u8], points: &[f32], stroke: &Stroke, dashes: &[f32], color: &Color, kind: u8, at: &[f32], stops: &[Stop]) {
        let Some(path) = geometry(steps, points) else { return };
        let paint = Paint { shader: gradient(kind, at, stops, Transform::identity()).filter(|_| kind > 0).unwrap_or(solid(color).shader), anti_alias: true, ..Paint::default() };
        self.stroke(&path, &paint, &line(stroke, dashes));
    }

    pub(crate) fn text(&mut self, platform: &mut Platform, font: i32, text: &[u8], x: f32, y: f32, color: &Color) {
        if !self.is_drawing() { return }
        platform.draw(font, text, self.transform.pre_translate(x, y), &solid(color), None, &mut self.pixels, self.clips.last().and_then(Option::as_deref));
    }

    pub(crate) fn clip_push(&mut self, shape: &Shape, steps: &[u8], points: &[f32], is_even_odd: bool) {
        let path = if steps.is_empty() { rounded(shape) } else { geometry(steps, points) };
        if self.refused_clips > 0 || !self.intersect(path, if is_even_odd { FillRule::EvenOdd } else { FillRule::Winding }) { self.refused_clips += 1 }
    }

    pub(crate) fn clip_pop(&mut self) {
        if self.refused_clips > self.layers.last().map_or(0, |layer| layer.refused_clips) { return self.refused_clips -= 1 }
        if self.clips.len() > self.layers.last().map_or(0, |layer| layer.clips) { self.clips.pop(); }
    }

    pub(crate) fn group_push(&mut self, matrix: &[f32; 6], opacity: f32, is_hidden: bool) {
        let [a, b, c, d, x, y] = *matrix;
        let below = if opacity < 1.0 && self.is_drawing() && self.has_room(self.pixels.data().len()) { Pixmap::new(self.pixels.width(), self.pixels.height()) } else { None };
        let below = below.map(|empty| (std::mem::replace(&mut self.pixels, empty), opacity.clamp(0.0, 1.0)));
        self.layers.push(Layer { transform: self.transform, below, is_hidden: self.is_hidden, clips: self.clips.len(), refused_clips: self.refused_clips });
        self.transform = self.transform.pre_concat(Transform::from_row(a, b, c, d, x, y));
        self.is_hidden |= is_hidden || opacity <= 0.0 || !self.transform.is_finite() || self.layers.len() > MAXIMUM_DEPTH;
    }

    pub(crate) fn group_pop(&mut self) {
        let Some(layer) = self.layers.pop() else { return };
        self.clips.truncate(layer.clips);
        (self.transform, self.is_hidden, self.refused_clips) = (layer.transform, layer.is_hidden, layer.refused_clips);
        if let Some((below, opacity)) = layer.below {
            let above = std::mem::replace(&mut self.pixels, below);
            self.pixels.draw_pixmap(0, 0, above.as_ref(), &PixmapPaint { opacity, ..PixmapPaint::default() }, Transform::identity(), None);
        }
    }

    pub(crate) fn image(&mut self, platform: &Platform, image: i32, canvas: i32, shape: &Shape) {
        let source = if canvas != 0 { platform.canvases.get(&canvas).map(|canvas| canvas.pixels()) } else { platform.images.get(&image).map(|image| (**image).as_ref()) };
        let (Some(source), Some(path)) = (source, rounded(shape)) else { return };
        let placed = Transform::from_row(shape.w / source.width() as f32, 0.0, 0.0, shape.h / source.height() as f32, shape.x, shape.y);
        let shader = Pattern::new(source, SpreadMode::Pad, FilterQuality::Bilinear, 1.0, placed);
        self.clipped(shape, |painter| painter.fill(&path, &Paint { shader, anti_alias: true, ..Paint::default() }, FillRule::Winding));
    }

    /// Opens a bitmap for what a filter goes over: `with_backdrop` with what is painted so far, else empty.
    pub(crate) fn filter_push(&mut self, with_backdrop: bool) {
        self.group_push(&[1.0, 0.0, 0.0, 1.0, 0.0, 0.0], 1.0, false);
        if !self.is_drawing() || !self.has_room(self.pixels.data().len()) { return }
        let above = if with_backdrop { Some(self.pixels.clone()) } else { Pixmap::new(self.pixels.width(), self.pixels.height()) };
        if let (Some(above), Some(layer)) = (above, self.layers.last_mut()) { layer.below = Some((std::mem::replace(&mut self.pixels, above), 1.0)) }
        // The clip around a filter cuts its result, not what goes into it.
        self.clips.push(None);
    }

    /// The pixels of the filter that closes next; nothing when it got no bitmap.
    pub(crate) fn filter_pixels(&mut self) -> &mut [u8] {
        if self.layers.last().is_some_and(|layer| layer.below.is_some()) { self.pixels.data_mut() } else { &mut [] }
    }

    /// Closes a filter: its result is seen inside `shape`, over what was there, or in its place for a backdrop.
    pub(crate) fn filter_pop(&mut self, shape: &Shape, is_backdrop: bool) {
        let Some(layer) = self.layers.pop() else { return };
        self.clips.truncate(layer.clips);
        (self.transform, self.is_hidden, self.refused_clips) = (layer.transform, layer.is_hidden, layer.refused_clips);
        let Some((below, _)) = layer.below else { return };
        let above = std::mem::replace(&mut self.pixels, below);
        // Without room for the shape a filter's result is cut by the clip around it alone; a backdrop stays as it was.
        if !self.intersect(rounded(shape), FillRule::Winding) {
            if is_backdrop { return }
            self.clips.push(self.clips.last().cloned().flatten());
        }
        let how = PixmapPaint { blend_mode: if is_backdrop { BlendMode::Source } else { BlendMode::SourceOver }, ..PixmapPaint::default() };
        self.pixels.draw_pixmap(0, 0, above.as_ref(), &how, Transform::identity(), self.clips.last().and_then(Option::as_deref));
        self.clips.pop();
    }

    pub fn width(&self) -> u32 { self.pixels.width() }
    pub fn height(&self) -> u32 { self.pixels.height() }

    /// The factor from CSS px to device px, for blurs and filters.
    pub(crate) fn scale(&self) -> f32 {
        let (x, y) = self.transform.get_scale();
        ((x + y) / 2.0).clamp(0.0, 64.0)
    }

    pub(crate) fn shadow(&mut self, shape: &Shape, color: &Color, at: &[f32; 4], is_inset: bool) {
        let [dx, dy, blur, spread] = *at;
        let (Some(border), false) = (rounded(shape), !self.is_drawing() || !at.iter().all(|value| value.is_finite())) else { return };
        let grown = if is_inset { -spread } else { spread };
        let cast = rounded(&Shape {
            x: shape.x + dx - grown,
            y: shape.y + dy - grown,
            w: shape.w + grown * 2.0,
            h: shape.h + grown * 2.0,
            // A sharp corner stays sharp.
            radii: shape.radii.map(|radius| if radius > 0.0 { (radius + grown).max(0.0) } else { 0.0 }),
            ..*shape
        });
        let (width, height) = (self.pixels.width(), self.pixels.height());
        let (Some(mut mask), Some(mut inside)) = (Mask::new(width, height), Mask::new(width, height)) else { return };
        if let Some(cast) = &cast { mask.fill_path(cast, FillRule::Winding, true, self.transform) }
        if is_inset { mask.invert() }
        blur_mask(&mut mask, blur / 2.0 * self.scale());
        inside.fill_path(&border, FillRule::Winding, true, self.transform);
        // An outer shadow is not drawn under its box, an inset one only inside it.
        if !is_inset { inside.invert() }
        multiply(&mut mask, &inside);
        if let Some(clip) = self.clips.last().and_then(Option::as_deref) { multiply(&mut mask, clip) }
        let Some(all) = rect(0.0, 0.0, width as f32, height as f32) else { return };
        self.pixels.fill_rect(all, &solid(color), Transform::identity(), Some(&mask));
    }
}

pub(crate) fn multiply(mask: &mut Mask, by: &Mask) {
    for (value, factor) in mask.data_mut().iter_mut().zip(by.data()) {
        *value = ((u16::from(*value) * u16::from(*factor) + 127) / 255) as u8;
    }
}

/// A Gaussian of `sigma` px as three box blurs; past an edge the edge goes on.
pub(crate) fn blur_mask(mask: &mut Mask, sigma: f32) {
    if sigma.is_nan() || sigma < 0.5 { return }
    let (width, height) = (mask.width() as usize, mask.height() as usize);
    let ideal = (12.0 * sigma * sigma / 3.0 + 1.0).sqrt();
    let radius = ((ideal - 1.0) / 2.0).round().min(width.max(height) as f32).max(1.0) as usize;
    let mut line = vec![0; width.max(height)];
    let mut run = |data: &mut [u8], start: usize, count: usize, step: usize| {
        for (index, value) in line[..count].iter_mut().enumerate() { *value = u32::from(data[start + index * step]) }
        let at = |index: isize| line[index.clamp(0, count as isize - 1) as usize];
        let (radius, span) = (radius as isize, radius as u32 * 2 + 1);
        let mut sum: u32 = (-radius..=radius).map(at).sum();
        for index in 0..count {
            data[start + index * step] = ((sum + span / 2) / span) as u8;
            sum = sum + at(index as isize + radius + 1) - at(index as isize - radius);
        }
    };
    for _ in 0..3 {
        for y in 0..height { run(mask.data_mut(), y * width, width, 1) }
        for x in 0..width { run(mask.data_mut(), x, height, width) }
    }
}
