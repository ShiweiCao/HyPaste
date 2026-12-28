#!/bin/bash
# Compare only public material. Do not log or pass private data as arguments.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/release-public.conf
keys=${1:?missing release keys directory}
for required in identity.p12 password sparkle.key; do
  [[ -s "$keys/$required" ]] || { echo "缺少发布密钥，请检查 docs/release.md。" >&2; exit 1; }
done
fingerprint=$(/usr/bin/openssl pkcs12 -in "$keys/identity.p12" -nokeys -passin "file:$keys/password" |
  /usr/bin/openssl x509 -outform DER | shasum -a 256 | awk '{print $1}')
[[ "$fingerprint" == "$CERT_SHA256" ]] || { echo "发布证书与固定指纹不匹配。" >&2; exit 1; }
swift - "$keys/sparkle.key" "$SPARKLE_PUBLIC_KEY" <<'SWIFT'
import CryptoKit
import Foundation
let key = try String(contentsOfFile: CommandLine.arguments[1], encoding: .utf8)
guard let bytes = Data(base64Encoded: key.trimmingCharacters(in: .whitespacesAndNewlines)),
      let secret = try? Curve25519.Signing.PrivateKey(rawRepresentation: bytes),
      secret.publicKey.rawRepresentation.base64EncodedString() == CommandLine.arguments[2] else {
  fputs("Sparkle 更新密钥与固定公钥不匹配。\n", stderr)
  exit(1)
}
SWIFT
