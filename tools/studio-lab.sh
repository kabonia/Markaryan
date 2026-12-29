#!/bin/bash
# Пробы вида комнаты в симуляторе: APP=путь.app bash tools/studio-lab.sh <строка из tools/studio-lab.txt>
# Строка: имя|что (villa, scan)|места|единицы (1 или пусто)|варианты через «;»
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=build/lab; rm -rf "$OUT"; mkdir -p "$OUT"
udid=$(xcrun simctl list devices available -j | python3 -c "
import json,sys
d=json.load(sys.stdin)['devices']
p=[x for r in sorted(d) if 'iOS' in r for x in d[r] if x['name'].startswith('iPhone') and 'Pro' in x['name'] and 'Max' not in x['name']]
print(p[-1]['udid'])")
bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP/Info.plist")
xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl install "$udid" "$APP"
while IFS='|' read -r name what places units looks; do
  [ -n "$name" ] || continue
  xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
  data=$(xcrun simctl get_app_container "$udid" "$bundle" data)
  rm -rf "$data/Documents/lab"
  echo "$(date +%H:%M:%S) $name"
  SIMCTL_CHILD_LAB="$looks" SIMCTL_CHILD_PLACES="$places" SIMCTL_CHILD_UNITS="$units" \
    xcrun simctl launch "$udid" "$bundle" -AppleLanguages "(ru)" -AppleLocale ru_RU -onboardingCompleted YES -screenshotRoute "evening:studio-lab-$what" >/dev/null
  left=420
  while [ "$left" -gt 0 ] && [ ! -f "$data/Documents/lab/done" ]; do sleep 2; left=$((left - 2)); data=$(xcrun simctl get_app_container "$udid" "$bundle" data); done
  [ -f "$data/Documents/lab/done" ] || echo "не дождались: $name" | tee -a "$OUT/нет.txt"
  mkdir -p "$OUT/$name"; cp -R "$data/Documents/lab/." "$OUT/$name/" 2>/dev/null || true
done
ls -R "$OUT" | head -80
if [ -n "${PUSH:-}" ]; then
  tmp=$(mktemp -d); cp -R "$OUT"/. "$tmp"/
  ( cd "$tmp" && git init -q && git checkout -q -b "$PUSH" && git add . && git -c user.name=ui-shots -c user.email=ui-shots@users.noreply.github.com commit -q -m "Пробы вида" && git push -q -f "$PUSH_URL" "$PUSH" )
fi
