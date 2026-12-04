#!/bin/bash
# リリース用の自己署名の証明書を作り、GitHub のシークレットに登録する。
#
# リリースのアプリを毎回同じ証明書で署名すると、macOS がバージョンをまたいで
# 同じアプリと見なすので、画面収録などの許可が引き継がれる。
# （Apple の公証ではないので、初回の「このまま開く」は必要なまま。）
#
# 使い方：リポジトリのフォルダで実行する。GitHub CLI（gh）でログイン済みであること。
#   scripts/create-release-certificate.sh
#
# - 秘密鍵は一時フォルダに作り、登録が終わったら消す。残るのは GitHub のシークレットだけ。
# - 作り直すと証明書が変わるので、利用者は一度だけ許可を設定し直すことになる。
#   すでに登録済みのときは、確認なしには上書きしない。
set -euo pipefail

name="Katsuben Release Signing"
days=3650

secrets=$(gh secret list)
if grep -q '^RELEASE_CERTIFICATE_P12' <<< "$secrets"; then
  echo "RELEASE_CERTIFICATE_P12 はすでに登録されています。"
  echo "作り直すと、利用者は一度だけ許可を設定し直すことになります。"
  read -r -p "上書きする場合は yes と入力: " answer
  if [ "$answer" != "yes" ]; then
    echo "中止しました。"
    exit 1
  fi
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

cat > "$work/cert.conf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no

[dn]
CN = $name

[ext]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
EOF

# macOS 付属の openssl（LibreSSL）を使う。
# OpenSSL 3 の既定の形式で作った .p12 は、macOS の security が読み込めないため。
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days "$days" \
  -config "$work/cert.conf" -keyout "$work/key.pem" -out "$work/cert.pem" 2> /dev/null

P12_PASSWORD=$(/usr/bin/openssl rand -hex 24)
export P12_PASSWORD
/usr/bin/openssl pkcs12 -export -inkey "$work/key.pem" -in "$work/cert.pem" \
  -name "$name" -out "$work/cert.p12" -passout env:P12_PASSWORD

base64 -i "$work/cert.p12" | gh secret set RELEASE_CERTIFICATE_P12
printf '%s' "$P12_PASSWORD" | gh secret set RELEASE_CERTIFICATE_PASSWORD

echo "登録しました。"
/usr/bin/openssl x509 -in "$work/cert.pem" -noout -subject -enddate
sha1=$(/usr/bin/openssl x509 -in "$work/cert.pem" -noout -fingerprint -sha1 | cut -d = -f 2 | tr -d : | tr 'A-F' 'a-f')
echo ".github/workflows/build.yml の CERTIFICATE_SHA1 を次の値にしてください："
echo "$sha1"
