# Подключается из build.sh и test.sh. Собирает статическую libzstd (только декодер)
# из third_party/zstd-1.5.7 под arm64-apple-macos26.0. ZSTD_PREFIX=… — взять внешнюю сборку.
# Ожидает переменные: ROOT TARGET SDK CLANG; задаёт ZSTD_INC и ZSTD_LIB.
build_zstd() {
  local dir=$1
  if [[ -n ${ZSTD_PREFIX:-} ]]; then
    ZSTD_INC=$ZSTD_PREFIX/include; ZSTD_LIB=$ZSTD_PREFIX/lib/libzstd.a
    [[ -f $ZSTD_INC/zstd.h && -f $ZSTD_LIB ]] || { echo "ОШИБКА: в $ZSTD_PREFIX нет include/zstd.h и lib/libzstd.a" >&2; return 1; }
    echo "zstd: внешняя статическая библиотека $ZSTD_LIB"
    return 0
  fi
  local src=$ROOT/third_party/zstd-1.5.7/lib
  mkdir -p "$dir"
  for c in "$src"/common/*.c "$src"/decompress/*.c; do
    "$CLANG" -target "$TARGET" -isysroot "$SDK" -O2 -DZSTD_DISABLE_ASM -DXXH_NAMESPACE=ZSTD_ \
      -ffile-prefix-map="$ROOT=." -c "$c" -o "$dir/$(basename "${c%.c}").o"
  done
  rm -f "$dir/libzstd.a"; ar rcs "$dir/libzstd.a" "$dir"/*.o
  ZSTD_INC=$src; ZSTD_LIB=$dir/libzstd.a
  echo "zstd 1.5.7 (встроенный декодер, статически): $ZSTD_LIB"
}
