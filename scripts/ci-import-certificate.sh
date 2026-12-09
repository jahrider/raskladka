#!/bin/bash
# CI: импорт сертификата подписи из переменных SIGNING_P12 (base64 от .p12)
# и SIGNING_P12_PASSWORD во временную связку ключей. Пишет SIGN_IDENTITY и
# SIGN_KEYCHAIN в $GITHUB_ENV для scripts/build-app.sh.
set -euo pipefail
: "${SIGNING_P12:?нет SIGNING_P12}"
: "${SIGNING_P12_PASSWORD:?нет SIGNING_P12_PASSWORD}"
TMP="${RUNNER_TEMP:-$(mktemp -d)}"
KC="$TMP/signing.keychain-db"
KC_PASS=$(uuidgen)
P12="$TMP/signing.p12"

printf '%s' "$SIGNING_P12" | base64 --decode > "$P12"
security create-keychain -p "$KC_PASS" "$KC"
security set-keychain-settings -lut 21600 "$KC"
security unlock-keychain -p "$KC_PASS" "$KC"
security import "$P12" -k "$KC" -P "$SIGNING_P12_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KC_PASS" "$KC" > /dev/null
# связка должна быть в списке поиска, иначе codesign не найдёт ключ
security list-keychains -d user -s "$KC" $(security list-keychains -d user | tr -d '"')
rm -f "$P12"

security find-identity -p codesigning "$KC"
ID=$(security find-identity -p codesigning "$KC" | awk '/^ *[0-9]+\)/ {print $2; exit}')
if [ -z "$ID" ]; then
  echo "Не нашёл сертификат подписи в .p12" >&2
  exit 1
fi
echo "Сертификат: $ID"
if [ -n "${GITHUB_ENV:-}" ]; then
  echo "SIGN_IDENTITY=$ID" >> "$GITHUB_ENV"
  echo "SIGN_KEYCHAIN=$KC" >> "$GITHUB_ENV"
fi
