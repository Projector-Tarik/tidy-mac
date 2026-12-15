#!/bin/bash
# Сборка Tidy.app без Xcode. Нужны только «Инструменты командной строки» Apple:
#   xcode-select --install
# Запуск:  ./build.sh        → build/Tidy.app и build/Tidy-ВЕРСИЯ.zip
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(tr -d ' \n' < VERSION)"
OUT=build
APP="$OUT/Tidy.app"
MIN=13.0

rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

SRC=(Sources/Tidy/*.swift)
BINS=()
for ARCH in arm64 x86_64; do
  echo "→ Собираю для $ARCH…"
  if swiftc -O -swift-version 5 -parse-as-library -module-name Tidy \
       -target "$ARCH-apple-macos$MIN" "${SRC[@]}" -o "$OUT/Tidy-$ARCH"; then
    BINS+=("$OUT/Tidy-$ARCH")
  else
    echo "  ! Не собралось для $ARCH"
    [ "$ARCH" = arm64 ] && exit 1
  fi
done

if [ ${#BINS[@]} -gt 1 ]; then
  lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/Tidy"
else
  cp "${BINS[0]}" "$APP/Contents/MacOS/Tidy"
fi
rm -f "$OUT"/Tidy-arm64 "$OUT"/Tidy-x86_64

sed "s/__VERSION__/$VERSION/g" Resources/Info.plist > "$APP/Contents/Info.plist"
cp Resources/Tidy.icns "$APP/Contents/Resources/Tidy.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Подпись. Если на этом Маке есть постоянный сертификат «Tidy Signing» (его создаёт ./signing-setup.sh),
# подписываем им: тогда macOS не забывает разрешения после обновления. Иначе — ad-hoc («для себя»).
# Учётка разработчика Apple не нужна в обоих случаях; на другом Маке один раз нужно «Открыть всё равно».
SIGN="-"
if security find-certificate -c "Tidy Signing" >/dev/null 2>&1; then SIGN="Tidy Signing"; fi
if [ "$SIGN" = "-" ] && [ "${TIDY_REQUIRE_CERT:-0}" = 1 ]; then echo "  ! Нет сертификата «Tidy Signing», сначала ./signing-setup.sh"; exit 1; fi
echo "→ Подписываю: $SIGN"
codesign --force --deep --sign "$SIGN" "$APP"
codesign --verify --deep --strict "$APP"
codesign -d -r- "$APP" 2>&1 | grep designated || true

ditto -c -k --keepParent "$APP" "$OUT/Tidy-$VERSION.zip"
echo "✓ Готово: $APP  и  $OUT/Tidy-$VERSION.zip"
lipo -archs "$APP/Contents/MacOS/Tidy"
