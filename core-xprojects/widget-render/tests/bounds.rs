mod support;

use std::fs;
use support::{element, host, page, send};

/// The most memory this process has used, in MB. One test alone in this file, so nothing else counts.
fn peak() -> usize {
    let status = fs::read_to_string("/proc/self/status").unwrap();
    status.lines().find_map(|line| line.strip_prefix("VmHWM:")).and_then(|line| line.split_whitespace().next()?.parse::<usize>().ok()).unwrap() / 1024
}

/// The memory it takes to paint 60 boxes, one inside the other, on a frame of 29 MB, and whether anything is seen.
fn paint(style: &str) -> usize {
    let mut host = host(4.0);
    let mut ops = page(&format!("div {{ height: 600px; background: #f00; {style} }}"));
    for index in 0..60 { ops.extend(element(10 + index, if index == 0 { 4 } else { 9 + index }, "div", &[], "")) }
    send(&mut host, &ops);
    let before = peak();
    let painter = host.pin_mut().paint(0, 6000).unwrap();
    assert!(painter.data().iter().any(|value| *value > 0), "what there is room for is drawn: {style}");
    peak() - before
}

#[test]
fn bitmaps_stay_within_their_bytes() {
    // The frame, the open bitmaps and what a single step needs beside them.
    for style in ["overflow: hidden; border-radius: 9px", "opacity: .99", "opacity: .99; overflow: hidden; border-radius: 9px"] {
        let used = paint(style);
        assert!(used < 260, "{used} MB for {style}");
    }
}
