#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

case "${1:-}" in
  "") destination='轻贴.app' ;;
  --stage) destination='.build/stage/轻贴.app' ;;
  *) echo "Usage: $0 [--stage]" >&2; exit 2 ;;
esac

version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
if ! awk -v heading="# 轻贴 $version" '
  NR == 1 { if ($0 != heading) exit 1; next }
  NR == 2 { if ($0 != "") exit 1; next }
  /^- \*\*[^*]+\*\*　/ {
    if ($0 ~ /^- \*\*([[:space:]]|　)*\*\*　/) exit 1
    sub(/^- \*\*[^*]+\*\*　/, "")
    if ($0 ~ /^([[:space:]]|　)*$/) exit 1
    entries++
    next
  }
  { exit 1 }
  END { if (entries == 0) exit 1 }
' CHANGELOG.md; then
  echo "CHANGELOG.md 须以「# 轻贴 $version」开头，空一行后列出本版本的更新条目。" >&2
  exit 1
fi

pin="$HOME/Library/Application Support/HyPaste/Signing/identity.sha1"
keychain="$HOME/Library/Keychains/login.keychain-db"
identity=${SIGNING_IDENTITY:-}
local_signing=false
if [[ -z "$identity" && -f "$pin" ]]; then
  identity=$(cat "$pin")
  if [[ ! "$identity" =~ ^[0-9A-Fa-f]{40}$ ]] ||
     ! /usr/bin/security find-identity -p codesigning "$keychain" | awk -v pin="$identity" '$2==pin {found=1} END {exit !found}'; then
    echo "轻贴的固定签名身份不可用。请检查登录钥匙串，已停止构建并保留原应用。" >&2
    exit 1
  fi
  local_signing=true
elif [[ -z "$identity" ]]; then
  previous="$destination"
  if [[ ! -d "$previous" ]]; then previous='轻贴.app'; fi
  if [[ -d "$previous" ]] && ! /usr/bin/codesign -dvvv "$previous" 2>&1 | grep '^Signature=adhoc$' >/dev/null; then
    echo "现有应用已签名或无法识别。请恢复签名配置或设置 SIGNING_IDENTITY。" >&2
    exit 1
  fi
  echo "本次使用临时签名。如需固定本机签名，请先运行 bash Scripts/setup-signing.sh。" >&2
  identity=-
fi

if [[ -n "${HYPASTE_SPARKLE:-}" ]]; then
  [[ "$destination" == '.build/stage/轻贴.app' ]] || exit 2
  swift build -c release -Xswiftc -DHYPASTE_RELEASE -Xswiftc "-F$HYPASTE_SPARKLE" \
    -Xlinker -F -Xlinker "$HYPASTE_SPARKLE" -Xlinker -rpath -Xlinker '@executable_path/../Frameworks'
else
  swift build -c release
fi
work=$(mktemp -d .build/package.XXXXXX)
app="$work/轻贴.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swift Scripts/icon.swift
iconutil --convert icns .build/QingTie.iconset --output "$app/Contents/Resources/QingTie.icns"
cp Info.plist "$app/Contents/"
cp CHANGELOG.md "$app/Contents/Resources/"
executable="$app/Contents/MacOS/QuickPaste"
install -m 755 "$(swift build -c release --show-bin-path)/QuickPaste" "$executable"
# Remove the linker's signature before stripping the packaged copy and signing the bundle.
/usr/bin/codesign --remove-signature "$executable"
/usr/bin/strip -x "$executable"

if [[ -n "${HYPASTE_SPARKLE:-}" ]]; then
  mkdir -p "$app/Contents/Frameworks"
  ditto "$HYPASTE_SPARKLE/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
  cp "$HYPASTE_SPARKLE/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
fi

if [[ "$local_signing" == true ]]; then
  /usr/bin/codesign --force --keychain "$keychain" --timestamp=none --sign "$identity" "$app"
  requirement="identifier \"local.qingtie.QuickPaste\" and certificate leaf = H\"$identity\""
  /usr/bin/codesign --verify --strict -R="$requirement" "$app"
  # Reject changes to the designated requirement, including a per-build cdhash.
  dr=$(/usr/bin/codesign -dr - "$app" 2>&1 | sed -n 's/^designated => //p')
  if [[ "$(echo "$dr" | tr A-F a-f)" != "$(echo "$requirement" | tr A-F a-f)" ]]; then
    echo "签名验证失败，应用身份不符合轻贴的固定签名配置。" >&2
    exit 1
  fi
  echo "已验证轻贴本机固定签名。"
else
  /usr/bin/codesign --force --sign "$identity" "$app"
  /usr/bin/codesign --verify --strict "$app"
fi

# Only publish the new bundle after all signing and validation steps succeed.
mkdir -p "$(dirname "$destination")"
if [[ -e "$destination" ]]; then
  mv "$destination" "$work/previous"
fi
if ! mv "$app" "$destination"; then
  if [[ -d "$work/previous" ]]; then mv "$work/previous" "$destination"; fi
  exit 1
fi
if [[ ! -d "$work/previous" ]]; then rmdir "$work"; fi
du -sh "$destination"
