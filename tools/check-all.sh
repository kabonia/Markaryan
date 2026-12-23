#!/bin/bash
# Вся проверка на Linux одной командой: файл проекта (читается ли в Xcode), типы до SIL (отладка и выпуск), старый компилятор, тесты приложения, переводы, сервер.
# Компиляторы — SWIFTC (6.4.4) и SWIFTC_OLD (6.2.4); нет их — скачает с swift.org в ~/.cache/swift (3,5 ГБ, один раз).
# Итог — build/check/итог.txt. Части можно выбрать: check-all.sh project deep release heavy tests server (по умолчанию — все).
cd "$(dirname "$0")/.." || exit 2
out=build/check; mkdir -p "$out"; box="$HOME/.cache/swift"; mkdir -p "$box"
get() { # версия папка
  [ -x "$box/$2/usr/bin/swiftc" ] && return
  local url="https://download.swift.org/swift-$1-release/ubuntu2404/swift-$1-RELEASE/swift-$1-RELEASE-ubuntu24.04.tar.gz"
  mkdir -p "$box/$2" && curl -fsSL --retry 5 "$url" | tar xz -C "$box/$2" --strip-components=1 || { echo "Не скачался Swift $1"; exit 2; }
}
[ -n "$SWIFTC" ] || { get 6.4.4 new; export SWIFTC="$box/new/usr/bin/swiftc"; }
[ -n "$SWIFTC_OLD" ] || { get 6.2.4 old; export SWIFTC_OLD="$box/old/usr/bin/swiftc"; }
export PATH="$(dirname "$SWIFTC"):$PATH"
parts=${*:-project deep release heavy tests server}
: > "$out/итог.txt"; echo "$(git log -1 --format='%h %s')" >> "$out/итог.txt"
step() { # имя, команда…
  local name=$1 start=$SECONDS code; shift
  "$@" > "$out/$name.log" 2>&1; code=$?
  echo "$([ $code = 0 ] && echo ок || echo КРАСНОЕ) $name, $((SECONDS - start)) с: $(grep -vE '^\s*$' "$out/$name.log" | tail -1 | cut -c1-240)" | tee -a "$out/итог.txt"
}
for part in $parts; do
  case $part in
    project) step project python3 tools/pbxcheck.py Markaryan.xcodeproj/project.pbxproj ;;
    deep) step deep bash tools/typecheck/run.sh --deep ;;
    release) step release bash tools/typecheck/run.sh --deep --release ;;
    heavy) step heavy bash tools/typecheck/run.sh --heavy ;;
    tests) step tests python3 tools/check-tests.py ;;
    server) step server bash -c 'cd server && node --test test/*.test.js 2>&1 | grep -E "^(#|ℹ|not ok|✖)" | tail -60; exit ${PIPESTATUS[0]}' ;;
  esac
done
echo "ГОТОВО" >> "$out/итог.txt"
grep -q КРАСНОЕ "$out/итог.txt" && exit 1 || exit 0
