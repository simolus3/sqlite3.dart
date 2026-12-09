#!/bin/bash
set -e

function compile() {
    local triple=$1
    # We compile with frame pointers but disable unwind tables. This still allows backtraces, but reduces code size.
    RUSTFLAGS="-Zlocation-detail=none -Zfmt-debug=none -Zunstable-options -Cpanic=immediate-abort -Cforce-frame-pointers=yes -Cforce-unwind-tables=no" cargo +nightly build \
        --release \
        -Z build-std=std,panic_abort \
        -Z build-std-features= \
        --target $triple
}

compile x86_64-unknown-linux-gnu
compile aarch64-unknown-linux-gnu
compile armv7-unknown-linux-gnueabihf
compile riscv64gc-unknown-linux-gnu
