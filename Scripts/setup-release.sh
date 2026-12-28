#!/bin/bash
# One publisher identity, separate from every user's local build identity.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
keys="$HOME/Library/Application Support/HyPaste/Release"
if [[ -e "$keys" || -e Scripts/release-public.conf ]]; then
  echo "已有发布配置，未覆盖。请保留原密钥与 Scripts/release-public.conf。" >&2
  exit 1
fi
mkdir -p "$(dirname "$keys")"
work=$(mktemp -d "$(dirname "$keys")/keygen.XXXXXX")
trap 'rm -r "$work"' EXIT
mkdir "$work/keys"
/usr/bin/openssl rand -hex 32 > "$work/keys/password"
/usr/bin/openssl req -new -x509 -newkey rsa:3072 -sha256 -days 3650 -nodes \
  -keyout /dev/stdout -out /dev/stdout -config /dev/stdin <<'EOF' |
[req]
prompt = no
distinguished_name = dn
x509_extensions = signing
[dn]
CN = HyPaste Release Code Signing
[signing]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
EOF
  /usr/bin/openssl pkcs12 -export -name "HyPaste Release Code Signing" \
    -out "$work/keys/identity.p12" -passout "file:$work/keys/password"
/usr/bin/openssl pkcs12 -in "$work/keys/identity.p12" -passin "file:$work/keys/password" -nokeys |
  /usr/bin/openssl x509 -outform DER > "$work/cert.der"
swift - "$work/keys/sparkle.key" > "$work/public" <<'SWIFT'
import Foundation
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedString().write(toFile: CommandLine.arguments[1], atomically: false, encoding: .utf8)
print(key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
{
  echo "CERT_SHA256=$(shasum -a 256 "$work/cert.der" | awk '{print $1}')"
  echo "SPARKLE_PUBLIC_KEY=$(cat "$work/public")"
} > "$work/release-public.conf"
mv "$work/keys" "$keys"
install -m 644 "$work/release-public.conf" Scripts/release-public.conf
echo "发布密钥已保存到 ${keys}，请加密备份此目录。仅提交公开配置。"
