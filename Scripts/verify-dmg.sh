#!/bin/bash
set -euo pipefail
image=$1
expected=$2
mount=$(mktemp -d "${TMPDIR:-/tmp}/NestIsland-verify.XXXXXXXX")
hdiutil verify -quiet "$image"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mount" "$image"
trap 'hdiutil detach -quiet "$mount"' EXIT
app="$mount/NestIsland.app"
test "$(readlink "$mount/Applications")" = "/Applications"
test "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = "$expected"
codesign --verify --all-architectures --deep --strict "$app"
for exe in "$app/Contents/MacOS/NestIsland" "$app/Contents/Resources/Media/MediaRemoteAdapter.framework/MediaRemoteAdapter"; do
  for cpu in arm64 x86_64; do lipo "$exe" -verify_arch "$cpu"; done
done
# Exercise an installed copy, as users will after dragging it into Applications.
python3 - "$app" <<'PYTEST'
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory
import sys
with TemporaryDirectory(dir="build") as root:
    copy = Path(root).resolve() / "NestIsland.app"
    run(["ditto", sys.argv[1], copy], check=True)
    run(["codesign", "--verify", "--deep", "--strict", "--all-architectures", copy], check=True)
    run([copy / "Contents/MacOS/NestIsland", "--test"], check=True, timeout=60)
PYTEST
echo "Verified NestIsland $expected (Universal)"
