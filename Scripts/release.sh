#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
minimum=$(plutil -extract LSMinimumSystemVersion raw Info.plist)
commit=$(git rev-parse HEAD)
repo=${GITHUB_REPOSITORY:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}
test "$commit" = "${GITHUB_SHA:-$commit}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
image=NestIsland-Universal.dmg
cd build/release
shasum -a 256 -c "$image.sha256"
tag="v$version"
# Keep previous downloads intact even if a second push uses the same version.
tags=$(gh api --paginate "repos/$repo/tags?per_page=100" --jq '.[] | [.name,.commit.sha] | @tsv')
tag_commit() { awk -v name="$1" '$1==name {print $2}' <<< "$tags"; }
base=$(tag_commit "$tag")
if [[ -n "$base" && "$base" != "$commit" ]]; then tag="$tag-${commit:0:10}"; fi
existing=$(tag_commit "$tag")
if [[ -n "$existing" && "$existing" != "$commit" ]]; then
  echo "Refusing to replace $tag" >&2
  exit 1
fi

cat > notes.md <<EOF
### 安装

1. 下载 **[$image](https://github.com/$repo/releases/download/$tag/$image)**，支持 Apple 芯片和 Intel，最低系统为 macOS ${minimum}。
2. 退出旧版，打开 DMG，将 NestIsland 拖入「应用程序」，从那里启动。主界面仅在 MacBook 内屏显示，镜像投屏时隐藏。
3. 此构建使用临时签名，未经 Apple 公证。首次使用若遇系统提示，请先确认下载来源及校验值，再参阅 [Apple 打开说明](https://support.apple.com/zh-cn/guide/mac-help/mh40616/mac)。

[使用说明](https://github.com/$repo/blob/$commit/README.md) · [对应源码](https://github.com/$repo/commit/$commit)

**SHA-256**  \`$(awk '{print $1}' "$image.sha256")\`
EOF
if [[ -n "$existing" ]] && gh release view "$tag" -R "$repo" --json isDraft --jq '.isDraft' | grep -qx false; then
  echo "$tag already exists for this commit. Checking its assets."
else
  latest=false
  if [[ "$(gh api "repos/$repo/commits/main" --jq .sha)" == "$commit" ]]; then latest=true; fi
  gh release create "$tag" -R "$repo" --target "$commit" --title "NestIsland $tag" \
    --notes-file notes.md --latest="$latest" "$image" "$image.sha256"
fi
download=$(mktemp -d "${TMPDIR:-/tmp}/NestIsland-release.XXXXXXXX")
gh release download "$tag" -R "$repo" --dir "$download" --pattern "$image" --pattern "$image.sha256"
(cd "$download" && shasum -a 256 -c "$image.sha256")
if [[ -z "$existing" ]]; then cmp "$image" "$download/$image"; fi
