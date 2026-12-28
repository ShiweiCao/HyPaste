#!/bin/bash
# Check the installed bundle's permissions through Launch Services, without
# requesting access, using the general pasteboard or sending any events.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/轻贴.app"
codesign --verify --strict "$app"
tmp=$(mktemp -d)
trap 'rm -f "$tmp/status" "$tmp/errors"; rmdir "$tmp"' EXIT
open -n -g -W --stdout "$tmp/status" --stderr "$tmp/errors" "$app" --args --smoke
if grep -qx 'accessibility true post events true' "$tmp/status"; then
  echo '当前轻贴已获得辅助功能和发送按键权限。'
elif grep -q '^accessibility ' "$tmp/status"; then
  grep '^accessibility ' "$tmp/status"
  echo '自动粘贴权限未生效。若开关已打开，请在辅助功能列表中移除轻贴，再添加当前应用。'
  echo "$app"
  exit 1
else
  echo '未能读取轻贴的权限状态。' >&2
  cat "$tmp/errors" >&2
  exit 2
fi
