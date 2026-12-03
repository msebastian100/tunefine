#!/bin/zsh
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
sdk=$(xcrun --sdk macosx --show-sdk-path)
out="$root/Fader/CableDriver"
tmp=$(mktemp -d)
mkdir -p "$out"
clang -bundle -arch arm64 -isysroot "$sdk" \
  -framework CoreAudio -framework CoreFoundation \
  -o "$tmp/FaderCable-arm64" "$root/Drivers/FaderCable/FaderCable.c"
clang -bundle -arch x86_64 -isysroot "$sdk" \
  -framework CoreAudio -framework CoreFoundation \
  -o "$tmp/FaderCable-x86_64" "$root/Drivers/FaderCable/FaderCable.c"
lipo -create "$tmp/FaderCable-arm64" "$tmp/FaderCable-x86_64" -output "$out/FaderCable"
cp "$root/Drivers/FaderCable/Info.plist" "$out/FaderCable-Info.plist"
rm -rf "$tmp"
lipo -info "$out/FaderCable"
