#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
root="$PWD"
case "${1:-}" in
  "") mode=release ;;
  --check) mode=check ;;
  *) echo "Usage: ./build.command [--check]" >&2; exit 2 ;;
esac
tmp=$(mktemp -d "${TMPDIR:-/tmp}/mux-build.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
export SWIFT_MODULECACHE_PATH="${SWIFT_MODULECACHE_PATH:-$tmp/modules}"
bundle="$tmp/MuX.app"
contents="$bundle/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources/Fonts" "$tmp/MuX.iconset" "$SWIFT_MODULECACHE_PATH"
cp Info.plist "$contents/"
cp Resources/Fonts/NanumMyeongjo-{Regular,Bold}.ttf Resources/Fonts/Nanum-OFL.txt "$contents/Resources/Fonts/"
swift -module-cache-path "$SWIFT_MODULECACHE_PATH" Resources/Icon.swift "$tmp/MuX.iconset"
iconutil -c icns "$tmp/MuX.iconset" -o "$contents/Resources/MuX.icns"

flags=(-O -whole-module-optimization)
if [[ $mode == check ]]; then
  flags=(-Onone -whole-module-optimization -D MUX_TESTS Tests/*.swift)
fi
swiftc -module-name MuX -swift-version 5 -module-cache-path "$SWIFT_MODULECACHE_PATH" \
  -target arm64-apple-macosx14.0 "${flags[@]}" Sources/*.swift -o "$contents/MacOS/MuX"
codesign --force --sign - "$bundle"
codesign --verify --deep --strict "$bundle"
if [[ $mode == check ]]; then
  mkdir "$tmp/check"
  cd "$tmp/check"
  "$contents/MacOS/MuX"
else
  mkdir -p "$root/build"
  ditto "$bundle" "$root/build/MuX.app"
  codesign --verify --deep --strict "$root/build/MuX.app"
  echo "Built $root/build/MuX.app"
fi
