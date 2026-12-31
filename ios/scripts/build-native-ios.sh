#!/bin/bash
# Builds EasyTier's iOS static library (no TUN), with scripts/easytier.patch, into ios/Native.
# Needs macOS + Xcode, rustup with aarch64-apple-ios, protoc, and cargo.
set -euo pipefail
version=v2.7.2
commit=2d5d1c9ee8538dbed4e3111f4f19e73a279a7d3c
root=$(cd "$(dirname "$0")/../.." && pwd)
source="$root/build/easytier"
mkdir -p "$root/build"
patch_file="$root/scripts/easytier.patch"
if [ ! -f "$patch_file" ]; then
  mkdir -p "$root/scripts"
  curl -fsSL "https://raw.githubusercontent.com/agegr/pi-web-android/ec78e3eef408111f56a6d0b1801ebb6e379ba837/scripts/easytier.patch" -o "$patch_file"
fi
if [ "$(git -C "$source" rev-parse HEAD 2>/dev/null || true)" != "$commit" ]; then
  rm -rf "$source"
  git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$version" https://github.com/EasyTier/EasyTier.git "$source"
fi
[ "$(git -C "$source" rev-parse HEAD)" = "$commit" ] || { echo "EasyTier $version is not $commit" >&2; exit 1; }
git -C "$source" checkout --quiet -- .
git -C "$source" apply "$patch_file"

# EasyTier pins its Rust version in rust-toolchain.toml; make sure that toolchain has the iOS target.
echo "==> rust toolchain: $(cd "$source" && rustup show active-toolchain 2>&1 | tr -d '\n')"
(cd "$source" && rustup target add aarch64-apple-ios)

clang_bin="$(xcrun --find clang)"
toolchain_usr="${clang_bin%/bin/clang}"
clang_rt_dir="$(cd "${toolchain_usr}/lib/clang" && cd "$(ls | sort -V | tail -1)/lib/darwin" && pwd)"
echo "==> using libclang_rt from ${clang_rt_dir}"

cd "$source/easytier-contrib/easytier-ios"
RUSTFLAGS="${RUSTFLAGS:-} -C link-arg=-L${clang_rt_dir} -C link-arg=-lclang_rt.ios" \
  cargo build -p easytier-ios --release --target aarch64-apple-ios

mkdir -p "$root/ios/Native"
cp "$source/target/aarch64-apple-ios/release/libeasytier_ios.a" "$root/ios/Native/libeasytier_ios.a"
ls -lh "$root/ios/Native/libeasytier_ios.a"
