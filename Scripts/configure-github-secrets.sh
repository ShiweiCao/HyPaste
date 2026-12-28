#!/bin/bash
# Explicit, one-time handoff to the maintainer's repository. Never log values.
set -euo pipefail
cd "$(dirname "$0")/.."
repo=ShiweiCao/HyPaste
keys="$HOME/Library/Application Support/HyPaste/Release"
command -v gh >/dev/null || { echo '请先安装 GitHub CLI 并运行 gh auth login。' >&2; exit 1; }
[[ "$(gh api "repos/$repo" --jq 'select(.permissions.admin == true) | .full_name')" == "$repo" ]] || {
  echo "请检查 GitHub 登录状态和目标仓库的管理权限。" >&2; exit 1;
}
bash Scripts/check-release-keys.sh "$keys"
existing=$(gh secret list -R "$repo" --json name --jq '.[].name')
if grep -Eq '^HYPASTE_(P12_BASE64|P12_PASSWORD|SPARKLE_KEY)$' <<< "$existing"; then
  echo "仓库已有轻贴密钥，未覆盖。请先核对原有配置。" >&2; exit 1
fi
base64 < "$keys/identity.p12" | tr -d '\n' | gh secret set HYPASTE_P12_BASE64 -R "$repo"
gh secret set HYPASTE_P12_PASSWORD -R "$repo" < "$keys/password"
gh secret set HYPASTE_SPARKLE_KEY -R "$repo" < "$keys/sparkle.key"
echo "已设置 $repo 的三个 Actions Secrets。"
