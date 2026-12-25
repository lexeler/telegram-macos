use std::sync::Once;
use widget_render::{Host, Platform, new_host, prepare};

fn host() -> cxx::UniquePtr<Host> {
    static FONTS: Once = Once::new();
    FONTS.call_once(|| assert!(prepare(&["/usr/share/fonts"], "en-US") > 0, "these tests need the DejaVu fonts"));
    new_host(Box::<Platform>::default(), 300.0, 2.0, false)
}

/// The page of `elements`, each an `inline-block` element with its style and text, and the width the renderer gives them.
fn widths(host: &mut cxx::UniquePtr<Host>, elements: &[(&str, &str)]) -> Vec<f64> {
    let mut ops = vec![
        r#"{"op":"el","id":2,"tag":"html","adopt":"html","attrs":[]}"#.to_owned(),
        r#"{"op":"el","id":3,"tag":"head","adopt":"head","attrs":[]}"#.to_owned(),
        r#"{"op":"el","id":4,"tag":"body","adopt":"body","attrs":[["style","margin:0"]]}"#.to_owned(),
    ];
    for (index, (style, text)) in elements.iter().enumerate() {
        let id = 10 + index * 2;
        ops.push(format!(r#"{{"op":"el","id":{id},"tag":"span","attrs":[["style",{}]]}}"#, serde_json::json!(format!("display:inline-block;white-space:pre;{style}"))));
        ops.push(format!(r#"{{"op":"text","id":{},"data":{}}}"#, id + 1, serde_json::json!(text)));
        ops.push(format!(r#"{{"op":"ins","parent":4,"id":{id},"before":null}}"#));
        ops.push(format!(r#"{{"op":"ins","parent":{id},"id":{},"before":null}}"#, id + 1));
    }
    host.pin_mut().receive(format!(r#"{{"type":"ops","ops":[{}]}}"#, ops.join(",")).as_bytes()).unwrap();
    (0..elements.len())
        .map(|index| {
            let query = format!(r#"{{"type":"query","qid":1,"query":{{"q":"rect","id":{}}}}}"#, 10 + index * 2);
            let answer: serde_json::Value = serde_json::from_str(&host.pin_mut().receive(query.as_bytes()).unwrap()).unwrap();
            answer[0]["result"]["width"].as_f64().or(answer[0]["result"]["w"].as_f64()).unwrap_or_else(|| panic!("no width in {answer}"))
        })
        .collect()
}

#[test]
fn text_takes_the_width_of_its_glyphs() {
    let found = widths(&mut host(), &[("font-size:20px", "iiii"), ("font-size:20px", "WWWW"), ("font-size:40px", "WWWW"), ("font-size:20px;font-weight:700", "iiii")]);
    assert!(found[0] > 0.0 && found[1] > found[0] * 2.0, "{found:?}");
    assert!((found[2] - found[1] * 2.0).abs() < 0.1, "{found:?}");
    assert!(found[3] > found[0], "bold is wider: {found:?}");
}

#[test]
fn the_generic_families_pick_their_fonts() {
    let mono = "font:20px monospace";
    let found = widths(&mut host(), &[(mono, "iiii"), (mono, "WWWW"), ("font:20px sans-serif", "iiii"), ("font:20px 'No Such Font', monospace", "iiii")]);
    assert_eq!(found[0], found[1]);
    assert_ne!(found[0], found[2]);
    assert_eq!(found[0], found[3]);
}

#[test]
fn joined_letters_are_shaped_together() {
    let alone = ["\u{633}", "\u{644}", "\u{627}", "\u{645}"].map(|letter| ("font-size:40px", letter));
    let found = widths(&mut host(), &[&[("font-size:40px", "\u{633}\u{644}\u{627}\u{645}")][..], &alone].concat());
    assert!(found[0] > 0.0 && found[0] < found[1..].iter().sum::<f64>(), "{found:?}");
}

#[test]
fn a_message_out_of_bounds_never_reaches_the_renderer() {
    let mut host = host();
    let deep = format!(r#"{{"type":{}{}}}"#, "[".repeat(40), "]".repeat(40));
    let many = format!(r#"{{"type":"ops","ops":[{}0]}}"#, "0,".repeat(1 << 21));
    for message in ["", "[]", "7", "{", "{}x", r#"{"type":"query","qid":1e300}"#, r#"{"type":"anim","anims":[{"aid":4294967306}]}"#, r#"{"now":1e16}"#, &deep, &many] {
        assert!(host.pin_mut().receive(message.as_bytes()).is_err(), "{}", &message[..message.len().min(60)]);
    }
    assert!(host.pin_mut().receive(br#"{"type":"anim","now":1766636400000,"anims":[]}"#).is_ok());
}
