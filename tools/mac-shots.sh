#!/bin/bash
# Снимки экранов приложения в симуляторе на своём Mac — вместо ui-shots.yml в GitHub Actions.
#   bash tools/mac-shots.sh                     — все экраны из tools/mac-shots.routes, день и вечер
#   bash tools/mac-shots.sh maket-home calcs    — только названные
#   PUSH=ui-shots-mac bash tools/mac-shots.sh   — ещё и положить снимки в ветку ui-shots-mac
#   SMALL=1 …                                    — на самом маленьком iPhone, что есть в симуляторе; PAD=1 — на iPad
#   LOOKS=evening …                              — только вечер (или только day)
#   TEXT=accessibility-medium …                  — с крупным шрифтом (размеры — xcrun simctl ui help content_size)
#   APP=путь.app …                               — взять готовую сборку для симулятора, не собирать
#   SHEETS=1 …                                   — в ветку уходят листы по три экрана, а не отдельные снимки
# Снимки — build/mac/shots/<день|вечер>/<маршрут>.jpg. В них только примеры из приложения, личных данных нет.
set -euo pipefail
cd "$(dirname "$0")/.."
stop() { echo "СТОП: $*" >&2; exit 1; }
[ "$(uname)" = Darwin ] || stop "нужен Mac."
xcrun simctl help >/dev/null 2>&1 || stop "нет симулятора. Поставьте Xcode и один раз откройте его."
OUT=build/mac
SHOTS="$OUT/shots"
PLIST=Markaryan/AIServer.plist
mkdir -p "$OUT"
rm -rf "$SHOTS"; mkdir -p "$SHOTS/day" "$SHOTS/evening"

# Снимкам настоящий сервер не нужен: без него экраны не ходят в сеть и не тратят кредиты.
kept=""
cleanup() { if [ -n "$kept" ]; then mv -f "$kept" "$PLIST"; else rm -f "$PLIST"; fi; }
if [ -f "$PLIST" ]; then kept="$OUT/AIServer.plist.kept"; mv "$PLIST" "$kept"; fi
trap cleanup EXIT
cp Markaryan/AIServer.example.plist "$PLIST"

routes="$*"
[ -n "$routes" ] || routes=$(grep -v '^#' tools/mac-shots.routes | tr '\n' ' ')

# На чужой машине маленького iPhone может не быть — заводим свой.
if [ -n "${SMALL:-}" ] && ! xcrun simctl list devices available | grep -qE 'iPhone (SE|[0-9]+ mini|[0-9]+e )'; then
  runtime=$(xcrun simctl list runtimes -j | python3 -c "import json,sys; r=[x['identifier'] for x in json.load(sys.stdin)['runtimes'] if x.get('isAvailable') and 'iOS' in x['name']]; print(r[-1] if r else '')")
  xcrun simctl create 'iPhone SE (3rd generation)' com.apple.CoreSimulator.SimDeviceType.iPhone-SE-3rd-generation "$runtime" >/dev/null 2>&1 || true
