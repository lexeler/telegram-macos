mod support;

use support::{Picture, element, host, page, send};

const RED: [u8; 4] = [255, 0, 0, 255];
const GREEN: [u8; 4] = [0, 128, 0, 255];
const BLUE: [u8; 4] = [0, 0, 255, 255];
const NONE: [u8; 4] = [0; 4];

fn draw(scale: f64, style: &str, elements: &[(&str, &str)]) -> Picture {
    let mut host = host(scale);
    let mut ops = page(style);
    for (index, (class, text)) in elements.iter().enumerate() { ops.extend(element(10 + index * 2, 4, "div", &[("class", class)], text)) }
    send(&mut host, &ops);
    Picture::of(&mut host, scale)
}

#[test]
fn boxes_borders_and_corners() {
    let picture = draw(2.0, ".a { width: 100px; height: 50px; background: red; border-radius: 25px } .b { width: 80px; height: 40px; border: 10px solid green }", &[("a", ""), ("b", "")]);
    assert_eq!((picture.width, picture.height), (600, 220));
    assert_eq!([picture.at(1, 1), picture.at(100, 50), picture.at(201, 50)], [NONE, RED, NONE]);
    assert_eq!([picture.at(10, 110), picture.at(100, 160)], [GREEN, NONE]);
}

#[test]
fn text_is_drawn_in_its_colour() {
    let picture = draw(1.0, "div { font: 40px sans-serif; line-height: 50px; color: blue }", &[("", "HHH")]);
    let inked = |from: usize, to: usize| (0..50).flat_map(|y| (from..to).map(move |x| (x, y))).filter(|(x, y)| picture.at(*x, *y) == BLUE).count();
    assert!(inked(0, 100) > 300, "{}", inked(0, 100));
    assert_eq!(inked(150, 300), 0);
}

#[test]
fn gradients_run_between_their_colours() {
    let picture = draw(
        1.0,
        "div { width: 200px; height: 100px } .l { background: linear-gradient(90deg, red, blue) } .r { background: radial-gradient(circle, red, blue 40px) } .c { background: conic-gradient(red 50%, blue 50%) }",
        &[("l", ""), ("r", ""), ("c", "")],
    );
    let [left, right] = [picture.at(1, 50), picture.at(198, 50)];
    assert!(left[0] > 250 && left[2] < 5 && right[0] < 5 && right[2] > 250, "{left:?} {right:?}");
    assert!(picture.at(100, 150)[0] > 245 && picture.at(10, 150) == BLUE);
    assert_eq!([picture.at(150, 250), picture.at(50, 250)], [RED, BLUE]);
}

#[test]
fn groups_clips_and_shadows() {
    let picture = draw(
        1.0,
        "div { width: 100px; height: 100px; margin: 50px } .o { background: red; opacity: .5 } .t { background: red; transform: translate(50px, 0) } .s { background: blue; box-shadow: 20px 20px 0 green } .k { background: red; clip-path: circle(50px) }",
        &[("o", ""), ("t", ""), ("s", ""), ("k", "")],
    );
    let half = picture.at(100, 100);
    assert!((127..=128).contains(&half[0]) && (127..=128).contains(&half[3]), "{half:?}");
    assert_eq!([picture.at(60, 250), picture.at(190, 250)], [NONE, RED]);
    assert_eq!([picture.at(100, 400), picture.at(160, 460), picture.at(160, 355)], [BLUE, GREEN, NONE]);
    assert_eq!([picture.at(100, 550), picture.at(53, 503)], [RED, NONE]);
}

#[test]
fn filters_change_what_is_under_them() {
    let picture = draw(
        1.0,
        "div { width: 100px; height: 100px } .i { background: red; filter: invert(1) } .b { background: blue; filter: blur(10px); margin: 50px } .d { background: red } .g { margin-top: -100px; backdrop-filter: invert(1) }",
        &[("i", ""), ("b", ""), ("d", ""), ("g", "")],
    );
    assert_eq!(picture.at(50, 50), [0, 255, 255, 255]);
    let edge = picture.at(50, 200);
    assert!((100..160).contains(&edge[3]), "a blurred edge is half there: {edge:?}");
    assert_eq!(picture.at(50, picture.height - 50), [0, 255, 255, 255]);
}

/// Two pixels, red and half-transparent blue, as a PNG.
fn png() -> Vec<u8> {
    let mut pixmap = tiny_skia::Pixmap::new(2, 1).unwrap();
    pixmap.pixels_mut()[0] = tiny_skia::ColorU8::from_rgba(255, 0, 0, 255).premultiply();
    pixmap.pixels_mut()[1] = tiny_skia::ColorU8::from_rgba(0, 0, 255, 128).premultiply();
    pixmap.encode_png().unwrap()
}

fn picture_of(source: &str) -> Picture {
    let mut host = host(1.0);
    let mut ops = page("img { display: block; width: 100px; height: 50px }");
    ops.extend(element(10, 4, "img", &[("src", source)], ""));
    send(&mut host, &ops);
    Picture::of(&mut host, 1.0)
}

fn url(data: &[u8]) -> String {
    let escaped: String = data.iter().map(|byte| format!("%{byte:02X}")).collect();
    format!("data:image/png,{escaped}")
}

#[test]
fn pictures_come_from_the_message_alone() {
    let picture = picture_of(&url(&png()));
    assert_eq!(picture.at(5, 25), RED);
    assert_eq!(picture.at(95, 25)[3], 128);
    for source in ["https://example.com/a.png", "file:///etc/hostname", "/usr/share/pixmaps/a.png"] {
        assert!(picture_of(source).data.iter().all(|value| *value == 0), "{source}");
    }
}

#[test]
fn a_damaged_picture_is_no_picture() {
    let whole = png();
    for cut in 0..whole.len() {
        picture_of(&url(&whole[..cut]));
        let mut changed = whole.clone();
        changed[cut] ^= 0xFF;
        picture_of(&url(&changed));
    }
    // A header that claims 65535 x 65535 px.
    let mut huge = whole.clone();
    huge[16..24].copy_from_slice(&[0, 0, 255, 255, 0, 0, 255, 255]);
    assert!(picture_of(&url(&huge)).data.iter().all(|value| *value == 0));
}

#[test]
fn a_canvas_draws_and_reads_back() {
    let mut host = host(1.0);
    let mut ops = page("canvas { display: block }");
    ops.extend(element(10, 4, "canvas", &[("width", "100"), ("height", "100")], ""));
    ops.push(r##"{"op":"canvas","id":10,"cmds":[["s","fillStyle","#ff0000"],["c","fillRect",0,0,50,100],["s","fillStyle","#0000ff"],["c","fillRect",50,0,50,100],["c","clearRect",25,25,50,50]]}"##.to_owned());
    send(&mut host, &ops);
    let picture = Picture::of(&mut host, 1.0);
    assert_eq!([picture.at(10, 50), picture.at(90, 50), picture.at(50, 50)], [RED, BLUE, NONE]);
}
