#!/bin/bash
# Проверка нового каркаса на своём Mac одной командой: собрать, снять 25 экранов днём и вечером, отправить снимки в ветку
# ui-shots-frame. Не вышло отправить — складывает их в snimki.zip на рабочем столе. Ничего не выпускает и в TestFlight не загружает.
cd "$(dirname "$0")/.." || exit 1
# Без сохранённого входа в GitHub не ждать имя и пароль, а сразу положить снимки на рабочий стол.
export GIT_TERMINAL_PROMPT=0
echo "Собираю приложение и снимаю экраны. Это 15–25 минут. Окно и крышку Mac не закрывайте."
PUSH=ui-shots-frame bash tools/mac-shots.sh nav-selftest@40 splash@1 maket-home maket-design maket-money maket-works search \
  objects-sheet add-room price-question repair-path passport maket-a2-home maket-a2-design maket-a2-money maket-a2-works \
  maket-a2-search maket-a2-objects maket-a2-add-room maket-a2-room maket-a2-flat maket-a2-path maket-a2-price maket-a2-passport billing
code=$?
shots=$(find build/mac/shots -name '*.jpg' 2>/dev/null | wc -l | tr -d ' ')
echo; echo "=============================="
if [ "$shots" -gt 0 ] && [ $code -eq 0 ]; then
  echo "ГОТОВО. Снимков: $shots, они отправлены. Больше ничего делать не нужно."
elif [ "$shots" -gt 0 ]; then
  rm -f "$HOME/Desktop/snimki.zip"
  ditto -c -k --keepParent build/mac/shots "$HOME/Desktop/snimki.zip"
  echo "СНИМКИ ГОТОВЫ ($shots), но сами не отправились."
  echo "На рабочем столе лежит файл snimki.zip — пришлите его в чат."
  open -R "$HOME/Desktop/snimki.zip" 2>/dev/null
else
  echo "НЕ ПОЛУЧИЛОСЬ. Пришлите в чат то, что написано выше и ниже (можно фото экрана):"
  grep -E "error:" build/mac/shots-build.log 2>/dev/null | sort -u | head -40
fi
exit $code
