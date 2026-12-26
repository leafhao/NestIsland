#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mode="$*"
mkdir -p build
minimum=$(plutil -extract LSMinimumSystemVersion raw Info.plist)
case "$mode" in
  ""|test) out="$PWD/build"; archs=("$(uname -m)") ;;
  dmg)
    # Start with an empty directory so local test files can never enter a release.
    out=$(mktemp -d "$PWD/build/universal.XXXXXXXX")
    archs=(arm64 x86_64)
    ;;
  *) echo 'Usage: ./build.sh [test|dmg]' >&2; exit 2 ;;
esac
app="$out/NestIsland.app/Contents"
media="$app/Resources/Media"
framework="$media/MediaRemoteAdapter.framework"
binary="$app/MacOS/NestIsland"
mkdir -p "$app/MacOS" "$framework"
cp Info.plist "$app/"
ditto --noextattr --norsrc Vendor/RunnerGallery "$app/Resources/RunnerGallery"
swift Scripts/Icon.swift "$out/NestIsland.iconset"
iconutil -c icns "$out/NestIsland.iconset" -o "$app/Resources/NestIsland.icns"
(
  cd Vendor/MediaRemoteAdapter
  cp bin/mediaremote-adapter.pl LICENSE REVISION "$media/"
  targets=()
  for cpu in "${archs[@]}"; do targets+=(-arch "$cpu"); done
  clang "${targets[@]}" -mmacosx-version-min="$minimum" -O2 -fobjc-arc -dynamiclib -Iinclude -Isrc \
    -framework Foundation -framework AppKit -framework UniformTypeIdentifiers \
    src/{adapter,private,utility}/*.m -o "$framework/MediaRemoteAdapter" \
    -install_name @rpath/MediaRemoteAdapter.framework/MediaRemoteAdapter
  codesign --force -s - "$framework/MediaRemoteAdapter"
  if [[ "$mode" == test ]]; then
    clang -fobjc-arc -framework Foundation -framework MediaPlayer src/test/*.m -o "$out/TestPlayer"
  fi
)
compile() {
  swiftc -swift-version 5 -O -target "$1-apple-macosx$minimum" -file-prefix-map "$PWD=." Sources/*.swift -o "$2"
}
if [[ "$mode" == dmg ]]; then
  compile arm64 "$out/NestIsland-arm64" &
  first=$!
  compile x86_64 "$out/NestIsland-x86_64" || { wait "$first"; exit 1; }
  wait "$first"
  lipo -create "$out/NestIsland-arm64" "$out/NestIsland-x86_64" -output "$binary"
  for executable in "$binary" "$framework/MediaRemoteAdapter"; do
    for cpu in arm64 x86_64; do lipo "$executable" -verify_arch "$cpu"; done
    lipo -archs "$executable"
  done
else
  compile "${archs[0]}" "$binary"
fi
codesign --force --sign - "$out/NestIsland.app"
codesign --verify --all-architectures --deep --strict "$out/NestIsland.app"
if [[ -n "$mode" ]]; then
  "$binary" --test
  NESTISLAND_TEST_BINARY="$binary" python3 Tests/MockAPI.py
fi
if [[ "$mode" == test ]]; then
  /usr/bin/perl "$media/mediaremote-adapter.pl" "$framework" "$out/TestPlayer" test
  echo 'Now Playing adapter test passed'
fi
if [[ "$mode" == dmg ]]; then
  Scripts/package.sh "$out/NestIsland.app"
fi
