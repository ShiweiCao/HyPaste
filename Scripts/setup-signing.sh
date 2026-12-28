#!/bin/bash
# One dedicated identity for local HyPaste builds. Does not grant TCC access or
# add any trusted roots. Do not run this script as root.
set -euo pipefail
umask 077
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
if [[ $EUID -eq 0 ]]; then echo "请用当前 Mac 用户运行，不要使用 sudo。" >&2; exit 1; fi

label='HyPaste Local Code Signing'
keychain="$HOME/Library/Keychains/login.keychain-db"
config="$HOME/Library/Application Support/HyPaste/Signing"
pin="$config/identity.sha1"

find_signer() {
  # The certificate is intentionally not a trusted root. Include identities
  # that are untrusted for distribution, then check the actual signature.
  security find-identity -p codesigning "$keychain" |
    awk -F'"' -v name="$label" '$2 == name { split($1, parts, ") "); print substr(parts[2],1,40) }' | sort -u
}

[[ -f "$keychain" ]] || { echo "找不到当前用户的登录钥匙串。" >&2; exit 1; }
mkdir -p "$config"
id=$(find_signer)
if [[ -f "$pin" ]]; then
  if [[ -n "$id" && "$id" == "$(cat "$pin")" ]]; then
    echo "已配置 ${label}，将继续使用原证书。"
    exit 0
  fi
  echo "已记录的证书与登录钥匙串不匹配。请检查原证书和私钥，未创建新证书。" >&2
  exit 1
fi

if [[ -z "$id" ]]; then
  if security find-certificate -c "$label" "$keychain" >/dev/null 2>&1; then
    echo "存在同名证书，但没有可用的签名身份。请检查钥匙串。" >&2
    exit 1
  fi
  # Keep the private key in memory until imported into the login keychain.
  work=$(mktemp -d)
  trap '[[ ! -f "$work/import" ]] || unlink "$work/import"; rmdir "$work"' EXIT
  xcrun clang -fobjc-arc -Wno-deprecated-declarations -framework Foundation -framework Security \
    "$(dirname "$0")/import-signing-identity.m" -o "$work/import"
  openssl req -new -x509 -newkey rsa:3072 -sha256 -days 3650 -nodes \
    -keyout /dev/stdout -out /dev/stdout -config /dev/stdin <<EOF |
[req]
prompt = no
distinguished_name = dn
x509_extensions = signing
[dn]
CN = $label
[signing]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
EOF
    "$work/import" "$keychain"
  id=$(find_signer)
fi
[[ "$id" =~ ^[0-9A-Fa-f]{40}$ ]] || { echo "无法唯一确定轻贴签名身份。" >&2; exit 1; }
# Pin the certificate's public fingerprint, never the hash of a particular build.
printf '%s\n' "$id" > "$pin"
echo "已配置 ${label}。请运行 bash Scripts/build.sh。"
