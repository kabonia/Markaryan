#!/usr/bin/env bash
# Обновление сервера СтройПлан 3D до main одной командой (под root на сервере):
#   bash <(curl -fsSL https://raw.githubusercontent.com/kabonia/Markaryan/main/server/deploy/update.sh)
# Сам находит сервер (systemd smetapro-ai / artstroy-ai или docker compose), делает копию кода, данных и настроек,
# дописывает новые настройки, обновляет код, не трогая data/, .env и собранные на сервере цены, перезапускает,
# переводит сбор цен на раз в неделю, проверяет ответ и печатает команду отката. Чего-то нет — останавливается, ничего не меняя.
set -uo pipefail
NEED="e989a8d 0927c53 0124151"
REPO_URL="${REPO_URL:-https://github.com/kabonia/Markaryan.git}"
SRC=/root/smetapro-release-src
SYSD="${SYSD:-/etc/systemd/system}"
MODE=""; S=""; ENVF=""; PORT=""; UNIT=""
CID=$(docker ps -q --filter label=com.docker.compose.service=ai 2>/dev/null | head -1)
if [ -n "$CID" ]; then
  S=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$CID" 2>/dev/null); MODE=docker; ENVF="$S/.env"; PORT=8080
else
  for u in smetapro-ai artstroy-ai; do if systemctl cat "$u" >/dev/null 2>&1; then UNIT=$u; break; fi; done
  if [ -z "$UNIT" ]; then UNIT=$(grep -ls 'src/index.js' "$SYSD"/*.service 2>/dev/null | grep -v prices | head -1 | xargs -r -n1 basename | sed 's/\.service$//'); fi
  if [ -n "$UNIT" ]; then
    MODE=systemd
    S=$(systemctl show -p WorkingDirectory --value "$UNIT" 2>/dev/null)
    ENVF=$(systemctl cat "$UNIT" 2>/dev/null | sed -n 's/^EnvironmentFile=-\{0,1\}//p' | head -1)
    PORT=$(grep -E '^PORT=' "$ENVF" 2>/dev/null | tail -1 | cut -d= -f2 | tr -d '"'"'"' '); PORT=${PORT:-8080}
  fi
fi
if [ -z "$S" ] || [ ! -f "$S/src/index.js" ] || [ -z "$ENVF" ] || [ ! -f "$ENVF" ]; then echo "СТОП: не нашёл работающий сервер. Ничего не изменено. Пришлите мне вывод: docker ps -a; systemctl list-units --type=service | grep -iE 'smetapro|artstroy'; ls /opt /root"; exit 1; fi
echo "Сервер: $S (запуск: $MODE ${UNIT}), настройки: $ENVF, порт: $PORT"
TOP=$(git -C "$S" rev-parse --show-toplevel 2>/dev/null || true)
if [ -n "$TOP" ] && [ "$(cd "$TOP/server" 2>/dev/null && pwd -P)" = "$(cd "$S" && pwd -P)" ]; then
  GIT=1; CODE="$TOP"
  if [ "$(git -C "$CODE" rev-parse --abbrev-ref HEAD)" != main ]; then echo "СТОП: сервер работает из рабочей копии на ветке $(git -C "$CODE" rev-parse --abbrev-ref HEAD), не main. Ничего не изменено. Пришлите мне этот вывод."; exit 1; fi
  git -C "$CODE" fetch -q origin || { echo "СТОП: git fetch не прошёл. Ничего не изменено."; exit 1; }
  if [ -n "$(git -C "$CODE" status --porcelain --untracked-files=no)" ]; then echo "СТОП: в папке сервера есть несохранённые правки. Ничего не изменено. Пришлите мне это:"; git -C "$CODE" status -sb | head -20; exit 1; fi
  PREV=$(git -C "$CODE" rev-parse --short HEAD)
else
  GIT=0; CODE="$SRC"
  [ -d "$SRC/.git" ] || git clone -q "$REPO_URL" "$SRC" || { echo "СТОП: не скачал код с GitHub. Ничего не изменено."; exit 1; }
  { git -C "$SRC" fetch -q origin && git -C "$SRC" checkout -q -f -B main origin/main; } || { echo "СТОП: не обновил код с GitHub. Ничего не изменено."; exit 1; }
fi
for c in $NEED; do
  if ! git -C "$CODE" merge-base --is-ancestor "$c" origin/main 2>/dev/null; then echo "СТОП: main ещё не готов. Ничего не изменено. Запустите, когда я напишу «готово»."; exit 1; fi
done
TS=$(date +%F-%H%M)
DSZ=$(du -sm "$S/data" 2>/dev/null | cut -f1); DSZ=${DSZ:-0}
FREE=$(df -Pm "$HOME" | awk 'NR==2{print $4}')
if [ "$DSZ" -lt 2048 ] && [ $((DSZ * 3)) -lt "${FREE:-0}" ]; then XD=""; WHAT="код и данные"; else XD="--exclude=./data"; WHAT="код; данные (${DSZ} МБ) не копировались — обновление их не меняет"; fi
if ! tar czf "$HOME/smetapro-backup-$TS.tgz" -C "$S" --exclude=./node_modules $XD . ; then echo "СТОП: копия не сделалась (место на диске?). Ничего не изменено."; rm -f "$HOME/smetapro-backup-$TS.tgz"; exit 1; fi
cp "$ENVF" "$ENVF.bak-$TS"
echo "Копия: $WHAT — ~/smetapro-backup-$TS.tgz; настройки — $ENVF.bak-$TS"
if [ $MODE = docker ]; then RESTART="cd $S && docker compose up -d --build --force-recreate ai"; else RESTART="systemctl restart $UNIT"; fi
setenv() { if grep -q "^$1=" "$ENVF"; then sed -i "s|^$1=.*|$1=$2|" "$ENVF"; else printf '%s=%s\n' "$1" "$2" >> "$ENVF"; fi; }
setenv LIMIT_TTS 60
setenv FREE_REDRAWS_PER_DAY 20
setenv RENDER_REJECTS_PER_DAY 3
setenv DEV_GIFT list
setenv ATTEST_STRICT tts,helper,redraw,reject
setenv SMS_PROVIDER none
grep -q '^SUPPORT_ADMIN_KEY=.' "$ENVF" || printf 'SUPPORT_ADMIN_KEY=%s\n' "$(openssl rand -hex 24)" >> "$ENVF"
# Озвучка: ElevenLabs первым и свои голоса («microsoft=…-Flash») ломают озвучку по умолчанию (MAI‑Voice 2.1).
# Такие строки не удаляются, а выключаются пометкой — видно, что было.
offenv() { if grep -qE "^$1=$2" "$ENVF"; then sed -i -E "s|^($1=$2.*)$|# выключено $TS: \1|" "$ENVF"; echo "Выключено в настройках: $1"; fi; }
offenv OPENROUTER_TTS_MODELS '.*elevenlabs'
offenv OPENROUTER_TTS_VOICE_FEMALE '.'
offenv OPENROUTER_TTS_VOICE_MALE '.'
# Движки рендера: Nano Banana 3 первым (замер 14.12: 12,5 с за кадр 2K против 31 с у Nano Banana Pro, вдвое дешевле).
# В коде он и так первый; здесь — только если порядок задан в настройках, а Nano Banana 3 там нет. Пустое значение
# и порядок, где Nano Banana 3 уже есть, не трогаются; меняется последняя строка с ключом (она и действует).
NB3=google/gemini-nano-banana-3
NB3_CHANGED=0
firstmodel() {
  local n line val q=""
  n=$(grep -nE "^$1=" "$ENVF" | tail -1 | cut -d: -f1)
  [ -n "$n" ] || return 0
  line=$(sed -n "${n}p" "$ENVF"); val=${line#*=}; val=${val%$'\r'}
  case $val in \"*\") q='"'; val=${val#\"}; val=${val%\"} ;; \'*\') q="'"; val=${val#\'}; val=${val%\'} ;; esac
  [ -n "${val// /}" ] || return 0
  case ",${val// /}," in *",$NB3,"*) return 0 ;; esac
  sed -i "${n}s|^$1=$q|&$NB3,|" "$ENVF"
  NB3_CHANGED=1
  echo "Движки рендера: $1 — Nano Banana 3 первым (было: $val)"
}
firstmodel OPENROUTER_IMAGE_MODELS
firstmodel OPENROUTER_RENDER_CHOICES
[ "$NB3_CHANGED" = 1 ] && echo "Откат порядка движков (настройки — как до обновления): cp $ENVF.bak-$TS $ENVF && $RESTART"
if [ $GIT = 1 ]; then
  if ! git -C "$CODE" merge -q --ff-only origin/main; then echo "СТОП: не обновился до main. Код прежний. Пришлите мне этот вывод."; exit 1; fi
  ROLLBACK="git -C $CODE checkout -q $PREV"
else
  CH=$(diff -rq "$S/src" "$SRC/server/src" 2>/dev/null | grep -c . || true); echo "Файлов кода, которые обновятся: $CH (прежние — в копии)"
  # Цены, собранные на сервере (market-observations, market-prices), не перезаписываются: копируются только новые файлы.
  if ! { (cd "$SRC/server" && tar cf - --exclude=./data --exclude=./.env --exclude=./node_modules --exclude=./market-observations --exclude=./market-prices .) | (cd "$S" && tar xf -); } \
     || ! { (cd "$SRC/server" && tar cf - market-observations market-prices) | (cd "$S" && tar xf - --skip-old-files); } \
     || ! cp "$SRC/server/market-prices/_lines.template" "$S/market-prices/_lines.template"; then echo "ОШИБКА: код скопировался не полностью. Откат ниже."; fi
  ROLLBACK="tar xzf ~/smetapro-backup-$TS.tgz -C $S --exclude=./data --exclude=./market-observations --exclude=./market-prices"
fi
echo "Новый код: $(git -C "$CODE" rev-parse --short HEAD)"
eval "$RESTART"
for T in "$SYSD"/*prices*.timer; do
  [ -f "$T" ] || continue
  sed -i 's|^OnCalendar=.*|OnCalendar=Tue *-*-* 05:00:00 Europe/Moscow|' "$T"
  grep -q '^RandomizedDelaySec=' "$T" || sed -i '/^OnCalendar=/a RandomizedDelaySec=10min' "$T"
  systemctl daemon-reload && systemctl restart "$(basename "$T")" && echo "Сбор цен: раз в неделю, вторник 05:00 МСК ($(basename "$T"))"
done
up=0; for _ in $(seq 1 45); do if curl -fsS -m 5 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then up=1; break; fi; sleep 2; done
if [ $up = 1 ]; then echo "OK: сервер отвечает"; else echo "ОШИБКА: сервер не отвечает — сделайте откат (команда ниже)"; fi
# Проверка — как запрос приложения: номер установки в формате сервера (16–64 знака) и токен приложения, если он задан.
# Раньше шёл номер «check» без токена — сервер отвечал 400/401 при любой версии кода, и проверка не проходила никогда.
TOKEN=$(grep -E '^APP_TOKEN=' "$ENVF" 2>/dev/null | tail -1 | cut -d= -f2- | tr -d '"'"'"' ')
CAPS=$(curl -fsS -m 10 "http://127.0.0.1:$PORT/v1/ai/capabilities" -H 'X-Install-ID: update-check-0000000' ${TOKEN:+-H "X-App-Token: $TOKEN"} 2>/dev/null || true)
if printf '%s' "$CAPS" | grep -q '"features"'; then echo "OK: новая версия работает"; else echo "ВНИМАНИЕ: новая версия не подтвердилась"; fi
echo "--- ошибки в журнале (если есть):"
if [ $MODE = docker ]; then (cd "$S" && docker compose logs --tail 80 ai 2>&1) | grep -iE "error|warn" | tail -10; else journalctl -u "$UNIT" -n 80 --no-pager 2>/dev/null | grep -iE "error|warn" | tail -10; fi
echo "--- перед сервером: caddy $(systemctl is-active caddy 2>/dev/null), nginx $(systemctl is-active nginx 2>/dev/null)"
echo "Откат при проблемах: $ROLLBACK && cp $ENVF.bak-$TS $ENVF && $RESTART"
