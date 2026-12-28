#!/bin/bash
# Съёмка для фильма: полные PNG и видео экранов. bash tools/film.sh <ветка> <файл со списком>
# Строка списка: имя маршрут секунд [spin delay dur | live delay dur | rec delay dur]
set -uo pipefail
cd "$(dirname "$0")/.."
OUT=build/film; rm -rf $OUT; mkdir -p $OUT
udid=$(xcrun simctl list devices available -j | python3 -c "
import json,sys
d=json.load(sys.stdin)['devices']
p=[x for r in sorted(d) if 'iOS' in r for x in d[r] if 'Pro' in x['name'] and 'Max' not in x['name'] and x['name'].startswith('iPhone')]
print(p[-1]['udid']); print(p[-1]['name'],file=sys.stderr)")
app="$APP"; bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")
xcrun simctl boot "$udid" 2>/dev/null || true; xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl install "$udid" "$app"
xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
for right in location camera photos microphone; do xcrun simctl privacy "$udid" grant "$right" "$bundle" 2>/dev/null || true; done
# Ни одна команда симулятора не должна держать съёмку вечно.
limit() { local n=$1; shift; "$@" & local p=$!; ( sleep "$n"; kill -9 $p 2>/dev/null ) & local w=$!; wait $p 2>/dev/null; local r=$?; kill $w 2>/dev/null; wait $w 2>/dev/null; return $r; }
while read -r name route wait kind arg delay dur; do
  case "$name" in ''|'#'*) continue ;; esac
  limit 20 xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
  data=$(xcrun simctl get_app_container "$udid" "$bundle" data 2>/dev/null || true)
  [ -z "$data" ] || rm -f "$data/Documents/shot-ready" "$data/Documents/film-ready"
  extra=(-film YES)
  case "${kind:-}" in spin) extra+=(-filmSpin "$arg" -filmDelay "$delay") ;; clean) extra+=(-filmSpin "$arg" -filmDelay "$delay" -filmClean YES) ;; live) extra+=(-filmLive YES -filmDelay "$delay") ;; esac
  limit 60 xcrun simctl launch "$udid" "$bundle" -AppleLanguages "(ru)" -AppleLocale ru_RU -onboardingCompleted YES "${extra[@]}" -screenshotRoute "$route" >/dev/null || { echo "не открылся $route"; continue; }
  [ -n "$data" ] || data=$(xcrun simctl get_app_container "$udid" "$bundle" data 2>/dev/null || true)
  for _ in $(seq 100); do [ -f "$data/Documents/shot-ready" ] && break; sleep 0.5; done
  if [ -n "${kind:-}" ]; then
    case "$kind" in rec) sleep "$delay" ;; spin|clean) for _ in $(seq 280); do [ -f "$data/Documents/film-ready" ] && break; sleep 0.25; done ;; esac
    # Запись начинается не сразу: ждём её слова, потом считаем секунды.
    xcrun simctl io "$udid" recordVideo --codec h264 --force "$OUT/$name.mp4" > "$OUT/$name.log" 2>&1 & rec=$!
    for _ in $(seq 100); do grep -q started "$OUT/$name.log" 2>/dev/null && break; sleep 0.2; done
    sleep "$dur"; kill -INT $rec; ( sleep 90; kill -9 $rec 2>/dev/null ) & w=$!; wait $rec 2>/dev/null; kill $w 2>/dev/null; rm -f "$OUT/$name.log"
    echo "$(date +%H:%M:%S) видео $name $(du -h "$OUT/$name.mp4" | cut -f1)"
  else
    sleep "$wait"
    limit 30 xcrun simctl io "$udid" screenshot --type=png "$OUT/$name.png" >/dev/null 2>&1 || echo "не снялся $name"
    echo "$(date +%H:%M:%S) $name"
  fi
done 3<&0 < "$2"
xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
tmp=$(mktemp -d); cp $OUT/* "$tmp"/
# GitHub не берёт файлы больше 100 МБ.
for f in $(find "$tmp" -size +90M); do split -b 80m "$f" "$f.part"; rm "$f"; done
( cd "$tmp" && git init -q && git checkout -q -b "$1" && git add . && git -c user.name=ui-shots -c user.email=ui-shots@users.noreply.github.com commit -q -m "Кадры фильма" && git push -q -f "$PUSH_URL" "$1" )
