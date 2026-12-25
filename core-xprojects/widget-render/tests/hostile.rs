mod support;

use support::{Picture, element, host, page, send};

const STYLE: &str = "body { font: 16px sans-serif } .a { display: flex; gap: 4px; padding: 3px; border: 2px solid red; border-radius: 9px / 4px; background: linear-gradient(45deg, red, blue 40%) }
    .b { display: grid; grid-template-columns: repeat(3, 1fr); transform: rotate(3deg) scale(1.1); opacity: .7; filter: blur(2px) hue-rotate(20deg) } .c { position: absolute; left: 10px; box-shadow: 1px 2px 3px 4px #0008, inset 0 0 5px red }
    table { border-collapse: collapse } td { border: 1px solid green } @keyframes k { from { opacity: 0 } to { transform: translate(10px, 5px) } } .d { animation: k 1s infinite; clip-path: polygon(0 0, 100% 0, 50% 100%) }";

/// A page that uses many parts of the renderer, and what a running widget sends after it.
fn messages() -> Vec<String> {
    let mut ops = page(STYLE);
    for (id, tag, class, text) in [(10, "div", "a", "One two"), (20, "div", "b", "\u{633}\u{644}\u{627}\u{645} abc"), (30, "p", "c", "\u{1F600} text"), (40, "div", "d", "moving")] {
        ops.extend(element(id, 4, tag, &[("class", class)], text));
    }
    ops.extend(element(50, 4, "table", &[], ""));
    ops.extend(element(52, 50, "tr", &[], ""));
    ops.extend(element(54, 52, "td", &[("colspan", "3"), ("rowspan", "2")], "cell"));
    ops.extend(element(60, 4, "canvas", &[("width", "64"), ("height", "32")], ""));
    ops.extend(element(70, 4, "svg", &[("viewBox", "0 0 20 20"), ("width", "40")], ""));
    ops.extend(element(72, 70, "path", &[("d", "M1 1 L 9 9 Q 5 5 2 8 C 1 2 3 4 5 6 A 3 3 0 1 0 9 9 Z"), ("stroke", "red"), ("stroke-dasharray", "2 1")], ""));
    vec![
        format!(r#"{{"type":"ops","ops":[{}]}}"#, ops.join(",")),
        r##"{"type":"ops","ops":[{"op":"canvas","id":60,"cmds":[["s","fillStyle","#ff0000"],["c","fillRect",0,0,50,30],["s","font","12px serif"],["c","fillText","hey",3,20],["c","beginPath"],["c","arc",20,20,9,0,6],["c","stroke"],["c","setTransform",1,0.5,0,1,3,4],["c","strokeRect",1,2,3,4]]}]}"##.to_owned(),
        r#"{"type":"ops","ops":[{"op":"style","id":10,"name":"width","value":"120px"},{"op":"attr","id":20,"name":"class","value":"a d"},{"op":"text","id":31,"data":"changed"},{"op":"rm","id":30}]}"#.to_owned(),
        r#"{"type":"query","qid":3,"query":{"q":"rect","id":20}}"#.to_owned(),
        r#"{"type":"anim","now":5,"anims":[{"aid":4,"target":10,"keyframes":[{"offset":0,"values":{"opacity":"0"}},{"offset":1,"values":{"transform":"scale(2)"}}],"timing":{"duration":100,"fill":"both"},"startTime":-50}]}"#.to_owned(),
    ]
}

/// The same numbers in every run.
struct Numbers(u64);

impl Numbers {
    fn next(&mut self, below: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 % below as u64) as usize
    }
}

#[test]
fn damaged_messages_are_refused_or_drawn() {
    const CHARACTERS: &[u8] = b" \"{}[],:0129.-eabcdef%#()";
    const PIECES: [&str; 16] = ["0", "-1", "2147483647", "-2147483647", "1e9", "0.0000001", "\"\"", "\"1e300px\"", "\"calc(1px / 0)\"", "null", "[]", "{}", "\"url(#a)\"", "\"-5\"", "\"\\ud800\"", "\"NaN\""];
    let rounds = std::env::var("WIDGET_ROUNDS").ok().and_then(|rounds| rounds.parse().ok()).unwrap_or(300);
    let (messages, mut numbers) = (messages(), Numbers(0x9E37_79B9_7F4A_7C15));
    let (mut refused, mut taken) = (0, 0);
    for _ in 0..rounds {
        let mut host = host(1.0);
        for message in &messages {
            let mut bytes = message.clone().into_bytes();
            for _ in 0..numbers.next(4) {
                let at = numbers.next(bytes.len());
                match numbers.next(4) {
                    0 => bytes[at] = CHARACTERS[numbers.next(CHARACTERS.len())],
                    1 => drop(bytes.drain(at..(at + 1 + numbers.next(12)).min(bytes.len()))),
                    // A value in place of another.
                    _ => {
                        let start = bytes[at..].iter().position(|byte| *byte == b':' || *byte == b',').map_or(at, |found| at + found + 1);
                        let end = bytes[start..].iter().position(|byte| b",}]".contains(byte)).map_or(start, |found| start + found);
                        bytes.splice(start..end, PIECES[numbers.next(PIECES.len())].bytes());
                    }
                }
            }
            if host.pin_mut().receive(&bytes).is_ok() { taken += 1 } else { refused += 1 }
        }
        Picture::of(&mut host, 1.0);
    }
    assert!(taken > rounds && refused > 0, "{taken} taken, {refused} refused");
}

#[test]
fn a_page_without_end_stays_bounded() {
    let mut host = host(1.0);
    let mut ops = page("div { padding: 1px; border: 1px solid red }");
    // One inside the other, much deeper than a page needs.
    for index in 0..3000 { ops.extend(element(10 + index, if index == 0 { 4 } else { 9 + index }, "div", &[], "")) }
    send(&mut host, &ops);
    Picture::of(&mut host, 1.0);
    let mut wide = page("");
    for index in 0..4000 { wide.extend(element(5000 + index * 2, 4, "p", &[("style", "height:1000px")], "x")) }
    let mut host = support::host(1.0);
    send(&mut host, &wide);
    assert!(host.height() <= 16384, "{}", host.height());
}
