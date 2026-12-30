#!/bin/bash
# Build only from the clean source subset. Never sign a release with the local
# developer identity, and never fall back to publishing an ad-hoc signature.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/release-public.conf
keys="${HYPASTE_RELEASE_KEYS:-$HOME/Library/Application Support/HyPaste/Release}"
bash Scripts/check-release-keys.sh "$keys"
if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
  bash Scripts/sign-release.sh --check "$keys"
fi
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
build=$(plutil -extract CFBundleVersion raw Info.plist)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[1-9][0-9]*$ ]] || {
  echo "版本号须为 x.y.z，构建号须为递增正整数。" >&2; exit 1;
}
repo=https://github.com/ShiweiCao/HyPaste
out="$PWD/.build/release-assets"
mkdir -p "$out"
work=$(mktemp -d "$out/work.XXXXXX")
trap 'rm -r "$work"' EXIT
mkdir "$work/Scripts" "$work/sparkle" "$work/feed"
cp Info.plist Package.swift CHANGELOG.md "$work/"
cp Scripts/build.sh Scripts/icon.swift "$work/Scripts/"
cp -R Sources "$work/"

sparkle=2.11.1
digest=d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98
archive="$PWD/.build/Sparkle-$sparkle.tar.xz"
if [[ ! -f "$archive" ]]; then
  curl --proto '=https' -fsSL --retry 3 --max-time 180 -o "$work/sdk.tar.xz" \
    "https://github.com/sparkle-project/Sparkle/releases/download/$sparkle/Sparkle-$sparkle.tar.xz"
  mv "$work/sdk.tar.xz" "$archive"
fi
echo "$digest  $archive" | shasum -a 256 --check
tar -xf "$archive" -C "$work/sparkle"
tools="$work/sparkle/bin"
plist="$work/Info.plist"
plutil -insert SUFeedURL -string "$repo/releases/latest/download/appcast.xml" "$plist"
plutil -insert SUPublicEDKey -string "$SPARKLE_PUBLIC_KEY" "$plist"
for flag in SUEnableAutomaticChecks SUVerifyUpdateBeforeExtraction SURequireSignedFeed SURequireFeedBundleIdentifier; do
  plutil -insert "$flag" -bool YES "$plist"
done
plutil -insert SUScheduledCheckInterval -integer 86400 "$plist"
plutil -insert SUAllowsAutomaticUpdates -bool NO "$plist"
plutil -insert SUAllowsPackageUpdates -bool NO "$plist"

HYPASTE_SPARKLE="$work/sparkle" SIGNING_IDENTITY=- bash "$work/Scripts/build.sh" --stage
app="$work/.build/stage/轻贴.app"
[[ "$(lipo -archs "$app/Contents/MacOS/QuickPaste")" == arm64 ]] || {
  echo "发布渠道仅支持 Apple Silicon。" >&2; exit 1;
}
bash Scripts/sign-release.sh "$app" "$keys"

file="HyPaste-$version-macOS-arm64.zip"
zip="$work/feed/$file"
ditto -c -k --keepParent --norsrc "$app" "$zip"
ditto -x -k "$zip" "$work/check"
bundle="$work/check/轻贴.app"
codesign --verify --deep --strict "$bundle"
"$bundle/Contents/MacOS/QuickPaste" --test

feed="$work/feed/appcast.xml"
base="$repo/releases/download/v$version/"
notes="$bundle/Contents/Resources/CHANGELOG.md"
cmp "$work/CHANGELOG.md" "$notes"
cp "$notes" "$work/feed/${file%.zip}.md"
"$tools/generate_appcast" --ed-key-file "$keys/sparkle.key" --maximum-deltas 0 --embed-release-notes \
  --download-url-prefix "$base" -o "$feed" "$work/feed"
"$tools/sign_update" --verify --ed-key-file "$keys/sparkle.key" "$feed"
signature=$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$feed")
"$tools/sign_update" --verify --ed-key-file "$keys/sparkle.key" "$zip" "$signature"
[[ "$(xmllint --xpath 'string(//enclosure/@url)' "$feed")" == "$base$file" ]]
[[ "$(xmllint --xpath 'string(//*[local-name()="version"])' "$feed")" == "$build" ]]
[[ "$(xmllint --xpath 'string(//*[local-name()="bundleIdentifier"])' "$feed")" == local.qingtie.QuickPaste ]]
description=$(xmllint --xpath 'string(/rss/channel/item/description[@*[local-name()="format"] = "markdown"])' "$feed")
[[ "$description" == "$(cat "$notes")" ]] || {
  echo "更新清单中的版本说明与安装包中的 CHANGELOG.md 不一致。" >&2; exit 1;
}
mv -f "$zip" "$feed" "$out/"
echo "已生成 $out/$file 和 appcast.xml"
(cd "$out" && shasum -a 256 "$file" appcast.xml)