fi
device=$(xcrun simctl list devices available -j | SMALL="${SMALL:-}" PAD="${PAD:-}" python3 -c "
import json,os,sys
d=json.load(sys.stdin)['devices']
phones=[x for r in sorted(d) if 'iOS' in r for x in d[r] if x['name'].startswith('iPad' if os.environ['PAD'] else 'iPhone')]
if os.environ['PAD']:
    phones=[x for x in phones if '13' in x['name']] or phones
elif os.environ['SMALL']:
    small=[x for x in phones if 'SE' in x['name'] or 'mini' in x['name'] or x['name'].endswith('e')]
    phones=small or phones
else:
    pro=[x for x in phones if 'Pro' in x['name'] and 'Max' not in x['name']]
    phones=pro or phones
print(phones[-1]['udid']+' '+phones[-1]['name'] if phones else '')")
[ -n "$device" ] || stop "в Xcode нет симулятора iPhone. Xcode → Settings → Components → iOS."
udid=${device%% *}
echo "Симулятор: ${device#* } · ветка $(git branch --show-current) · коммит $(git rev-parse --short HEAD)"
# Версия нужна тому, кто чинит: старый компилятор не осиливает длинные строки, которые новый принимает.
echo "$(xcodebuild -version | tr '\n' ' ')· $(xcrun swift --version 2>/dev/null | grep -oE 'Swift version [0-9.]+' | head -1)"

if [ -n "${APP:-}" ]; then
  app="$APP"
else
  echo "$(date +%H:%M) сборка для симулятора…"
  # Собирать дальше после первой ошибки: одним запуском видны все, а не по одной за раз.
  if ! caffeinate -i xcodebuild -project Markaryan.xcodeproj -scheme Markaryan -configuration Debug -destination "id=$udid" \
      -derivedDataPath "$OUT/DerivedData" -IDEBuildingContinueBuildingAfterErrors=YES CODE_SIGNING_ALLOWED=NO build \
      > "$OUT/shots-build.log" 2>&1; then
    grep -E "error:" "$OUT/shots-build.log" | sort -u | head -60 >&2
    stop "приложение не собралось. Весь журнал: $OUT/shots-build.log"
  fi
  app=$(ls -d "$OUT"/DerivedData/Build/Products/Debug-iphonesimulator/*.app | head -1)
fi
bundle=$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")

xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b >/dev/null
xcrun simctl install "$udid" "$app"
xcrun simctl status_bar "$udid" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
[ -z "${TEXT:-}" ] || xcrun simctl ui "$udid" content_size "$TEXT" || true
for right in location camera photos microphone; do xcrun simctl privacy "$udid" grant "$right" "$bundle" 2>/dev/null || true; done

shoot() {  # папка, приставка маршрута
  local folder="$1" prefix="$2" item name wait data left alive
  for item in $routes; do
    # «маршрут@20» — подождать 20 секунд вместо 5 (тяжёлые экраны: 3D, видео).
    name="${item%@*}"; wait=5
    case "$item" in *@*) wait="${item##*@}" ;; esac
    xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true
    data=$(xcrun simctl get_app_container "$udid" "$bundle" data 2>/dev/null || true)
    [ -z "$data" ] || rm -f "$data/Documents/$name.txt" "$data/Documents/shot-ready"
    xcrun simctl launch "$udid" "$bundle" -AppleLanguages "(ru)" -AppleLocale ru_RU -onboardingCompleted YES \
      -screenshotRoute "$prefix$name" >/dev/null || { echo "не открылся: $prefix$name"; continue; }
    if [ "$name" = nav-selftest ]; then
      # Самопроверка сама пишет, что закончила: ждём этого, а не вслепую.
      left="$wait"
      while [ "$left" -gt 0 ] && ! grep -q '^ГОТОВО' "$data/Documents/$name.txt" 2>/dev/null; do sleep 1; left=$((left - 1)); done
      [ ! -f "$data/Documents/$name.txt" ] || cp "$data/Documents/$name.txt" "$SHOTS/$folder-$name.txt"
    else
      # Сначала — пока уйдёт заставка (приложение отмечает это файлом), потом — на сам экран.
      [ -n "$data" ] || data=$(xcrun simctl get_app_container "$udid" "$bundle" data 2>/dev/null || true)
      left=50
      while [ "$left" -gt 0 ] && [ ! -f "$data/Documents/shot-ready" ]; do sleep 0.5; left=$((left - 1)); done
      sleep $((wait > 5 ? wait - 2 : 3))
    fi
    # Экран снят, а приложения уже нет — упало. На снимке это выглядело бы как рабочий стол.
    alive=$(xcrun simctl spawn "$udid" launchctl list 2>/dev/null || true)
    case "$alive" in *"UIKitApplication:$bundle"*) ;; *) echo "УПАЛО: $prefix$name" | tee -a "$SHOTS/падения.txt" ;; esac
    xcrun simctl io "$udid" screenshot --type=png "$SHOTS/$folder/$name.png" >/dev/null 2>&1 || echo "не снялся: $name"
  done
}
case "${LOOKS:-day evening}" in *day*) echo "$(date +%H:%M) снимаю день…"; shoot day "" ;; esac
case "${LOOKS:-day evening}" in *evening*) echo "$(date +%H:%M) снимаю вечер…"; shoot evening "evening:" ;; esac
xcrun simctl terminate "$udid" "$bundle" 2>/dev/null || true

for file in "$SHOTS"/*/*.png; do
  [ -f "$file" ] || continue
  sips -s format jpeg -s formatOptions 62 -Z 1100 "$file" --out "${file%.png}.jpg" >/dev/null && rm "$file"
done
echo "Снимков: $(ls "$SHOTS"/*/*.jpg 2>/dev/null | wc -l | tr -d ' '). Папка: $SHOTS"

if [ -n "${PUSH:-}" ]; then
  # Отдельная ветка без истории кода: только картинки.
  case "$PUSH" in ui-shots*) ;; *) stop "ветка для снимков должна начинаться с ui-shots" ;; esac
  remote="${PUSH_URL:-$(git remote get-url origin)}"
  from=$(git rev-parse --short HEAD)
  tmp=$(mktemp -d)
  if [ -n "${SHEETS:-}" ]; then
    xcrun swift tools/mac-sheets.swift "$tmp" "$SHOTS"/*/*.jpg
    cp "$SHOTS"/*.txt "$tmp"/ 2>/dev/null || true
  else
    cp -R "$SHOTS"/. "$tmp"/
  fi
  ( cd "$tmp" && git init -q && git checkout -q -b "$PUSH" && git add . \
    && git -c user.name=ui-shots -c user.email=ui-shots@users.noreply.github.com commit -q -m "Снимки экранов: $from" \
    && git push -q -f "$remote" "$PUSH" )
  rm -rf "$tmp"
  echo "Снимки в ветке $PUSH"
fi
