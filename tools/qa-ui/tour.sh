#!/bin/bash
# Один проход UI‑теста (tools/qa-ui) по приложению на симуляторе: CPU приложения и главного потока раз в секунду,
# стеки (первые 6 с каждого запуска, зависания главного потока дольше 2 с, простой на главной по запросу теста,
# загрузка >85 % шесть секунд подряд), отчёты о вылетах, замеры изнутри приложения (QAPerf) и сводки.
#   tour.sh <путь к .app> <папка итогов> [тест, например test1FirstLaunch — только он]
# DIAG=0 — без стеков: профилировщик `sample`, подключённый к процессу, сам замедляет загрузку библиотек (dyld ждёт
# его на каждой) и держит блокировку загрузчика — запуск и первые переходы под ним медленнее. Время для сравнения
# честнее мерить без него, стеки — отдельным проходом.
# Нужны: UDID (загруженный симулятор), собранный тест (ddqa, build-for-testing). Приложение ставится заново —
# первый запуск каждого прохода холодный.
set -u
APP="$1"; OUT="$2"; ONLY="${3:-}"; DIAG="${DIAG:-1}"
HERE="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$OUT"
BID=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")
EXE=$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$APP/Info.plist")
echo "BID=$BID EXE=$EXE OUT=$OUT ONLY=${ONLY:-все} DIAG=$DIAG $(date -u +%H:%M:%S)"
xcrun simctl terminate "$UDID" "$BID" 2>/dev/null || true
xcrun simctl uninstall "$UDID" "$BID" 2>/dev/null || true
xcrun simctl install "$UDID" "$APP"
xcrun simctl privacy "$UDID" grant all "$BID" || true
ls ~/Library/Logs/DiagnosticReports > "$OUT/.before-reports" 2>/dev/null || true
xcrun simctl spawn "$UDID" log stream --style compact --level error \
  --predicate "process == \"$EXE\"" > "$OUT/log-errors.txt" 2>&1 &
LOGPID=$!
# Журнал замеров приложения (QAPerf, аргумент -qaPerf YES): по «hang-start» — стек, пока главный поток висит.
PERF="$(xcrun simctl get_app_container "$UDID" "$BID" data 2>/dev/null)/tmp/qa-perf.log"
(
  hot=0; samples=0; seen=""; starts=0; hangs=0; hangsamples=0
  while true; do
    PID=$(pgrep -f "$EXE.app/$EXE" | head -1)
    # Новый процесс — стек за первые 6 с запуска (до трёх запусков): заставка и сборка главной.
    if [ "$DIAG" = 1 ] && [ -n "$PID" ] && [ "$PID" != "$seen" ] && [ $starts -lt 3 ]; then
      seen="$PID"; starts=$((starts+1))
      sample "$PID" 6 -file "$OUT/launch-sample-$starts.txt" >/dev/null 2>&1 &
    fi
    n=$(grep -c "hang-start" "$PERF" 2>/dev/null || true); n=${n:-0}
    if [ "$DIAG" = 1 ] && [ -n "$PID" ] && [ "$n" -gt "$hangs" ] && [ $hangsamples -lt 16 ]; then
      hangs=$n; hangsamples=$((hangsamples+1))
      sample "$PID" 4 -file "$OUT/hang-sample-$hangsamples.txt" >/dev/null 2>&1 &
    fi
    # Тест просит стек (файл sample-request-<имя>): sample на 8 с (пробы *-probe — 20 с), например в простое на главной.
    for req in "$OUT"/sample-request-*; do
      [ -f "$req" ] || continue
      name="${req##*/sample-request-}"; rm -f "$req"
      secs=8; case "$name" in *-probe) secs=20;; esac
      [ "$DIAG" = 1 ] && [ -n "$PID" ] && sample "$PID" $secs -file "$OUT/idle-sample-$name.txt" >/dev/null 2>&1 &
      # Тест ждёт этот файл и только потом действует: стек не опаздывает к началу шага.
      touch "$OUT/sample-ack-$name"
    done
    if [ -n "$PID" ]; then
      CPU=$(ps -o %cpu= -p "$PID" | tr -d ' '); RSS=$(ps -o rss= -p "$PID" | tr -d ' ')
      # Главный поток отдельно (первая строка потоков ps -M): работа интерфейса отдельно от фоновой.
      MAIN=$(ps -M -p "$PID" 2>/dev/null | awk 'NR==2{print $4}')
      echo "$(date +%s) ${CPU:-0} ${RSS:-0} $PID ${MAIN:-0}" >> "$OUT/cpu.tsv"
      if [ "${CPU%.*}" -gt 85 ] 2>/dev/null; then hot=$((hot+1)); else hot=0; fi
      if [ "$DIAG" = 1 ] && [ $hot -ge 6 ] && [ $samples -lt 4 ]; then
        samples=$((samples+1)); hot=0
        # В фоне: sample с разбором символов длится 5–10 с, петля не должна стоять.
        sample "$PID" 3 -file "$OUT/sample-$(date +%s).txt" >/dev/null 2>&1 &
      fi
    else
      echo "$(date +%s) - - -" >> "$OUT/cpu.tsv"
    fi
    sleep 1
  done
) &
CPUPID=$!
FILTER=()
[ -n "$ONLY" ] && FILTER=(-only-testing:"QAUITests/LaunchTourTests/$ONLY")
TEST_RUNNER_QA_OUT="$OUT" TEST_RUNNER_QA_BID="$BID" xcodebuild test-without-building \
  -project "$HERE/QAUI.xcodeproj" -scheme QAUI -destination "id=$UDID" -derivedDataPath ddqa ${FILTER[@]+"${FILTER[@]}"} \
  -resultBundlePath "$OUT.xcresult" > "$OUT/.qa-test.log" 2>&1
