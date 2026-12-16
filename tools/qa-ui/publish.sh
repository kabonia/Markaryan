#!/bin/bash
# Итоги — в ветку итогов (целиком, с заменой): снимки .jpg, сводки .txt/.tsv, журналы .log.
#   publish.sh <папка итогов> <ветка>
# Нужны GH_TOKEN и GITHUB_REPOSITORY. Зовётся после каждого прохода, а не только в конце: токен задания к концу
# долгого прогона (2 ч+) может уже не пускать. Ошибка пуша не валит задание — итоги остаются в журнале и артефакте.
set -u
SRC="$1"; TARGET="$2"
TMP=$(mktemp -d)
(cd "$SRC" && find . -type f \( -name '*.jpg' -o -name '*.txt' -o -name '*.tsv' -o -name '*.log' \) ! -name '.*' \
  ! -path '*.xcresult/*' -exec sh -c 'mkdir -p "$2/$(dirname "$1")" && cp "$1" "$2/$1"' _ {} "$TMP" \;)
cd "$TMP" || exit 0
git init -q && git checkout -q -b "$TARGET"
git config user.name "qa-launch"; git config user.email "qa-launch@users.noreply.github.com"
git add -A && git commit -qm "Проверка запуска и прохода по экранам ($(date -u +%H:%M) UTC)"
if git push -q -f "https://x-access-token:${GH_TOKEN}@github.com/${GITHUB_REPOSITORY}.git" "$TARGET"; then
  echo "итоги в ветке $TARGET ($(date -u +%H:%M) UTC)"
else
  echo "::warning::не удалось запушить итоги в $TARGET — они в журнале задания и в артефакте"
fi
cd / && rm -rf "$TMP"
exit 0
