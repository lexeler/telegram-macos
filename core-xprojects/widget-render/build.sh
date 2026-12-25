#!/bin/bash

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd -P)"
CRATE="$ROOT/core-xprojects/widget-render"
export PATH="$PATH:$HOME/.cargo/bin"

fail() { echo "$1" >&2; exit 1; }
[ -f "$ROOT/third-party/twidget/core/src/renderer.cpp" ] && [ -f "$ROOT/third-party/widget-sandbox/packages/core/profile.json" ] ||
    fail "The widget renderer is missing. Check out its submodules first: git submodule update --init -- third-party/twidget third-party/widget-sandbox"
command -v cargo >/dev/null || fail "cargo was not found. widget_render is a Rust library with C++ in it; install Rust 1.91 or newer from https://rustup.rs and a C++20 compiler"

cargo build --release --locked --lib --manifest-path "$CRATE/Cargo.toml" --target-dir "$CRATE/build/cargo"
cp "$CRATE/build/cargo/release/libwidget_render.a" "$CRATE/build/"
