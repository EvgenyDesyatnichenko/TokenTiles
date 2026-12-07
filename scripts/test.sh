#!/usr/bin/env bash
# Изолированные проверки на синтетических данных (приёмка 01–05). Реальные журналы не читаются.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$PWD
TARGET=arm64-apple-macos26.0
SDK=$(xcrun --sdk macosx --show-sdk-path)
SWIFTC=$(xcrun --find swiftc); CLANG=$(xcrun --find clang)
T=$(mktemp -d "${TMPDIR:-/tmp}/tokentiles-tests.XXXXXX")
trap 'rm -rf "$T"' EXIT
source scripts/zstd.sh
build_zstd "$T/zstd" >/dev/null

"$CLANG" -target "$TARGET" -isysroot "$SDK" -O2 -I"$ZSTD_INC" -c TokenTiles/zreader.c -o "$T/zreader.o"
COMMON=(-target "$TARGET" -sdk "$SDK" -import-objc-header TokenTiles/zreader.h -Xcc -I"$ZSTD_INC")
"$SWIFTC" "${COMMON[@]}" TokenTiles/fixture/main.swift TokenTiles/Usage.swift TokenTiles/Quotas.swift \
  "$T/zreader.o" "$ZSTD_LIB" -o "$T/usage-tests"
"$SWIFTC" "${COMMON[@]}" TokenTiles/quota-tests/main.swift TokenTiles/Quotas.swift TokenTiles/ClaudeResponse.swift \
  "$T/zreader.o" "$ZSTD_LIB" -o "$T/quota-tests"
"$SWIFTC" -O -target "$TARGET" -sdk "$SDK" TokenTiles/helper/main.swift TokenTiles/Quotas.swift -o "$T/TokenTilesMeter"

echo "== 01–03 подсчёт, шкала, календарь"; "$T/usage-tests" "$ROOT/TokenTiles/fixture"
echo "== 04–05 квоты и интеграция";      "$T/quota-tests" "$T" "$T/TokenTilesMeter"

echo "== 05 одновременные записи helper (40 процессов, путь с пробелами)"
H="$T/Home With Spaces"; HELPER="$H/Library/Application Support/TokenTiles/TokenTilesMeter"
mkdir -p "$(dirname "$HELPER")" "$H/.claude"; cp "$T/TokenTilesMeter" "$HELPER"
printf '{"statusLine":{"type":"command","command":"%s --claude-meter"}}' "'$HELPER'" > "$H/.claude/settings.json"
for i in $(seq 1 40); do
  w=$([[ $((i % 2)) == 0 ]] && echo five_hour || echo seven_day)
  printf '{"model":{"display_name":"Opus"},"rate_limits":{"%s":{"used_percentage":%d,"resets_at":4102444800}}}' "$w" "$i" \
    | TOKENTILES_HOME="$H" "$HELPER" --claude-meter > "$T/out.$i" &
done
wait
CACHE="$H/Library/Caches/studio.tokentiles.desktop/claude.json"
plutil -convert xml1 -o /dev/null "$CACHE" || { echo "FAIL: кэш повреждён"; exit 1; }
[[ $(plutil -extract 0.minutes raw "$CACHE") == 300 && $(plutil -extract 1.minutes raw "$CACHE") == 10080 ]] || { echo "FAIL: окна в кэше"; cat "$CACHE"; exit 1; }
grep -qx Opus "$T/out.1" || { echo "FAIL: helper не вывел строку состояния"; exit 1; }
echo "PASS: 40 parallel helper writes keep a valid cache with both windows; status line printed"
