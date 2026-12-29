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
# Страницы ссылок и «Гулять вместе» есть в main — значит, main готов, как бы ни сливали правки.
if ! git -C "$CODE" cat-file -e origin/main:server/src/together.js 2>/dev/null; then echo "СТОП: main ещё не готов. Ничего не изменено. Запустите, когда я напишу «готово»."; exit 1; fi
TS=$(date +%F-%H%M%S)
DSZ=$(du -sm "$S/data" 2>/dev/null | cut -f1); DSZ=${DSZ:-0}
FREE=$(df -Pm "$HOME" | awk 'NR==2{print $4}')
if [ "$DSZ" -lt 2048 ] && [ $((DSZ * 3)) -lt "${FREE:-0}" ]; then XD=""; WHAT="код и данные"; else XD="--exclude=./data"; WHAT="код; данные (${DSZ} МБ) не копировались — обновление их не меняет"; fi
# Сервер пишет в data/ и во время копии. Код 1 у tar — «файл изменился, пока его читали», архив при этом целый; сбой — код больше 1.
WHY=$(tar czf "$HOME/smetapro-backup-$TS.tgz" -C "$S" --exclude=./node_modules $XD . 2>&1)
if [ $? -gt 1 ]; then echo "СТОП: копия не сделалась (место на диске?). Ничего не изменено. $(head -1 <<<"$WHY")"; rm -f "$HOME/smetapro-backup-$TS.tgz"; exit 1; fi
ROOM=$(df -Pm "$S" | awk 'NR==2{print $4}')
if [ "${ROOM:-0}" -lt 50 ]; then echo "СТОП: на диске сервера осталось ${ROOM:-0} МБ — новому коду может не хватить. Ничего не изменено. Освободите место и запустите снова."; rm -f "$HOME/smetapro-backup-$TS.tgz"; exit 1; fi
if ! cp "$ENVF" "$ENVF.bak-$TS"; then echo "СТОП: копия настроек не сделалась. Ничего не изменено."; exit 1; fi
echo "Копия: $WHAT — ~/smetapro-backup-$TS.tgz; настройки — $ENVF.bak-$TS"
if [ $MODE = docker ]; then RESTART="cd $S && docker compose up -d --build --force-recreate ai"; else RESTART="systemctl restart $UNIT"; fi
setenv() { if grep -q "^$1=" "$ENVF"; then sed -i "s|^$1=.*|$1=$2|" "$ENVF"; else printf '%s=%s\n' "$1" "$2" >> "$ENVF"; fi; }
# Файл мог кончиться без перевода строки — тогда первая дописанная настройка прилипла бы к последней.
[ -z "$(tail -c1 "$ENVF")" ] || echo >> "$ENVF"
setenv LIMIT_TTS 60
setenv FREE_REDRAWS_PER_DAY 20
setenv RENDER_REJECTS_PER_DAY 3
setenv DEV_GIFT list
setenv ATTEST_STRICT tts,helper,redraw,reject
grep -q '^SMS_PROVIDER=' "$ENVF" || setenv SMS_PROVIDER none
grep -q '^SUPPORT_ADMIN_KEY=.' "$ENVF" || printf 'SUPPORT_ADMIN_KEY=%s\n' "$(openssl rand -hex 24)" >> "$ENVF"
# Ника: прежнее умолчание — одна модель без запасной — заменяется нынешним (server/src/config.js). Свой список не трогается.
NIKA=anthropic/claude-haiku-5.5
envval() { grep -E "^$1=" "$ENVF" | tail -1 | cut -d= -f2- | tr -d "\"' \r"; }
if [ "$(envval OPENROUTER_ASSISTANT_MODELS)" = "$NIKA" ]; then
  setenv OPENROUTER_ASSISTANT_MODELS "$NIKA,deepseek/deepseek-v4.1-flash-1214"
  echo "Ника: добавлена запасная модель — ответит, если основная молчит"
fi
# Голоса из настроек не трогаются, кроме стандартных голосов ElevenLabs (eric, jessica, matilda…): 31.12.2026 их отключают, а строка из
# настроек главнее голоса в коде — с таким именем Ника замолчала бы. Голос по ID и голоса других моделей остаются.
for K in OPENROUTER_TTS_VOICE_FEMALE OPENROUTER_TTS_VOICE_MALE; do
  WAS=$(envval "$K")
  KEEP=$(tr ',' '\n' <<<"$WAS" | grep -viE '^elevenlabs(/[^=]*)?=[a-z]{1,14}$' | paste -sd, -)
  [ "$KEEP" = "$WAS" ] && continue
  setenv "$K" "$KEEP"
  echo "Голос Ники: из $K убран стандартный голос ElevenLabs, после 31.12.2026 он не говорит (было: $WAS)"
