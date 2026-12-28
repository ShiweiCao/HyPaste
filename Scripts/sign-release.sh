#!/bin/bash
# Sign inside out. Import into a throwaway keychain, never the login keychain.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/release-public.conf
app=${1:?missing app}
keys=${2:?missing keys}
tmp=$(mktemp -d)
chain="$tmp/release.keychain-db"
cleanup() {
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
xcrun clang -fobjc-arc -Wno-deprecated-declarations -framework Foundation -framework Security \
  Scripts/import-signing-identity.m -o "$tmp/import"
/usr/bin/openssl pkcs12 -in "$keys/identity.p12" -passin "file:$keys/password" -nodes |
  "$tmp/import" "$chain"
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$chain" >/dev/null
sign() {
  codesign --force --keychain "$chain" --timestamp=none --sign "$id" "$1"
}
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
