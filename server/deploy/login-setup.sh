#!/usr/bin/env bash
# Вход по почте и по номеру: спросить ключи, вписать их в настройки сервера и прислать пробный код. Под root на сервере:
#   bash <(curl -fsSL https://raw.githubusercontent.com/kabonia/Markaryan/main/server/deploy/login-setup.sh)
# Ключи вводятся здесь и остаются в файле настроек этого сервера. Пустой ответ — ничего не менять. Прежние настройки — в копии рядом.
set -uo pipefail
SYSD="${SYSD:-/etc/systemd/system}"
MODE=""; S=""; ENVF=""; UNIT=""; PORT=""
CID=$(docker ps -q --filter label=com.docker.compose.service=ai 2>/dev/null | head -1)
if [ -n "$CID" ]; then
  S=$(docker inspect -f '{{index .Config.Labels "com.docker.compose.project.working_dir"}}' "$CID" 2>/dev/null); MODE=docker; ENVF="$S/.env"; PORT=8080
else
  for u in smetapro-ai artstroy-ai; do if systemctl cat "$u" >/dev/null 2>&1; then UNIT=$u; break; fi; done
  [ -n "$UNIT" ] || UNIT=$(grep -ls 'src/index.js' "$SYSD"/*.service 2>/dev/null | grep -v prices | head -1 | xargs -r -n1 basename | sed 's/\.service$//')
  if [ -n "$UNIT" ]; then
    MODE=systemd
    S=$(systemctl show -p WorkingDirectory --value "$UNIT" 2>/dev/null)
    ENVF=$(systemctl cat "$UNIT" 2>/dev/null | sed -n 's/^EnvironmentFile=-\{0,1\}//p' | head -1)
    PORT=$(grep -E '^PORT=' "$ENVF" 2>/dev/null | tail -1 | cut -d= -f2 | tr -d '"'"'"' '); PORT=${PORT:-8080}
  fi
fi
if [ -z "$S" ] || [ ! -f "$S/src/index.js" ] || [ ! -f "$ENVF" ]; then echo "СТОП: не нашёл работающий сервер. Ничего не изменено."; exit 1; fi
if [ ! -f "$S/src/login.js" ]; then echo "СТОП: на сервере прежняя версия без входа. Сначала обновите сервер, потом запустите эту команду ещё раз. Ничего не изменено."; exit 1; fi

TTY="${LOGIN_SETUP_TTY:-/dev/tty}"
exec 3<"$TTY" || { echo "СТОП: команду нужно запустить в окне терминала."; exit 1; }
ask() { local answer; printf '%s ' "$1" >&2; IFS= read -r answer <&3 || true; printf '%s' "$answer" | tr -d '\r' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'; }
secret() { local answer; printf '%s ' "$1" >&2; stty -echo <&3 2>/dev/null; IFS= read -r answer <&3 || true; stty echo <&3 2>/dev/null; printf '\n' >&2; printf '%s' "$answer" | tr -d '\r[:space:]'; }

cp -p "$ENVF" "$ENVF.bak-login-$(date +%F-%H%M%S)"
# Значение целиком: в нём бывают «&», «|» и кавычки — sed их испортит. Прежняя строка с этим именем убирается, права файла остаются.
put() {
  local rest; rest=$(grep -v "^$1=" "$ENVF" || true)
  { [ -z "$rest" ] || printf '%s\n' "$rest"; printf '%s=%s\n' "$1" "$2"; } > "$ENVF.new" && cat "$ENVF.new" > "$ENVF"; rm -f "$ENVF.new"
}
# Что записано сейчас: команду запускают и второй раз — дописать отправителя, когда его одобрят.
now() { grep "^$1=" "$ENVF" | tail -1 | cut -d= -f2-; }
CHANGED=0
FROM=""; URL=""; MAIL=0; SMS=0; TG=0
echo; echo "1. Dexatel — почта и СМС одним ключом. Ключ — на dashboard.dexatel.com, раздел APIs. Нажмите Enter, чтобы пропустить."
OLD=$(now DEXATEL_KEY)
DX=$(secret "Ключ Dexatel (на экране не виден${OLD:+; Enter — оставить прежний}):"); DX=${DX:-$OLD}
if [ -n "$DX" ]; then
  # Ключ — через ввод, а не в строке команды: её видно в списке процессов.
  LIST=$(curl -sS -m 20 -w '\n%{http_code}' -H @- "${DEXATEL_BASE:-https://api.dexatel.com}/v1/senders" <<<"X-Dexatel-Key: $DX" 2>/dev/null)
  case ${LIST##*$'\n'} in
    401|403) echo "Ключ Dexatel не подошёл — проверьте, что скопировали его целиком. Dexatel пропускаю."; DX="" ;;
    *) NAMES=$(grep -o '"name" *: *"[^"]*"' <<<"$LIST" | cut -d'"' -f4 | sort -u | paste -sd, - | sed 's/,/, /g'); if [ -n "$NAMES" ]; then echo "Отправители в вашем кабинете: $NAMES"; else echo "Отправителей в кабинете пока нет: для СМС и писем добавьте их в разделе Senders. Telegram работает и без них."; fi ;;
  esac
fi
if [ -n "$DX" ]; then
  WHO=$(ask "Имя отправителя СМС из раздела Senders (Enter — пропустить):")
  if [ -n "$WHO" ]; then put SMS_PROVIDER dexatel; put DEXATEL_SENDER "$WHO"; SMS=1; echo "СМС: записано."; fi
  WHOM=$(ask "Имя отправителя писем оттуда же (Enter — пропустить):")
  if [ -n "$WHOM" ]; then put MAIL_PROVIDER dexatel; put DEXATEL_MAIL_SENDER "$WHOM"; MAIL=1; echo "Почта: записано."; fi
  TG=$(ask "Код в Telegram — отправитель не нужен, в разы дешевле СМС. Включить? (Enter — да, н — нет):")
  case $TG in н*|Н*|n*|N*) put DEXATEL_TELEGRAM 0; TG=0 ;; *) put DEXATEL_TELEGRAM 1; TG=1; echo "Telegram: записано." ;; esac
  WA=$(ask "Имя отправителя WhatsApp оттуда же (Enter — пропустить):")
  [ -n "$WA" ] && put DEXATEL_WHATSAPP_SENDER "$WA" && echo "WhatsApp: записано. Кнопка появится, когда WhatsApp утвердит текст сообщения."
  if [ $SMS = 1 ] || [ $MAIL = 1 ] || [ $TG = 1 ] || [ -n "$WA" ]; then put DEXATEL_KEY "$DX"; CHANGED=1; fi
fi
KEY=""
if [ $MAIL = 0 ] && [ "$(now MAIL_PROVIDER)" != dexatel ]; then
  echo; echo "2. Почта через Resend. Ключ — на resend.com, раздел API Keys. Нажмите Enter, чтобы пропустить."
  KEY=$(secret "Ключ Resend (на экране не виден):")
fi
if [ -n "$KEY" ]; then
  case $KEY in re_*) ;; *) echo "Ключ Resend начинается с re_ — проверьте, что вставили его, а не что-то другое." ;; esac
  FROM=$(ask "С какого адреса слать письма (например code@ваш-домен):")
  if [[ $FROM =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]; then
    put MAIL_PROVIDER resend; put RESEND_API_KEY "$KEY"; put MAIL_FROM "СтройПлан 3D <$FROM>"; CHANGED=1; MAIL=1; echo "Почта: записано."
  else echo "Это не адрес почты — почту пропускаю."; fi
fi
BG=""
ASK=1; if [ $SMS = 1 ] || [ "$(now SMS_PROVIDER)" = dexatel ]; then ASK=0; fi
if [ $ASK = 1 ]; then
  echo; echo "3. СМС через BulkGate. Номер и ключ приложения — на bulkgate.com, раздел Modules & APIs. Нажмите Enter, чтобы пропустить."
  BG=$(ask "Номер приложения BulkGate (Application ID):" | tr -cd '0-9')
fi
if [ $ASK = 0 ]; then :
elif [ -n "$BG" ]; then
  TK=$(secret "Ключ приложения BulkGate (на экране не виден):")
  if [ -n "$TK" ]; then put SMS_PROVIDER bulkgate; put BULKGATE_ID "$BG"; put BULKGATE_TOKEN "$TK"; CHANGED=1; SMS=1; echo "СМС: записано."; else echo "Без ключа не заработает — СМС пропускаю."; fi
else
  URL=$(ask "Другой сервис — адрес запроса (https://…), Enter — пропустить:")
fi
if [ -n "$URL" ]; then
  if [[ $URL == https://* ]]; then
    put SMS_PROVIDER http; put SMS_URL "$URL"
    BODY=$(ask "Тело запроса, если есть ({phone} — номер, {text} — сообщение):")
    put SMS_BODY "$BODY"
    case $BODY in \{*) put SMS_CONTENT_TYPE application/json ;; *) put SMS_CONTENT_TYPE "" ;; esac
    HEAD=$(ask "Имя заголовка с ключом, если есть (например X-Api-Key или Authorization):")
    if [ -n "$HEAD" ]; then put SMS_HEADER "$HEAD: $(secret 'Ключ (на экране не виден):')"; else put SMS_HEADER ""; fi
    CHANGED=1; SMS=1; echo "СМС: записано."
  else echo "Адрес должен начинаться с https:// — СМС пропускаю."; fi
fi
echo; echo "4. Вход через Google. Номер клиента — на console.cloud.google.com: Google Auth Platform → Clients → iOS. Нажмите Enter, чтобы пропустить."
GG=$(ask "Номер клиента Google (оканчивается на .apps.googleusercontent.com):")
case $GG in
  "") ;;
  *.apps.googleusercontent.com) put GOOGLE_CLIENT_ID "$GG"; CHANGED=1; echo "Google: записано." ;;
  *) echo "Это не номер клиента Google — пропускаю." ;;
esac
if [ $CHANGED = 0 ]; then echo; echo "Ничего не изменено."; exit 0; fi

echo; echo "Перезапускаю сервер…"
if [ $MODE = docker ]; then (cd "$S" && docker compose up -d --force-recreate ai >/dev/null 2>&1); else systemctl restart "$UNIT"; fi
up=0; for _ in $(seq 1 45); do if curl -fsS -m 5 "http://127.0.0.1:$PORT/health" >/dev/null 2>&1; then up=1; break; fi; sleep "${LOGIN_SETUP_PAUSE:-2}"; done
if [ $up = 0 ]; then echo "ОШИБКА: сервер не отвечает. Вернуть прежние настройки: cp \"$(ls -t "$ENVF".bak-login-* | head -1)\" \"$ENVF\" и перезапустить."; exit 1; fi

TOKEN=$(grep -E '^APP_TOKEN=' "$ENVF" 2>/dev/null | tail -1 | cut -d= -f2- | tr -d '"'"'"' ')
ID=$(cat /proc/sys/kernel/random/uuid 2>/dev/null || echo 00000000-0000-4000-8000-0000000000fe)
try() {
  local answer; answer=$(curl -sS -m 30 "http://127.0.0.1:$PORT/v1/login/code" -H "X-Install-ID: $ID" ${TOKEN:+-H "X-App-Token: $TOKEN"} -H 'Content-Type: application/json' --data-raw "$1" 2>&1)
  if grep -q '"id"' <<<"$answer"; then echo "OK: код отправлен. Проверьте $2."; else echo "НЕ ОТПРАВИЛОСЬ: $(sed -n 's/.*"error":"\([^"]*\)".*/\1/p' <<<"$answer")"
    echo "Что ответил сервис:"; if [ $MODE = docker ]; then (cd "$S" && docker compose logs --tail 20 ai 2>&1); else journalctl -u "$UNIT" -n 20 --no-pager; fi | grep -E '\[(mail|sms|telegram|whatsapp)\]' | tail -2; fi
}
echo
if [ $MAIL = 1 ]; then TO=$(ask "Ваша почта для пробы (Enter — без пробы):"); [[ $TO == *@* && $TO != *\"* ]] && try "{\"email\":\"$TO\"}" "почту, и папку «Спам» тоже"; fi
if [ $SMS = 1 ]; then TO=$(ask "Ваш номер для пробы, с + и кодом страны (Enter — без пробы):" | tr -cd '+0-9'); [ -n "$TO" ] && try "{\"phone\":\"$TO\",\"via\":\"sms\"}" "сообщения"; fi
if [ $TG = 1 ]; then TO=$(ask "Номер, на котором у вас Telegram, для пробы (Enter — без пробы):" | tr -cd '+0-9'); [ -n "$TO" ] && try "{\"phone\":\"$TO\",\"via\":\"telegram\"}" "Telegram: чат «Verification Codes»"; fi
echo "Готово. Кнопки входа в приложении появятся сами при следующем открытии."