done
# Озвучка: голос один — ElevenLabs v3 (голос «первой Ники»), запасного нет (server/src/config.js).
# Модели и голоса, заданные в настройках, скрипт не трогает: ElevenLabs первым — это и есть порядок по умолчанию.
# Движки рендера и сроки кадра. Прежнее значение по умолчанию (его приносил .env.example) меняется на нынешнее, заданное
# владельцем остаётся; в его порядок движков без Nano Banana 3 она добавляется первой. Пустое значение не трогается;
# меняется последняя строка с ключом (она и действует).
NB3=google/gemini-nano-banana-3
NB3_CHANGED=0
# Строка ключа: LN — номер, VAL — значение без кавычек, Q — кавычка.
envline() {
  LN=$(grep -nE "^$1=" "$ENVF" | tail -1 | cut -d: -f1); Q=""
  [ -n "$LN" ] || return 1
  VAL=$(sed -n "${LN}p" "$ENVF"); VAL=${VAL#*=}; VAL=${VAL%$'\r'}
  case $VAL in \"*\") Q='"'; VAL=${VAL#\"}; VAL=${VAL%\"} ;; \'*\') Q="'"; VAL=${VAL#\'}; VAL=${VAL%\'} ;; esac
  [ -n "${VAL// /}" ]
}
# newdefault КЛЮЧ НОВОЕ ПРЕЖНЕЕ…
newdefault() {
  local key=$1 new=$2 old; shift 2
  envline "$key" || return 0
  for old in "$@"; do
    [ "${VAL// /}" = "$old" ] || continue
    sed -i "${LN}s|^$key=$Q$VAL$Q|$key=$Q$new$Q|" "$ENVF"
    NB3_CHANGED=1
    echo "Настройка $key: $new (было прежнее по умолчанию: $VAL)"
    return 0
  done
}
firstmodel() {
  envline "$1" || return 0
  case ",${VAL// /}," in *",$NB3,"*) return 0 ;; esac
  sed -i "${LN}s|^$1=$Q|&$NB3,|" "$ENVF"
  NB3_CHANGED=1
  echo "Движки рендера: $1 — Nano Banana 3 первым (было: $VAL)"
}
OLD=google/gemini-3-pro-image,openai/gpt-image-2.6-sunburst
newdefault OPENROUTER_IMAGE_MODELS "$NB3,google/gemini-3-pro-image,black-forest-labs/flux-3-1-image" "$OLD,black-forest-labs/flux-3-image" "$NB3,$OLD,black-forest-labs/flux-3-image"
newdefault OPENROUTER_RENDER_CHOICES "$NB3,google/gemini-3-pro-image" "$OLD,bytedance-seed/seedream-5-0-pro" "$NB3,$OLD,bytedance-seed/seedream-5-0-pro"
newdefault IMAGE_DEADLINE_MS 120000 240000
newdefault IMAGE_HEDGE_MS 30000 95000
newdefault IMAGE_HEDGE_MS_4K 45000 125000
newdefault IMAGE_COOLDOWN_MS 120000 300000
firstmodel OPENROUTER_IMAGE_MODELS
firstmodel OPENROUTER_RENDER_CHOICES
[ "$NB3_CHANGED" = 1 ] && echo "Откат движков и сроков (настройки — как до обновления): cp $ENVF.bak-$TS $ENVF && $RESTART"
# Что задано на сервере: эти строки главнее значений в коде. Ключей здесь нет.
echo "--- модели и сроки, заданные в настройках (остальное — по умолчанию):"
grep -E '^(OPENROUTER_(MODELS|EFFORT|DATA_COLLECTION|IMAGE_MODELS|PHOTO_IMAGE_MODELS|RENDER_CHOICES|ASSISTANT_MODELS)|PHOTO_(OPUS|READERS_OFF)|IMAGE_[A-Z0-9_]+|SMETA_[A-Z0-9_]+)=.' "$ENVF" || echo "ничего"
if grep -qE '^HERMES_JSON_BASE=.' "$ENVF"; then echo "HERMES_JSON_BASE: задан — текст сметы считает Hermes, модели SMETA_* работают только с картинками и запасными"; else echo "HERMES_JSON_BASE: не задан"; fi
if [ $GIT = 1 ]; then ROLLBACK="git -C $CODE checkout -q -B main $PREV"
else ROLLBACK="tar xzf ~/smetapro-backup-$TS.tgz -C $S --exclude=./data --exclude=./market-observations --exclude=./market-prices"; fi
# Строка отката ведёт к версии, что стояла до этого обновления. При повторном запуске код уже новый, и новая копия для отката
# не годится — остаётся строка первого запуска, пока целы его копии.
UNDO="$HOME/smetapro-rollback"; AIM=$(git -C "$CODE" rev-parse --short origin/main)
read -r PAST PASTTS < <(sed -n 1p "$UNDO" 2>/dev/null)
if [ "$PAST" = "$AIM" ] && [ -f "$ENVF.bak-$PASTTS" ] && { [ $GIT = 1 ] || [ -f "$HOME/smetapro-backup-$PASTTS.tgz" ]; }; then BACK=$(sed -n 2p "$UNDO")
else BACK="$ROLLBACK && cp $ENVF.bak-$TS $ENVF && $RESTART"; printf '%s %s\n%s\n' "$AIM" "$TS" "$BACK" > "$UNDO"; fi
if [ $GIT = 1 ]; then
  if ! git -C "$CODE" merge -q --ff-only origin/main; then cp "$ENVF.bak-$TS" "$ENVF"; echo "СТОП: не обновился до main. Код и настройки прежние. Пришлите мне этот вывод."; exit 1; fi
