#!/bin/bash
# Сборка «СтройПлан 3D» на своём Mac, без GitHub Actions. Подробно — docs/mac-build.md.
#   bash tools/mac-testflight.sh check    — собрать для симулятора и iPhone без подписи: проверить код, ничего не загружая
#   bash tools/mac-testflight.sh archive  — собрать и подписать выпуск, но не загружать
#   bash tools/mac-testflight.sh upload   — то же и загрузить в TestFlight
# Нужны: Xcode 26 или новее со входом в Apple ID (Xcode → Settings → Accounts) и настоящий Markaryan/AIServer.plist.
# Ключи и токены в журнал не выводятся.
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-check}"
TEAM_ID="${TEAM_ID:-QFKA6588C4}"
BUNDLE_ID="${BUNDLE_ID:-com.sochiart.markaryan}"
PLIST=Markaryan/AIServer.plist
OUT=build/mac
stop() { echo "СТОП: $*" >&2; exit 1; }

case "$mode" in check|archive|upload) ;; *) stop "режим: check, archive или upload" ;; esac
[ "$(uname)" = Darwin ] || stop "нужен Mac."
command -v xcodebuild >/dev/null || stop "нет Xcode. Поставьте его из App Store и один раз откройте."
version=$(xcodebuild -version 2>/dev/null | awk 'NR==1{print $2}') || true
[ -n "$version" ] || stop "Xcode не отвечает. Выполните: sudo xcode-select -s /Applications/Xcode.app"
[ "${version%%.*}" -ge 26 ] || stop "Xcode $version старый: App Store принимает сборки от Xcode 26. Обновите Xcode."
free=$(df -g . | awk 'NR==2{print $4}')
[ "$free" -ge 25 ] || stop "мало места на диске: свободно $free ГБ, нужно хотя бы 25."

mkdir -p "$OUT"
made_plist=""
cleanup() { if [ -n "$made_plist" ]; then rm -f "$PLIST"; fi; }
trap cleanup EXIT
if [ "$mode" = check ]; then
  # Для проверки кода настоящий адрес сервера не нужен.
  if [ ! -f "$PLIST" ]; then cp Markaryan/AIServer.example.plist "$PLIST"; made_plist=1; fi
else
  [ -f "$PLIST" ] || bash tools/mac-server-file.sh || true
  [ -f "$PLIST" ] || stop "нет $PLIST. Скопируйте его из прежней папки проекта или заполните по образцу Markaryan/AIServer.example.plist."
  plutil -lint -s "$PLIST" || stop "$PLIST повреждён."
  value() { /usr/libexec/PlistBuddy -c "Print :$1" "$PLIST" 2>/dev/null || true; }
  url=$(value AI_SERVER_URL)
  case "$url" in https://*) ;; *) stop "в $PLIST нет адреса сервера AI_SERVER_URL (https://…)." ;; esac
  case "$url" in *example*) stop "в $PLIST адрес из образца, а не вашего сервера." ;; esac
  # Ключ ИИ внутри приложения достанет любой, кто его скачал: он должен быть только на сервере.
  case "$(value OPENROUTER_API_KEY)" in sk-*) stop "в $PLIST лежит ключ OpenRouter. Очистите это поле: ключ хранится только на сервере." ;; esac
fi

echo "Xcode $version · ветка $(git branch --show-current 2>/dev/null) · коммит $(git rev-parse --short HEAD 2>/dev/null || echo архив) · режим $mode"
[ -z "$(git status --porcelain --untracked-files=no 2>/dev/null)" ] || echo "Внимание: есть незакоммиченные правки, в сборку попадут и они."

# Не засыпать, пока идёт сборка; журнал — в файл, на экран — только ошибки.
run() {
  local name="$1"; shift
  echo "$(date +%H:%M) $name…"
  if ! caffeinate -i "$@" > "$OUT/$name.log" 2>&1; then
    echo "Не получилось: $name. Ошибки:" >&2
    grep -E "error:|ARCHIVE FAILED|EXPORT FAILED|No profiles for|No signing certificate|No Accounts|requires a provisioning profile" "$OUT/$name.log" | sort -u | head -40 >&2 || true
    echo "Весь журнал: $OUT/$name.log" >&2
    exit 1
  fi
}

if [ "$mode" = check ]; then
  run simulator xcodebuild -project Markaryan.xcodeproj -scheme Markaryan -destination 'generic/platform=iOS Simulator' \
    -derivedDataPath "$OUT/DerivedData" CODE_SIGNING_ALLOWED=NO build
  run iphone xcodebuild -project Markaryan.xcodeproj -scheme Markaryan -destination 'generic/platform=iOS' \
    -derivedDataPath "$OUT/DerivedData" CODE_SIGNING_ALLOWED=NO build
  echo "Готово: код собирается. Для TestFlight: bash tools/mac-testflight.sh upload"
  exit 0
fi

# Номер сборки — из проекта, но всегда больше прошлой загрузки с этого Mac. В App Store Connect уже есть 295.
last_file="$HOME/.stroyplan-build-number"
last=$(cat "$last_file" 2>/dev/null || echo 295)
number="${BUILD_NUMBER:-$(sed -n 's/.*CURRENT_PROJECT_VERSION = \([0-9]*\);.*/\1/p' Markaryan.xcodeproj/project.pbxproj | head -1)}"
if [ "$number" -le "$last" ]; then number=$((last + 1)); fi

rm -rf "$OUT/Markaryan.xcarchive" "$OUT/export"
run archive xcodebuild -project Markaryan.xcodeproj -scheme Markaryan -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath "$OUT/DerivedData" -archivePath "$OUT/Markaryan.xcarchive" -allowProvisioningUpdates \
  DEVELOPMENT_TEAM="$TEAM_ID" MARKARYAN_BUNDLE_ID="$BUNDLE_ID" CURRENT_PROJECT_VERSION="$number" archive
name=$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleShortVersionString' "$OUT/Markaryan.xcarchive/Info.plist")
if [ "$mode" = archive ]; then
  echo "Готово: выпуск $name ($number) собран и подписан, не загружен: $OUT/Markaryan.xcarchive"
  exit 0
fi

cat > "$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>upload</string>
<key>teamID</key><string>$TEAM_ID</string>
<key>signingStyle</key><string>automatic</string>
<key>uploadSymbols</key><true/>
<key>manageAppVersionAndBuildNumber</key><false/>
</dict></plist>
PLIST
run upload xcodebuild -exportArchive -archivePath "$OUT/Markaryan.xcarchive" -exportOptionsPlist "$OUT/ExportOptions.plist" \
  -exportPath "$OUT/export" -allowProvisioningUpdates
echo "$number" > "$last_file"
echo "Готово: СтройПлан 3D $name ($number) загружен. В TestFlight появится после обработки Apple, обычно за 5–30 минут."
