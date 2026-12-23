#!/bin/bash
# Проверка нового каркаса на своём Mac одной командой: собрать, снять экраны из tools/frame-check.routes днём и вечером, отправить
# снимки в ветку ui-shots-frame. Не вышло отправить — складывает их по три в папку «Снимки СтройПлан» на рабочем столе. Ничего не выпускает и в TestFlight не загружает.
cd "$(dirname "$0")/.." || exit 1
# Без сохранённого входа в GitHub не ждать имя и пароль, а сразу положить снимки на рабочий стол.
export GIT_TERMINAL_PROMPT=0
echo "Собираю приложение и снимаю экраны. Это 15–25 минут. Окно и крышку Mac не закрывайте."
# Что снимать, задаёт tools/frame-check.routes: одна и та же строка в Терминале подходит для любой проверки.
routes=$(grep -v '^#' tools/frame-check.routes | tr '\n' ' ')
PUSH=ui-shots-frame bash tools/mac-shots.sh $routes
code=$?
shots=$(find build/mac/shots -name '*.jpg' 2>/dev/null | wc -l | tr -d ' ')
echo; echo "=============================="
for list in build/mac/shots/падения.txt build/mac/shots/*-nav-selftest.txt; do
  [ -f "$list" ] || continue
  echo "$(basename "$list" .txt):"; grep -E 'УПАЛО|НЕТ|ГОТОВО' "$list" || tail -3 "$list"; echo
done
if [ "$shots" -gt 0 ] && [ $code -eq 0 ]; then
  echo "ГОТОВО. Снимков: $shots, они отправлены. Больше ничего делать не нужно."
elif [ "$shots" -gt 0 ]; then
  # Свои листы — в своей папке: чужих файлов на рабочем столе не трогаем.
  sheets="$HOME/Desktop/Снимки СтройПлан"
  mkdir -p "$sheets"; rm -f "$sheets"/[0-9][0-9].jpg
  if xcrun swift tools/mac-sheets.swift "$sheets" build/mac/shots/day/*.jpg build/mac/shots/evening/*.jpg 2> build/mac/sheets.log; then
    echo "СНИМКИ ГОТОВЫ. На рабочем столе открылась папка «Снимки СтройПлан»."
    echo "Выделите в ней всё (Cmd+A), перетащите в чат и отправьте. Не больше 20 картинок за раз."
    open "$sheets" 2>/dev/null
  else
    rm -f "$HOME/Desktop/snimki.zip"
    ditto -c -k --keepParent build/mac/shots "$HOME/Desktop/snimki.zip"
    echo "СНИМКИ ГОТОВЫ ($shots). На рабочем столе лежит snimki.zip: откройте его двойным щелчком и пришлите картинки в чат."
    open -R "$HOME/Desktop/snimki.zip" 2>/dev/null
  fi
  [ ! -s build/mac/shots/падения.txt ] || echo "Ещё пришлите строки «УПАЛО», они выше."
else
  echo "НЕ ПОЛУЧИЛОСЬ. Пришлите в чат то, что написано выше и ниже (можно фото экрана):"
  grep -E "error:" build/mac/shots-build.log 2>/dev/null | sort -u | head -40
fi
exit $code
