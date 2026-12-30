#!/bin/bash
# reels.sh <путь .app> <итоговая ветка> <тесты через пробел> — каждый дубль: запись экрана + настоящие касания
set -u
APP="$1"; PUSH="$2"; shift 2
HERE="$(cd "$(dirname "$0")" && pwd)"; OUT="$RUNNER_TEMP/raw"; LOGS="$RUNNER_TEMP/logs"; DONE="$RUNNER_TEMP/done"; mkdir -p "$OUT" "$LOGS" "$DONE"
BID=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")
xcrun simctl install "$UDID" "$APP"
for right in location camera photos photos-add microphone reminders; do xcrun simctl privacy "$UDID" grant $right "$BID" 2>/dev/null || true; done
xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
xcrun simctl ui "$UDID" appearance dark || true
xcrun simctl addmedia "$UDID" "$HERE/../../Markaryan/Assets.xcassets/HomeHouse/room-before.imageset/room-before.jpg" || true
for t in "$@"; do
  name=${t#test}
  xcrun simctl io "$UDID" recordVideo --codec h264 --force "$OUT/$name.mov" > "$LOGS/$name.rec" 2>&1 & rec=$!
  for _ in $(seq 100); do grep -qi started "$LOGS/$name.rec" 2>/dev/null && break; sleep 0.1; done
  python3 -c "import time;print('%.3f\t$name\tREC'%time.time())" >> "$DONE/rec.tsv"
  C=ReelTests; [[ $t == testStudio* ]] && C=StudioReelTests
  TEST_RUNNER_QA_OUT="$DONE" TEST_RUNNER_QA_BID="$BID" perl -e 'alarm shift; exec @ARGV' ${LIMIT:-480} xcodebuild test-without-building -project "$HERE/QAUI.xcodeproj" -scheme QAUI \
    -destination "id=$UDID" -derivedDataPath "$HERE/../../ddqa" -only-testing:"QAUITests/$C/$t" > "$LOGS/$name.log" 2>&1
  echo "$name: код $?"
  kill -INT $rec; ( sleep 60; kill -9 $rec 2>/dev/null ) & w=$!; wait $rec 2>/dev/null; kill $w 2>/dev/null
  grep -E "error:|failed" "$LOGS/$name.log" | cut -c1-240 | sort -u | head -8 > "$DONE/$name.err"
done
command -v ffmpeg >/dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install ffmpeg >/dev/null 2>&1
cd "$OUT" && ls -la
for f in *.mov; do
  n=${f%.mov}
  echo "$n $(ffprobe -v error -select_streams v -show_entries stream=nb_frames,avg_frame_rate,width,height:format=duration -of csv=p=0 "$f" | tr '\n' ' ')" >> "$DONE/probe.txt"
  # Время кадров — как записано (переменная частота): монтаж сам раскладывает.
  ffmpeg -v error -y -i "$f" -c:v libx264 -crf 15 -preset fast -pix_fmt yuv420p -fps_mode vfr -an "$DONE/$n.mp4" || cp "$f" "$DONE/"
done
mkdir -p "$DONE/crash"; find ~/Library/Logs/DiagnosticReports -name "*.ips" -mmin -90 -size -3M -exec cp {} "$DONE/crash/" \; 2>/dev/null; ls "$DONE/crash"
cd "$DONE"
for f in $(find . -name '*.m*' -size +90M); do split -b 80m "$f" "$f.part" && mv "$f" "$LOGS/"; done
git init -q && git checkout -q -b "$PUSH" && git add . && git -c user.name=ui-shots -c user.email=ui-shots@users.noreply.github.com commit -q -m "Съёмка экранов" && git push -q -f "$PUSH_URL" "$PUSH"
