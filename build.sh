#!/bin/bash
# Сборка Murr.app без Xcode. Нужны только «Инструменты командной строки» Apple:
#   xcode-select --install
# Запуск:  ./build.sh        → build/Murr.app и build/Murr-ВЕРСИЯ.zip
# Переходный выпуск (для тех, у кого ещё Tidy 3.x): TIDY_LEGACY_ZIP=1 ./build.sh — в архиве папка называется Tidy.app,
# потому что старое самообновление ищет именно её. Murr при первом запуске сам переименует себя в Murr.app.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="$(tr -d ' \n' < VERSION)"
OUT=build
APP="$OUT/Murr.app"
MIN=13.0

# SDK 27.x (Command Line Tools 27.3, декабрь 2026) ломает сборку: «plugin for module 'SwiftUIMacros' not found».
# Поэтому берём проверенный SDK 26.5, если он есть. Другой SDK: SDKROOT=/путь/к/sdk ./build.sh
PINNED_SDK=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
if [ -z "${SDKROOT:-}" ] && [ -d "$PINNED_SDK" ]; then export SDKROOT="$PINNED_SDK"; fi
echo "→ SDK: ${SDKROOT:-по умолчанию}"

rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

SRC=(Sources/Tidy/*.swift)
BINS=()
for ARCH in arm64 x86_64; do
  echo "→ Собираю для $ARCH…"
  if swiftc -O -swift-version 5 -parse-as-library -module-name Tidy \
       -target "$ARCH-apple-macos$MIN" "${SRC[@]}" -o "$OUT/bin-$ARCH"; then
    BINS+=("$OUT/bin-$ARCH")
  else
    echo "  ! Не собралось для $ARCH"
    [ "$ARCH" = arm64 ] && exit 1
  fi
done

if [ ${#BINS[@]} -gt 1 ]; then
  lipo -create "${BINS[@]}" -output "$APP/Contents/MacOS/Murr"
else
  cp "${BINS[0]}" "$APP/Contents/MacOS/Murr"
fi
rm -f "$OUT"/bin-arm64 "$OUT"/bin-x86_64

sed "s/__VERSION__/$VERSION/g" Resources/Info.plist > "$APP/Contents/Info.plist"
cp Resources/Murr.icns "$APP/Contents/Resources/Murr.icns"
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

if [ "${TIDY_LEGACY_ZIP:-0}" = 1 ]; then
  rm -rf "$OUT/legacy"; mkdir -p "$OUT/legacy"; ditto "$APP" "$OUT/legacy/Tidy.app"
  ditto -c -k --keepParent "$OUT/legacy/Tidy.app" "$OUT/Murr-$VERSION.zip"; rm -rf "$OUT/legacy"
else
  ditto -c -k --keepParent "$APP" "$OUT/Murr-$VERSION.zip"
fi
echo "✓ Готово: $APP  и  $OUT/Murr-$VERSION.zip"
lipo -archs "$APP/Contents/MacOS/Murr"
