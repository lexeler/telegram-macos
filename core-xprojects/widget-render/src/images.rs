use crate::fonts::Platform;
use image::{ImageReader, Limits};
use std::{io::Cursor, sync::Arc};
use tiny_skia::{IntSize, Pixmap};

const MAXIMUM_SIDE: u32 = 4096;
/// The decoded pictures of one widget together.
const MAXIMUM_BYTES: usize = 24 << 20;
const MAXIMUM_IMAGES: usize = 1024;

impl Platform {
    /// Decodes a `data:` picture and keeps it for the painter. False for anything else and past the bounds.
    pub(crate) fn load_image(&mut self, id: i32, url: &[u8], width: &mut f32, height: &mut f32) -> bool {
        self.images.remove(&id);
        let kept: usize = self.images.values().map(|image| image.data().len()).sum();
        let Some(room) = MAXIMUM_BYTES.checked_sub(kept).filter(|_| self.images.len() < MAXIMUM_IMAGES) else { return false };
        let Some(image) = std::str::from_utf8(url).ok().and_then(|url| decode(url, room)) else { return false };
        (*width, *height) = (image.width() as f32, image.height() as f32);
        self.images.insert(id, Arc::new(image));
        true
    }
}

fn decode(url: &str, room: usize) -> Option<Pixmap> {
    let (data, _) = data_url::DataUrl::process(url).ok()?.decode_to_vec().ok()?;
    let mut limits = Limits::default();
    (limits.max_image_width, limits.max_image_height, limits.max_alloc) = (Some(MAXIMUM_SIDE), Some(MAXIMUM_SIDE), Some(MAXIMUM_BYTES as u64 * 2));
    let mut reader = ImageReader::new(Cursor::new(&data)).with_guessed_format().ok()?;
    reader.limits(limits.clone());
    let (width, height) = reader.into_dimensions().ok()?;
    if width > MAXIMUM_SIDE || height > MAXIMUM_SIDE || width as usize * height as usize * 4 > room { return None }
    let mut reader = ImageReader::new(Cursor::new(&data)).with_guessed_format().ok()?;
    reader.limits(limits);
    let mut pixels = reader.decode().ok()?.into_rgba8().into_raw();
    premultiply(&mut pixels);
    Pixmap::from_vec(pixels, IntSize::from_wh(width, height)?)
}

pub(crate) fn premultiply(pixels: &mut [u8]) {
    for pixel in pixels.chunks_exact_mut(4) {
        let alpha = u16::from(pixel[3]);
        for value in &mut pixel[..3] { *value = ((u16::from(*value) * alpha + 127) / 255) as u8 }
    }
}
