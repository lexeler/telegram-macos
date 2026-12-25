use std::sync::Once;
use widget_render::{Host, Painter, Platform, new_host, prepare};

pub fn host(scale: f64) -> cxx::UniquePtr<Host> {
    static FONTS: Once = Once::new();
    FONTS.call_once(|| assert!(prepare(&["/usr/share/fonts"], "en-US") > 0, "these tests need the DejaVu fonts"));
    new_host(Box::<Platform>::default(), 300.0, scale, false)
}

/// The operations that open a page and give it `style`.
pub fn page(style: &str) -> Vec<String> {
    vec![
        r#"{"op":"el","id":2,"tag":"html","adopt":"html","attrs":[]}"#.to_owned(),
        r#"{"op":"el","id":3,"tag":"head","adopt":"head","attrs":[]}"#.to_owned(),
        r#"{"op":"el","id":4,"tag":"body","adopt":"body","attrs":[["style","margin:0"]]}"#.to_owned(),
        r#"{"op":"el","id":5,"tag":"style","attrs":[]}"#.to_owned(),
        format!(r#"{{"op":"css","id":5,"text":{}}}"#, serde_json::json!(style)),
        r#"{"op":"ins","parent":3,"id":5,"before":null}"#.to_owned(),
    ]
}

/// The operations that put an element with attributes and a text into `parent`; the text's id is one more.
pub fn element(id: usize, parent: usize, tag: &str, attributes: &[(&str, &str)], text: &str) -> Vec<String> {
    let mut ops = vec![format!(r#"{{"op":"el","id":{id},"tag":"{tag}","attrs":{}}}"#, serde_json::json!(attributes))];
    if !text.is_empty() {
        ops.push(format!(r#"{{"op":"text","id":{},"data":{}}}"#, id + 1, serde_json::json!(text)));
        ops.push(format!(r#"{{"op":"ins","parent":{id},"id":{},"before":null}}"#, id + 1));
    }
    ops.push(format!(r#"{{"op":"ins","parent":{parent},"id":{id},"before":null}}"#));
    ops
}

pub fn send(host: &mut cxx::UniquePtr<Host>, ops: &[String]) -> serde_json::Value {
    serde_json::from_str(&host.pin_mut().receive(format!(r#"{{"type":"ops","ops":[{}]}}"#, ops.join(",")).as_bytes()).unwrap()).unwrap()
}

#[allow(dead_code)]
pub struct Picture {
    pub width: usize,
    pub height: usize,
    pub data: Vec<u8>,
}

#[allow(dead_code)]
impl Picture {
    pub fn of(host: &mut cxx::UniquePtr<Host>, scale: f64) -> Picture {
        let height = (f64::from(host.height()) * scale).round().max(1.0) as u32;
        let painter: Box<Painter> = host.pin_mut().paint(0, height).unwrap();
        let picture = Picture { width: painter.width() as usize, height: painter.height() as usize, data: painter.data().to_vec() };
        if let (Ok(folder), Some(name)) = (std::env::var("WIDGET_PICTURES"), std::thread::current().name()) {
            tiny_skia::PixmapRef::from_bytes(&picture.data, picture.width as u32, picture.height as u32).unwrap().save_png(format!("{folder}/{name}.png")).unwrap();
        }
        picture
    }

    pub fn at(&self, x: usize, y: usize) -> [u8; 4] {
        let start = (y * self.width + x) * 4;
        self.data[start..start + 4].try_into().unwrap()
    }
}
