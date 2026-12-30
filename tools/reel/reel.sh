#!/bin/bash
# reel.sh <путь .app> <итоговая ветка> <сценарии через пробел> — приложение само ведёт дубль, Mac пишет экран; каждый клип сразу в ветку
set -u
APP="$1"; PUSH="$2"; shift 2
HERE="$(cd "$(dirname "$0")" && pwd)"; RAW="$RUNNER_TEMP/raw"; OUT="$RUNNER_TEMP/out"; mkdir -p "$RAW" "$OUT"
limit() { local n=$1; shift; "$@" & local p=$!; ( sleep "$n"; kill -9 $p 2>/dev/null ) >/dev/null 2>&1 & local w=$!; wait $p 2>/dev/null; local r=$?; kill $w 2>/dev/null; wait $w 2>/dev/null; return $r; }
bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")
limit 180 xcrun simctl install "$UDID" "$APP"
for right in location camera photos photos-add microphone reminders; do limit 20 xcrun simctl privacy "$UDID" grant $right "$bundle" 2>/dev/null || true; done
limit 30 xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
limit 20 xcrun simctl ui "$UDID" appearance dark || true
data=$(xcrun simctl get_app_container "$UDID" "$bundle" data); mkdir -p "$data/Documents"; tsv="$data/Documents/reel.tsv"; go="$data/Documents/reel-go"
for _ in $(seq 60); do command -v ffmpeg >/dev/null && break; sleep 5; done
( cd "$OUT" && git init -q && git checkout -q -b "$PUSH" && git config user.name ui-shots && git config user.email ui-shots@users.noreply.github.com )
save() { ( cd "$OUT" && git add -A . && { git commit -q --amend -m "Съёмка студии" 2>/dev/null || git commit -q -m "Съёмка студии"; }; limit 120 git push -q -f "$PUSH_URL" "$PUSH" ); }
export SIMCTL_CHILD_REEL_JSON="$(cat "$HERE/shots.json")"
done_clips="${DONE:-}"; once=""; tries=0; set -- "$@" END
while [ "$1" != END ]; do
  route="$1"; crashed=""
  limit 20 xcrun simctl terminate "$UDID" "$bundle" 2>/dev/null || true
  : > "$tsv"; : > "$go"
  export SIMCTL_CHILD_REEL_DONE="$done_clips"
  limit 90 xcrun simctl launch "$UDID" "$bundle" -AppleLanguages "(ru)" -AppleLocale ru_RU -onboardingCompleted YES -screenshotRoute "evening:reel-$route" >/dev/null || echo "не открылся $route"
  i=1; idle=0; rec=""
  while [ $idle -lt 1200 ]; do
    # Приложение упало — запись закрыть и начать этот сценарий ещё раз (готовые клипы второй раз не снимаются).
    if [ $((idle % 50)) = 49 ] && ! pgrep -f "Markaryan.app/Markaryan" >/dev/null; then crashed=1; break; fi
    line=$(sed -n "${i}p" "$tsv" 2>/dev/null)
    if [ -z "$line" ]; then idle=$((idle+1)); sleep 0.2; continue; fi
    idle=0; i=$((i+1)); echo "$(date +%H:%M:%S) $line"; printf '%s\t%s\n' "$route" "$line" >> "$OUT/cues.tsv"
    kind=$(printf %s "$line" | cut -f1); name=$(printf %s "$line" | cut -f2); sec=$(printf %s "$line" | cut -f3)
    case "$kind" in
      ready)
        long=$sec; : > "$RAW/take.log"
        xcrun simctl io "$UDID" recordVideo --codec h264 --force "$RAW/take.mov" > "$RAW/take.log" 2>&1 & rec=$!
        for _ in $(seq 150); do grep -qi started "$RAW/take.log" 2>/dev/null && break; sleep 0.1; done
        sleep 0.5; printf %s "$name" > "$go" ;;
      done)
        kill -INT $rec 2>/dev/null; ( sleep 60; kill -9 $rec 2>/dev/null ) >/dev/null 2>&1 & w=$!; wait $rec 2>/dev/null; kill $w 2>/dev/null; rec=""
        ls -la "$RAW/take.mov"
        pid=$(pgrep -f "Markaryan.app/Markaryan" | head -1); [ -z "$pid" ] || kill -STOP "$pid"   # пока режем клип, приложение не занимает машину
        answer=again; limit 600 python3 "$HERE/reelcut.py" "$RAW/take.mov" "$long" 10 "$OUT/$name.mp4" >> "$OUT/probe.txt" 2>&1 && answer=next
        # Первый дубль — только прогрев (миниатюры каталога дорисовываются): AGAIN="chair".
        case " ${AGAIN:-} " in *" $name "*) case " $once " in *" $name "*) ;; *) once="$once $name"; answer=again ;; esac ;; esac
        [ $answer = next ] && done_clips="$done_clips $name"; tail -2 "$OUT/probe.txt"
        [ -z "$pid" ] || kill -CONT "$pid"
        printf %s $answer > "$go"; save ;;
      shot)
        limit 30 xcrun simctl io "$UDID" screenshot --type=png "$RAW/s.png" >/dev/null 2>&1 && limit 30 ffmpeg -v error -y -i "$RAW/s.png" -q:v 2 "$OUT/shot-$name.jpg"
        printf next > "$go" ;;
      end) break ;;
    esac
  done
  [ -z "$rec" ] || { kill -9 $rec 2>/dev/null; echo "$route: оборвался" >> "$OUT/probe.txt"; }
  [ $idle -lt 1200 ] || { echo "$route: тишина" >> "$OUT/probe.txt"; limit 30 xcrun simctl io "$UDID" screenshot --type=jpeg "$OUT/stuck-$route.jpg" >/dev/null 2>&1; }
  save
  if [ -n "$crashed" ] && [ $tries -lt 3 ]; then tries=$((tries+1)); echo "$route: упало, заход $tries" >> "$OUT/probe.txt"; continue; fi
  shift
done
for f in "$HOME"/Library/Logs/DiagnosticReports/Markaryan*; do [ -f "$f" ] && head -c 60000 "$f" > "$OUT/crash-$(basename "$f").txt"; done
save
