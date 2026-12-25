//! The C interface as the helper program uses it.

use std::ffi::c_void;
use widget_render as _;

#[repr(C)]
struct Bytes {
    bytes: *const u8,
    count: usize,
}

unsafe extern "C" {
    fn widget_render_prepare(directories: *const u8, count: usize) -> usize;
    fn widget_render_new(width: f64, scale: f64, dark: bool) -> *mut c_void;
    fn widget_render_free(widget: *mut c_void);
    fn widget_render_receive(widget: *mut c_void, json: *const u8, count: usize) -> bool;
    fn widget_render_next(widget: *mut c_void) -> Bytes;
    fn widget_render_tick(widget: *mut c_void) -> bool;
    fn widget_render_is_dirty(widget: *mut c_void) -> bool;
    fn widget_render_paint(widget: *mut c_void, width: u32, height: u32, top: f64, scale: f64) -> Bytes;
}

const CANVAS: &str = r##"{"type":"ops","ops":[{"op":"el","id":2,"tag":"html","adopt":"html","attrs":[]},{"op":"el","id":4,"tag":"body","adopt":"body","attrs":[]},
    {"op":"el","id":20,"tag":"canvas","attrs":[["width","4096"],["height","4096"],["style","width:64px;height:64px"]]},{"op":"ins","parent":4,"id":20,"before":null},
    {"op":"canvas","id":20,"cmds":[["s","fillStyle","#00ff00"],["c","fillRect",0,0,4096,4096]]}]}"##;

/// A line of what the kernel says about this process, in MB.
fn status(name: &str) -> usize {
    let status = std::fs::read_to_string("/proc/self/status").unwrap();
    status.lines().find_map(|line| line.strip_prefix(name)).and_then(|line| line.split_whitespace().next()?.parse::<usize>().ok()).unwrap() / 1024
}

fn mapped() -> usize { status("VmSize:") }

#[test]
fn widgets_that_take_too_much_end_alone() {
    let fonts = b"/usr/share/fonts";
    unsafe {
        widget_render_prepare(fonts.as_ptr(), fonts.len());
        let before = mapped();
        for _ in 0..2 {
            let widgets: Vec<_> = (0..20)
                .map(|_| {
                    let widget = widget_render_new(320.0, 2.0, false);
                    if widget_render_receive(widget, CANVAS.as_ptr(), CANVAS.len()) {
                        while !widget_render_next(widget).bytes.is_null() {}
                        if widget_render_is_dirty(widget) { widget_render_paint(widget, 640, 400, 0.0, 2.0); }
                    }
                    widget
                })
                .collect();
            let alive = widgets.iter().filter(|widget| widget_render_tick(**widget)).count();
            assert!((1..20).contains(&alive), "{alive} of 20 go on");
            // The largest single steps while the widgets hold what they may: a shadow over a whole canvas, and a message
            // with as many values as one may have.
            let shadow = r##"{"type":"ops","ops":[{"op":"canvas","id":20,"cmds":[["s","shadowColor","#000000"],["s","shadowBlur",40],["c","fillRect",9,9,4000,4000]]}]}"##;
            let values = format!(r#"{{"type":"ops","ops":[{}0]}}"#, "0,".repeat((1 << 19) - 8));
            if let Some(widget) = widgets.iter().find(|widget| widget_render_tick(**widget)) {
                for message in [shadow, &values] {
                    if widget_render_receive(*widget, message.as_ptr(), message.len()) && widget_render_is_dirty(*widget) { widget_render_paint(*widget, 640, 400, 0.0, 2.0); }
                }
            }
            let peak = status("VmPeak:") - before;
            // 1024 MB without the program and the fonts.
            assert!(peak < 1024 - 270 - 192, "{peak} MB");
            for widget in widgets { widget_render_free(widget) }
        }
        assert!(mapped() - before < 120, "the room is given back: {} MB", mapped() - before);
    }
}
