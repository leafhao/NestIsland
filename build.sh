#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="$PWD/build/NestIsland.app/Contents"
media="$app/Resources/Media"
framework="$media/MediaRemoteAdapter.framework"
mkdir -p "$app/MacOS" "$framework"
cp Info.plist "$app/"
ditto Vendor/RunnerGallery "$app/Resources/RunnerGallery"
swift Scripts/Icon.swift "$PWD/build/NestIsland.iconset"
iconutil -c icns "$PWD/build/NestIsland.iconset" -o "$app/Resources/NestIsland.icns"
(
  cd Vendor/MediaRemoteAdapter
  cp bin/mediaremote-adapter.pl LICENSE REVISION "$media/"
  clang -O2 -fobjc-arc -dynamiclib -Iinclude -Isrc -framework Foundation -framework AppKit -framework UniformTypeIdentifiers src/{adapter,private,utility}/*.m -o "$framework/MediaRemoteAdapter" -install_name @rpath/MediaRemoteAdapter.framework/MediaRemoteAdapter
  codesign --force -s - "$framework/MediaRemoteAdapter"
  if [[ "${1:-}" == "test" ]]; then
    clang -fobjc-arc -framework Foundation -framework MediaPlayer src/test/*.m -o "$OLDPWD/build/TestPlayer"
  fi
)
swiftc -swift-version 5 -O Sources/*.swift -o "$app/MacOS/NestIsland"
codesign --force --sign - "$PWD/build/NestIsland.app"
codesign --verify --strict "$PWD/build/NestIsland.app"
if [[ "${1:-}" == "test" ]]; then
  "$app/MacOS/NestIsland" --test
  python3 Tests/MockAPI.py
  /usr/bin/perl "$media/mediaremote-adapter.pl" "$framework" "$PWD/build/TestPlayer" test
  echo 'Now Playing adapter test passed'
fi
