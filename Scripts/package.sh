#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=$1
out=$(dirname "$app")
version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
minimum=$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")
image=NestIsland-Universal.dmg

# Isolate the pinned packaging tools. End users need only the signed app.
python3 -m venv "$out/venv"
"$out/venv/bin/python" -m pip install --disable-pip-version-check --index-url https://pypi.org/simple \
  --only-binary=:all: --require-hashes -r Scripts/dmg-requirements.txt
swift Scripts/InstallerArtwork.swift "$out" "$version" "$minimum"
"$out/venv/bin/dmgbuild" -s Scripts/dmg-settings.py -D app="$app" -D background="$out/install.png" \
  NestIsland "$out/$image"
Scripts/verify-dmg.sh "$out/$image" "$version"
mkdir -p build/release
mv "$out/$image" "build/release/$image"
cd build/release
shasum -a 256 "$image" > "$image.sha256"
shasum -a 256 -c "$image.sha256"
echo "Created build/release/$image"
