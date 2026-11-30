#!/usr/bin/env bash
# Проверка распакованного архива: подпись, архитектура, зависимости, Info.plist, отрисовка карточек.
# Использование: scripts/verify.sh build/TokenTiles-Mac.zip [папка для снимков]
set -euo pipefail
ZIP=${1:?путь к TokenTiles-Mac.zip}
SNAP=${2:-$(dirname "$ZIP")/snapshots}
T=$(mktemp -d "${TMPDIR:-/tmp}/tokentiles-verify.XXXXXX")
trap 'rm -rf "$T"' EXIT
ok() { printf 'PASS: %s\n' "$*"; }
bad() { printf 'FAIL: %s\n' "$*"; exit 1; }

ditto -x -k "$ZIP" "$T"
APP="$T/TokenTiles.app"; BIN="$APP/Contents/MacOS/TokenTiles"; HELPER="$APP/Contents/Resources/TokenTilesMeter"
[[ -x $BIN && -x $HELPER && -f $APP/Contents/Resources/Zstandard-LICENSE.txt ]] && ok "состав .app" || bad "состав .app"

codesign --verify --deep --strict --verbose=2 "$APP" 2>&1 | sed 's/^/  /'
SIG=$(codesign -dv "$APP" 2>&1)
if grep -q 'Signature=adhoc' <<<"$SIG"; then ok "подпись: ad-hoc (личная сборка, без Developer ID и notarization)"
else ok "подпись: $(grep -m1 '^Authority=' <<<"$SIG")"; fi
codesign --verify --strict "$HELPER" && ok "вложенный helper подписан"

for f in "$BIN" "$HELPER"; do
  [[ $(lipo -archs "$f") == arm64 ]] || bad "$(basename "$f"): архитектура $(lipo -archs "$f")"
  MINOS=$(vtool -show-build "$f" | awk '/minos/ {print $2; exit}')
  [[ $MINOS == 26.0 ]] || bad "$(basename "$f"): minos $MINOS"
  DEPS=$(otool -L "$f" | tail -n +2 | awk '{print $1}')
  if grep -vE '^(/usr/lib/|/System/Library/)' <<<"$DEPS" | grep -q .; then bad "$(basename "$f"): сторонние зависимости: $DEPS"; fi
  if grep -qiE 'zstd|homebrew|/Users/|/opt/' <<<"$DEPS"; then bad "$(basename "$f"): локальные пути в зависимостях"; fi
  ok "$(basename "$f"): arm64, minos 26.0, только системные библиотеки"
done
if strings -a "$BIN" "$HELPER" | grep -qE '/Users/[^/]+/|/opt/homebrew/'; then bad "в бинарниках остались локальные пути сборки"; else ok "нет локальных путей сборки в бинарниках"; fi

P="$APP/Contents/Info.plist"
[[ $(plutil -extract CFBundleIdentifier raw "$P") == studio.tokentiles.desktop ]] || bad "bundle ID"
[[ $(plutil -extract LSUIElement raw "$P") == true ]] || bad "LSUIElement"
BUILD=$(plutil -extract CFBundleVersion raw "$P"); [[ ${BUILD%%.*} -gt 6 ]] || bad "номер сборки $BUILD не больше 6"
REPO=$(plutil -extract TokenTilesUpdateRepo raw "$P" 2>/dev/null || true); [[ -n $REPO ]] && ok "автообновление из GitHub Releases: $REPO" || bad "нет TokenTilesUpdateRepo"
ok "Info.plist: studio.tokentiles.desktop, LSUIElement, $(plutil -extract CFBundleShortVersionString raw "$P") ($BUILD)"

H="$T/home"; mkdir -p "$H/.claude"
OUT=$(printf '{"model":{"display_name":"Opus"}}' | TOKENTILES_HOME="$H" "$HELPER" --claude-meter)
[[ $OUT == Opus ]] && ok "helper из архива отвечает на --claude-meter" || bad "helper: '$OUT'"
TOKENTILES_HOME="$H" "$BIN" --check | sed 's/^/  /'
"$BIN" --snapshot "$SNAP"
SPCTL=$(spctl -a -vv "$APP" 2>&1 || true); echo "  Gatekeeper: ${SPCTL//$'\n'/ | }"
echo "Все проверки архива пройдены: $ZIP"
