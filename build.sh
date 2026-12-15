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

# Подпись «для себя» (ad-hoc): без учётки разработчика Apple. На другом Маке один раз нужно «Открыть всё равно».
codesign --force --deep --sign - "$APP"
codesign --verify --deep "$APP"

ditto -c -k --keepParent "$APP" "$OUT/Tidy-$VERSION.zip"
echo "✓ Готово: $APP  и  $OUT/Tidy-$VERSION.zip"
lipo -archs "$APP/Contents/MacOS/Tidy"
