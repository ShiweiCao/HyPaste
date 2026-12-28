#!/bin/bash
# Sign inside out. Import into a throwaway keychain, never the login keychain.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/release-public.conf
app=${1:?missing app}
keys=${2:?missing keys}
tmp=$(mktemp -d)
chain="$tmp/release.keychain-db"
original=()
hosted=false
if [[ "${GITHUB_ACTIONS:-}" == true && "${RUNNER_ENVIRONMENT:-}" == github-hosted ]]; then
  hosted=true
  while IFS= read -r name; do
    original+=("$name")
  done < <(security list-keychains -d user | sed -E 's/^[[:space:]]*"(.+)"$/\1/')
fi
cleanup() {
  if (( ${#original[@]} )); then security list-keychains -d user -s "${original[@]}"; fi
  if [[ -e "$chain" ]]; then security delete-keychain "$chain"; fi
  rm -r "$tmp"
}
trap cleanup EXIT

/usr/bin/openssl pkcs12 -in "$keys/identity.p12" -nokeys -passin "file:$keys/password" |
  /usr/bin/openssl x509 -outform DER > "$tmp/cert.der"
echo "$CERT_SHA256  $tmp/cert.der" | shasum -a 256 --check
id=$(shasum "$tmp/cert.der" | awk '{print $1}')
pass=$(/usr/bin/openssl rand -hex 32)
security create-keychain -p "$pass" "$chain"
security unlock-keychain -p "$pass" "$chain"
if [[ "$hosted" == true ]]; then
  # Hosted runners may not search a newly created keychain by default.
  security list-keychains -d user -s "$chain" "${original[@]}"
  security import "$keys/identity.p12" -k "$chain" -f pkcs12 -P "$(cat "$keys/password")" -T /usr/bin/codesign
else
  xcrun clang -fobjc-arc -Wno-deprecated-declarations -framework Foundation -framework Security \
    Scripts/import-signing-identity.m -o "$tmp/import"
  /usr/bin/openssl pkcs12 -in "$keys/identity.p12" -passin "file:$keys/password" -nodes |
    "$tmp/import" "$chain"
fi
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$chain" >/dev/null
security find-identity -p codesigning "$chain" | grep -Fi "$id" >/dev/null || {
  echo "临时钥匙串没有匹配发布证书的签名身份。" >&2
  exit 1
}
sign() {
  codesign --force --keychain "$chain" --timestamp=none --sign "$id" "$1"
}
if [[ "$app" == --check ]]; then
  cp /usr/bin/true "$tmp/probe"
  sign "$tmp/probe"
  codesign --verify --strict -R="certificate leaf = H\"$id\"" "$tmp/probe"
  exit 0
fi
framework="$app/Contents/Frameworks/Sparkle.framework"
version="$framework/Versions/Current"
sign "$version/XPCServices/Downloader.xpc"
sign "$version/XPCServices/Installer.xpc"
sign "$version/Autoupdate"
sign "$version/Updater.app"
sign "$framework"
sign "$app"
codesign --verify --deep --strict -R="identifier \"local.qingtie.QuickPaste\" and certificate leaf = H\"$id\"" "$app"
dr=$(codesign -dr - "$app" 2>&1 | sed -n 's/^designated => //p')
[[ "$dr" == "identifier \"local.qingtie.QuickPaste\" and certificate leaf = H\"$id\"" ]] || {
  echo "发布签名身份变更，已中止。" >&2; exit 1;
}