echo "xcodebuild test exit: $?" | tee "$OUT/test-exit.txt"
kill $CPUPID $LOGPID 2>/dev/null || true
LOG="$OUT/.qa-test.log"
grep -E "QA-STEP|error:|failed|Failed|passed|XCTAssert|Test Case" "$LOG" | cut -c1-300 | head -200 > "$OUT/test-log.txt" || true
tail -40 "$LOG" >> "$OUT/test-log.txt"
# Действия XCUITest с отметками времени: ожидания «idle», касания — видно, где ждал сам тест.
grep -E "^ *t = |animations|Animation|QA-STEP|Timed out|error" "$LOG" | cut -c1-200 | head -6000 > "$OUT/xcuitest-log.txt" || true
# Прокрутка главной (XCTOSSignpostMetric): строки «measured [...]».
grep -E "measured \[|Scroll|Hitch" "$LOG" | cut -c1-300 > "$OUT/scroll.txt" || echo "нет данных" > "$OUT/scroll.txt"
C=$(xcrun simctl get_app_container "$UDID" "$BID" data 2>/dev/null || true)
[ -n "$C" ] && cp "$C/tmp/qa-perf.log" "$OUT/qa-perf.log" 2>/dev/null || echo "нет qa-perf.log" > "$OUT/qa-perf.log"
# Отчёты о вылетах, появившиеся за проход.
ls ~/Library/Logs/DiagnosticReports > "$OUT/.after-reports" 2>/dev/null || true
comm -13 <(sort "$OUT/.before-reports") <(sort "$OUT/.after-reports") | while read -r f; do
  [ -n "$f" ] && cp ~/Library/Logs/DiagnosticReports/"$f" "$OUT/crash-$f.txt"
done
python3 "$HERE/summarize.py" "$OUT"
# Стеки коротко (stacks.py): чем занят главный поток и на каком потоке горячие функции, с вызывающими. Пишется в
# stacks.txt и в журнал задания — на случай, если итоги не доедут в ветку.
SAMPLES=$(ls "$OUT"/launch-sample-*.txt "$OUT"/hang-sample-*.txt "$OUT"/idle-sample-*.txt "$OUT"/sample-*.txt 2>/dev/null)
if [ -n "$SAMPLES" ]; then
  # shellcheck disable=SC2086
  python3 "$HERE/stacks.py" $SAMPLES > "$OUT/stacks.txt" 2>&1 || true
  echo "===== СТЕКИ ($OUT)"; cat "$OUT/stacks.txt"
fi
for f in "$OUT"/*.png; do [ -f "$f" ] && sips -s format jpeg -s formatOptions 50 -Z 800 "$f" --out "${f%.png}.jpg" >/dev/null && rm "$f"; done
exit 0