else
  CH=$(diff -rq "$S/src" "$SRC/server/src" 2>/dev/null | grep -c . || true); echo "Файлов кода, которые обновятся: $CH (прежние — в копии)"
  # Не перезаписываются: цены, собранные на сервере (market-observations, market-prices), и файлы с доменом владельца
  # (Caddyfile, docker-compose.yml) — кладутся, только если их нет.
  if ! { (cd "$SRC/server" && tar cf - --exclude=./data --exclude=./.env --exclude=./node_modules --exclude=./market-observations --exclude=./market-prices --exclude=./Caddyfile --exclude=./docker-compose.yml .) | (cd "$S" && tar xf -); } \
     || ! { (cd "$SRC/server" && tar cf - market-observations market-prices Caddyfile docker-compose.yml) | (cd "$S" && tar xf - --skip-old-files); } \
     || ! cp "$SRC/server/market-prices/_lines.template" "$S/market-prices/_lines.template"; then
    cp "$ENVF.bak-$TS" "$ENVF"
    if eval "$ROLLBACK"; then echo "СТОП: новый код не скопировался (место на диске?). Вернул прежний, сервер не перезапускался и работает как раньше."
    else echo "СТОП: новый код не скопировался (место на диске?), прежний вернулся не полностью. Сервер пока работает — не перезапускайте его. Освободите место и выполните: $ROLLBACK"; fi
    exit 1
  fi
  if [ $MODE = docker ]; then for F in Caddyfile docker-compose.yml; do cmp -s "$SRC/server/$F" "$S/$F" || echo "Ваш $F оставлен как есть (в новой версии он другой: $SRC/server/$F)"; done; fi
