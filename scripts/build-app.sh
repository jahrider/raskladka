#!/bin/bash
# Сборка Raskladka.app (универсальная: Apple Silicon + Intel) и архива build/Raskladka.zip.
#
#   VERSION=1.2.3 BUILD=45 scripts/build-app.sh
#
# Подпись: если задан SIGN_IDENTITY — подписываем этим сертификатом
# (тогда разрешение «Универсальный доступ» сохраняется между обновлениями),
# иначе — ad-hoc подпись.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${VERSION:-1.0.0}"
BUILD="${BUILD:-1}"
APP=build/Raskladka.app
BUNDLE_ID=com.jahrider.raskladka

rm -rf build
mkdir -p build

echo "▸ Компиляция $VERSION ($BUILD)"
swift build -c release --arch arm64 --arch x86_64 --product Raskladka
BIN_DIR=$(swift build -c release --arch arm64 --arch x86_64 --product Raskladka --show-bin-path)

echo "▸ Сборка бандла"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Raskladka" "$APP/Contents/MacOS/Raskladka"
cp -R Resources/Dictionaries "$APP/Contents/Resources/"
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist"

echo "▸ Иконка"
swift scripts/make-icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"

echo "▸ Подпись"
signed=0
if [ -n "${SIGN_IDENTITY:-}" ]; then
  if codesign --force --sign "$SIGN_IDENTITY" ${SIGN_KEYCHAIN:+--keychain "$SIGN_KEYCHAIN"} \
    --identifier "$BUNDLE_ID" --timestamp=none "$APP"; then
    signed=1
  else
    # сборка не должна падать из-за сертификата: выпускаем с ad-hoc и предупреждаем
    echo "::warning::Не удалось подписать сертификатом $SIGN_IDENTITY — подписываю ad-hoc"
  fi
fi
if [ "$signed" = 0 ]; then
  codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
fi
codesign --verify --strict --verbose=2 "$APP"
codesign -dr - "$APP" 2>&1 | sed 's/^/  /'
lipo -info "$APP/Contents/MacOS/Raskladka"

echo "▸ Архив"
(cd build && ditto -c -k --keepParent Raskladka.app Raskladka.zip)
ls -lh build/Raskladka.zip
