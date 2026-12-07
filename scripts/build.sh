#!/usr/bin/env bash
# Воспроизводимая сборка TokenTiles.app и TokenTiles-Mac.zip из чистого checkout.
#
# Переменные окружения (все необязательны):
#   SIGN_IDENTITY  "-" (по умолчанию) — ad-hoc; иначе имя сертификата "Developer ID Application: …"
#   ZSTD_PREFIX    внешний zstd (include/zstd.h, lib/libzstd.a); по умолчанию — встроенный third_party/zstd-1.5.7
#   OUT            папка результата (по умолчанию ./build)
#   BUILD_OVERRIDE номер сборки вместо BUILD_NUMBER (CI: <BUILD_NUMBER>.<номер запуска>)
#   UPDATE_REPO    owner/repo для автообновления из GitHub Releases
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
VERSION=$(tr -d '[:space:]' < VERSION)
BUILD=${BUILD_OVERRIDE:-$(tr -d '[:space:]' < BUILD_NUMBER)}
UPDATE_REPO=${UPDATE_REPO:-${GITHUB_REPOSITORY:-EvgenyDesyatnichenko/TokenTiles}}
TARGET=arm64-apple-macos26.0
OUT=${OUT:-$ROOT/build}
SIGN_IDENTITY=${SIGN_IDENTITY:--}
BUNDLE_ID=studio.tokentiles.desktop

say() { printf '\n== %s\n' "$*"; }
fail() { printf 'ОШИБКА: %s\n' "$*" >&2; exit 1; }

[[ $(uname -s) == Darwin ]] || fail "сборка выполняется на macOS"
command -v xcrun >/dev/null || fail "нужны Xcode Command Line Tools (xcode-select --install)"

say "SDK"
SDK=$(xcrun --sdk macosx --show-sdk-path)
SDK_VERSION=$(xcrun --sdk macosx --show-sdk-version)
[[ ${SDK_VERSION%%.*} -ge 26 ]] || fail "нужен macOS SDK 26 или новее, найден $SDK_VERSION"
SWIFTC=$(xcrun --find swiftc); CLANG=$(xcrun --find clang)
echo "SDK $SDK_VERSION: $SDK"
"$SWIFTC" --version 2>&1 | head -1

say "zstd"
source scripts/zstd.sh
rm -rf "$OUT"; mkdir -p "$OUT/obj"
build_zstd "$OUT/obj/zstd"
lipo "$ZSTD_LIB" -verify_arch arm64 || fail "libzstd.a без arm64"

say "Компиляция $VERSION ($BUILD) для $TARGET"
MAP=(-file-prefix-map "$ROOT=.")
"$CLANG" -target "$TARGET" -isysroot "$SDK" -O2 -Wall -Werror -ffile-prefix-map="$ROOT=." \
  -I"$ZSTD_INC" -c TokenTiles/zreader.c -o "$OUT/obj/zreader.o"
"$SWIFTC" -O -target "$TARGET" -sdk "$SDK" "${MAP[@]}" \
  -import-objc-header TokenTiles/zreader.h -Xcc -I"$ZSTD_INC" \
  TokenTiles/main.swift TokenTiles/Usage.swift TokenTiles/Quotas.swift TokenTiles/Update.swift TokenTiles/ClaudeResponse.swift \
  "$OUT/obj/zreader.o" "$ZSTD_LIB" -o "$OUT/obj/TokenTiles"
"$SWIFTC" -O -target "$TARGET" -sdk "$SDK" "${MAP[@]}" \
  TokenTiles/helper/main.swift TokenTiles/Quotas.swift -o "$OUT/obj/TokenTilesMeter"

say "Структура .app"
APP="$OUT/TokenTiles.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$OUT/obj/TokenTiles" "$APP/Contents/MacOS/TokenTiles"
cp "$OUT/obj/TokenTilesMeter" "$APP/Contents/Resources/TokenTilesMeter"
cp third_party/Zstandard-LICENSE.txt "$APP/Contents/Resources/Zstandard-LICENSE.txt"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>ru</string>
	<key>CFBundleExecutable</key>
	<string>TokenTiles</string>
	<key>CFBundleIdentifier</key>
	<string>$BUNDLE_ID</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>Token Tiles</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$VERSION</string>
	<key>CFBundleVersion</key>
	<string>$BUILD</string>
	<key>LSMinimumSystemVersion</key>
	<string>26.0</string>
	<key>LSUIElement</key>
	<true/>
	<key>TokenTilesUpdateRepo</key>
	<string>$UPDATE_REPO</string>
</dict>
</plist>
PLIST
plutil -lint "$APP/Contents/Info.plist"

say "Подпись ($( [[ $SIGN_IDENTITY == - ]] && echo ad-hoc || echo "$SIGN_IDENTITY" ))"
SIGN=(codesign --force --sign "$SIGN_IDENTITY" --options runtime)
[[ $SIGN_IDENTITY == - ]] || SIGN+=(--timestamp)
"${SIGN[@]}" --identifier "$BUNDLE_ID.meter" "$APP/Contents/Resources/TokenTilesMeter"   # сначала вложенный helper
"${SIGN[@]}" "$APP"                                                                       # затем приложение
codesign --verify --deep --strict --verbose=2 "$APP"

say "Архив"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/TokenTiles-Mac.zip"
(cd "$OUT" && shasum -a 256 TokenTiles-Mac.zip > TokenTiles-Mac.zip.sha256)
printf '%s %s\n' "$VERSION" "$BUILD" > "$OUT/build.txt"   # для автообновления
cat "$OUT/TokenTiles-Mac.zip.sha256"
echo "Готово: $OUT/TokenTiles-Mac.zip"