fi
echo "Новый код: $(git -C "$CODE" rev-parse --short HEAD)"
eval "$RESTART" || echo "ОШИБКА: перезапуск не прошёл, причина — выше"
for T in "$SYSD"/*prices*.timer; do
  [ -f "$T" ] || continue
  case $T in *house-prices*) continue ;; esac
  sed -i 's|^OnCalendar=.*|OnCalendar=Tue *-*-* 05:00:00 Europe/Moscow|' "$T"
  grep -q '^RandomizedDelaySec=' "$T" || sed -i '/^OnCalendar=/a RandomizedDelaySec=10min' "$T"
  systemctl daemon-reload && systemctl restart "$(basename "$T")" && echo "Сбор цен: раз в неделю, вторник 05:00 МСК ($(basename "$T"))"
done
# Цены для «Сметы дома»: служба и таймер ставятся всегда, а включает их владелец — сбор тратит баланс OpenRouter.
HP=artstroy-house-prices; HPSRC="${HPSRC:-$S/deploy}"
OTHER=$(grep -ls 'weekly-prices' "$SYSD"/*.service 2>/dev/null | grep -v "$HP" | head -1)
if [ -n "$OTHER" ]; then echo "Цены для сметы дома: сбор уже настроен ($(basename "$OTHER"))"
elif command -v systemctl >/dev/null 2>&1 && [ -d "$SYSD" ] && [ -f "$HPSRC/$HP.service" ]; then
  if [ $MODE = docker ]; then
    sed -e "s|^WorkingDirectory=.*|WorkingDirectory=$S|" -e '/^EnvironmentFile=/d' -e "s|^ExecStart=.*|ExecStart=$(command -v docker) compose exec -T ai node scripts/weekly-prices.mjs|" "$HPSRC/$HP.service" > "$SYSD/$HP.service"
  else
    sed -e "s|^WorkingDirectory=.*|WorkingDirectory=$S|" -e "s|^EnvironmentFile=.*|EnvironmentFile=$ENVF|" -e "s|^ExecStart=[^ ]*|ExecStart=$(command -v node || echo /usr/local/bin/node)|" "$HPSRC/$HP.service" > "$SYSD/$HP.service"
  fi
  cp "$HPSRC/$HP.timer" "$SYSD/$HP.timer"
  systemctl daemon-reload
  if grep -q '^HOUSE_PRICES_WEEKLY=1' "$ENVF"; then systemctl enable --now "$HP.timer" >/dev/null 2>&1 && echo "Цены для сметы дома: раз в неделю, понедельник 04:00 МСК"
  else systemctl disable --now "$HP.timer" >/dev/null 2>&1; echo "Цены для сметы дома: сбор выключен. Включить (до \$6 в неделю с баланса OpenRouter): echo HOUSE_PRICES_WEEKLY=1 >> $ENVF && systemctl enable --now $HP.timer"; fi
fi
LAST=$(find "$S/data/house-prices" -name '*.json' -printf '%TY-%Tm-%Td\n' 2>/dev/null | sort | tail -1)
if [ -n "$LAST" ]; then echo "Цены для сметы дома: городов $(find "$S/data/house-prices" -name '*.json' | wc -l), последний сбор $LAST"; else echo "Цены для сметы дома: ещё не собирались — смета считает по ориентиру"; fi
# --- конец цен для сметы дома
up=0; for _ in $(seq 1 45); do if curl -fsS -m 5 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then up=1; break; fi; sleep 2; done
if [ $up = 1 ]; then
  echo "OK: сервер отвечает"
  # Проверка — как запрос приложения: номер установки в формате сервера (16–64 знака) и токен приложения, если он задан.
  # Раньше шёл номер «check» без токена — сервер отвечал 400/401 при любой версии кода, и проверка не проходила никогда.
  TOKEN=$(grep -E '^APP_TOKEN=' "$ENVF" 2>/dev/null | tail -1 | cut -d= -f2- | tr -d '"'"'"' ')
  CAPS=$(curl -fsS -m 10 "http://127.0.0.1:$PORT/v1/ai/capabilities" -H 'X-Install-ID: update-check-0000000' ${TOKEN:+-H "X-App-Token: $TOKEN"} 2>/dev/null || true)
  NEWEST=$(curl -fsS -m 10 "http://127.0.0.1:$PORT/v1/share/proposals" -H 'X-Install-ID: update-check-0000000' ${TOKEN:+-H "X-App-Token: $TOKEN"} 2>/dev/null || true)
  if grep -q '"features"' <<<"$CAPS" && grep -q '"proposals"' <<<"$NEWEST"; then FRESH=1; echo "OK: новая версия работает"; else FRESH=0; echo "ВНИМАНИЕ: новая версия не подтвердилась — похоже, отвечает прежняя"; fi
  # Снаружи: страницы ссылок и живое соединение доходят до этого сервера, а не до старого сайта на том же домене.
  SITE=$(envval PUBLIC_URL); SITE=${SITE%/}
  if [ -n "$SITE" ] && [ $FRESH = 1 ]; then
    LOST=""
    for P in p v n g; do grep -q 'Ссылка больше не работает' <<<"$(curl -sS -m 10 -H 'Accept-Language: ru' "$SITE/$P/AAAAAAAAAAAA" 2>/dev/null || true)" || LOST="$LOST /$P/"; done
    LIVE=$(curl -sS -m 10 --http1.1 -o /dev/null -w '%{http_code}' -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: AAAAAAAAAAAAAAAAAAAAAA==' "$SITE/g/AAAAAAAAAAAA/live" 2>/dev/null || true)
    if [ -n "$LOST" ]; then echo "ВНИМАНИЕ: страницы$LOST на $SITE не открываются — веб‑сервер не передаёт их сюда (server/README.md, «Если на домене уже работает другой сервер»)"
    elif [ "$LIVE" != 410 ]; then echo "ВНИМАНИЕ: «Гулять вместе» не соединится — веб‑сервер не пропускает живое соединение на $SITE/g/ (там же)"
    else echo "OK: страницы ссылок и живое соединение доходят до сервера"; fi
  fi
  if grep -q '"voice":{"female":"' <<<"$CAPS"; then echo "OK: голос Ники — один, метки есть"; else echo "ВНИМАНИЕ: голос Ники не настроен — проверьте OPENROUTER_API_KEY и строки OPENROUTER_TTS_… в $ENVF"; fi
else echo "ОШИБКА: сервер не отвечает — сделайте откат (команда ниже)"; fi
echo "--- ошибки в журнале (если есть):"
if [ $MODE = docker ]; then (cd "$S" && docker compose logs --tail 80 ai 2>&1) | grep -iE "error|warn" | tail -10; else journalctl -u "$UNIT" -n 80 --no-pager 2>/dev/null | grep -iE "error|warn" | tail -10; fi
echo "--- перед сервером: caddy $(systemctl is-active caddy 2>/dev/null), nginx $(systemctl is-active nginx 2>/dev/null)"
echo "Откат при проблемах: $BACK"
