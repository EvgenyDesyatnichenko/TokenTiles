#!/bin/bash
# Двойной щелчок в Finder: тесты → сборка из чистой копии → проверка архива.
# Журнал пишется в build-log.txt рядом с этим файлом.
cd "$(dirname "$0")" || exit 1
SRC=$PWD
LOG="$SRC/build-log.txt"
run() {
  set -e
  echo "Token Tiles · сборка · $(date '+%d.%m.%Y %H:%M:%S')"
  sw_vers; echo "arch: $(uname -m)"
  echo "xcode-select: $(xcode-select -p)"
  CLEAN=$(mktemp -d "${TMPDIR:-/tmp}/TokenTiles clean.XXXXXX")
  # Чистая копия исходников: без build/, журналов и служебных файлов.
  rsync -a --exclude build --exclude build-log.txt --exclude .git --exclude '*.command' "$SRC/" "$CLEAN/src/"
  cd "$CLEAN/src"
  bash scripts/test.sh
  bash scripts/build.sh
  bash scripts/verify.sh build/TokenTiles-Mac.zip build/snapshots
  rm -rf "$SRC/build"; cp -R build "$SRC/build"
  echo "Результат: $SRC/build/TokenTiles-Mac.zip"
}
( run ) 2>&1 | tee "$LOG"
STATUS=${PIPESTATUS[0]}
echo "EXIT=$STATUS" | tee -a "$LOG"
echo; [[ $STATUS == 0 ]] && echo "✅ Готово. Окно можно закрыть." || echo "❌ Ошибка — подробности в build-log.txt. Окно можно закрыть."
