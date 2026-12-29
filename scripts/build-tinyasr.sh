#!/bin/zsh
# Builds Vendor/CTinyASR.xcframework from the sources of tinyasr (GPL-3.0-or-later) at a fixed commit. Needs Rust: https://rustup.rs
set -eu
commit=39021c5372df3d311c9968583c60331e03ab097b
root="${0:A:h}/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
# Only the sources: the repository also holds more than 1 GB of language packs.
git -C "$work" init -q
git -C "$work" remote add origin https://github.com/dkaraush/tinyasr.git
git -C "$work" sparse-checkout set --no-cone /src/ /include/ /Cargo.toml /README.md /LICENSE
git -C "$work" fetch -q --depth 1 --filter=blob:none origin "$commit"
git -C "$work" checkout -q FETCH_HEAD
(cd "$work" && MACOSX_DEPLOYMENT_TARGET=26.0 cargo build --release --features c-api --target aarch64-apple-darwin)
mkdir "$work/headers"
cp "$work"/include/*.h "$work/headers/"
cat > "$work/headers/module.modulemap" <<MAP
module CTinyASR {
    header "tinyasr.h"
    header "tinylid.h"
    export *
}
MAP
library="$work/target/aarch64-apple-darwin/release/libtinyasr.a"
strip -S "$library" 2>/dev/null
rm -rf "$root/Vendor/CTinyASR.xcframework"
xcodebuild -create-xcframework -library "$library" -headers "$work/headers" -output "$root/Vendor/CTinyASR.xcframework"
cp "$work/LICENSE" "$root/Vendor/licenses/tinyasr-LICENSE"
