use std::{env, fs, path::Path};

/// twidget's portable renderer and the glue around it, compiled as they are from the pinned submodules.
fn main() {
    let root = Path::new(&env::var("CARGO_MANIFEST_DIR").unwrap()).join("../..").canonicalize().unwrap();
    let (twidget, sandbox) = (root.join("third-party/twidget"), root.join("third-party/widget-sandbox"));
    let generated = Path::new(&env::var("OUT_DIR").unwrap()).join("generated");
    fs::create_dir_all(&generated).unwrap();
    let profile = sandbox.join("packages/core/profile.json");
    let text = fs::read_to_string(&profile).unwrap_or_else(|_| panic!("widget-sandbox is missing: git submodule update --init -- third-party/twidget third-party/widget-sandbox"));
    let profile_json: serde_json::Value = serde_json::from_str(&text).unwrap();
    let style = profile_json["tables"]["uaStylesheet"].as_str().expect("profile.json has a uaStylesheet");
    fs::write(generated.join("tw_ua_stylesheet.h"), format!("#pragma once\ninline constexpr const char* TW_UA_STYLESHEET = R\"tw-ua({style})tw-ua\";\n")).unwrap();

    let litehtml = twidget.join("litehtml");
    let headers = [litehtml.join("include"), litehtml.join("include/litehtml"), litehtml.join("gumbo-include"), litehtml.join("src")];
    let sources = |folder: &Path, extension: &str| {
        let mut files: Vec<_> = fs::read_dir(folder).unwrap().map(|entry| entry.unwrap().path()).filter(|path| path.extension().is_some_and(|e| e == extension)).collect();
        files.sort();
        files
    };
    // As twidget's own CMakeLists.txt: no fused multiply-add, so a layout is the same on every processor.
    cc::Build::new().files(sources(&litehtml.join("src/gumbo"), "c")).includes(&headers).flag_if_supported("-ffp-contract=off").warnings(false).compile("twidget_gumbo");
    let mut core = cxx_build::bridge("src/lib.rs");
    core.std("c++20").includes(&headers).include(twidget.join("core/src")).include(sandbox.join("packages/desktop/sandbox/include")).include(&generated).include("native");
    core.define("TW_LITEHTML_TWIDGET", None).flag_if_supported("-ffp-contract=off").warnings(false);
    core.files(sources(&litehtml.join("src"), "cpp"));
    for name in ["renderer", "computed_style", "css", "animations", "canvas", "compositor", "encode", "filters", "paint_policy", "png", "text_widths"] {
        core.file(twidget.join(format!("core/src/{name}.cpp")));
    }
    core.file(sandbox.join("packages/desktop/sandbox/src/gesture_policy.cpp")).file("native/host.cpp").file("native/program.cpp").compile("twidget_core");

    for path in ["src/lib.rs", "include/widget_render.h", "native/host.h", "native/host.cpp", "native/program.cpp"] { println!("cargo:rerun-if-changed={path}"); }
    for path in [profile, twidget.join("core/src"), litehtml] { println!("cargo:rerun-if-changed={}", path.display()); }
}
