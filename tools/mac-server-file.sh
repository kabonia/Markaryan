#!/bin/bash
# Находит на этом Mac настоящий Markaryan/AIServer.plist (адрес сервера и токен приложения) и кладёт его в эту папку проекта.
#   bash tools/mac-server-file.sh
# Из всех копий берётся самая новая, которой отвечает сервер. Прежние копии не меняются, токен на экран не выводится.
set -u
cd "$(dirname "$0")/.." || exit 1
target=Markaryan/AIServer.plist
value() { /usr/libexec/PlistBuddy -c "Print :$1" "$2" 2>/dev/null || true; }
# Код ответа сервера на адрес и токен из файла; токен идёт через ввод, а не в строке команды.
answer() {
  local url token
  url=$(value AI_SERVER_URL "$1"); token=$(value APP_TOKEN "$1")
  case "$url" in https://*) ;; *) echo адрес; return ;; esac
  case "$url" in *example*) echo адрес; return ;; esac
  printf 'header = "X-App-Token: %s"\n' "$token" \
    | curl -sS -m 10 -o /dev/null -w '%{http_code}' -K - -H 'X-Install-ID: mac-check-00000000' "${url%/}/v1/ai/capabilities" 2>/dev/null || true
}
if [ -f "$target" ] && [ "$(answer "$target")" = 200 ]; then echo "ГОТОВО: файл уже на месте, сервер отвечает."; exit 0; fi

list=$(mktemp); seen=$(mktemp); trap 'rm -f "$list" "$seen"' EXIT
mdfind -name AIServer.plist 2>/dev/null | while IFS= read -r file; do
  case "$file" in */Markaryan/AIServer.plist) [ -f "$file" ] && stat -f '%m %N' "$file" ;; esac
done | sort -rn > "$list"
echo "Нашёл копий: $(grep -c . "$list"). Проверяю, какой отвечает сервер…"
last=""
while IFS= read -r row; do
  file="${row#* }"
  # Одинаковые копии спрашиваем один раз.
  sum=$(printf '%s|%s' "$(value AI_SERVER_URL "$file")" "$(value APP_TOKEN "$file")" | shasum | cut -c1-40)
  grep -q "$sum" "$seen" && continue
  echo "$sum" >> "$seen"
  code=$(answer "$file"); last="$last $code"
  [ "$code" = 200 ] || continue
  cp "$file" "$target" || { echo "СТОП: не скопировался файл."; exit 1; }
  # Ключ ИИ живёт только на сервере: в приложение он попасть не должен.
  /usr/libexec/PlistBuddy -c 'Set :OPENROUTER_API_KEY ""' "$target" 2>/dev/null || true
  echo "ГОТОВО: взял копию из «$(dirname "$(dirname "$file")")», сервер $(value AI_SERVER_URL "$target") отвечает."
  exit 0
done < "$list"
echo "НЕ НАШЁЛ подходящий файл. Пришлите мне эту строку: ответы —${last:- нет}"
exit 1
