#!/bin/bash
# Подключить ЮKassa одной командой (запускать от root на сервере СтройПлан 3D):
#   bash enable-yookassa.sh <shopId> <секретный ключ>  [--billing]
# --billing — заодно включить оплату (BILLING_ENABLED=1): появятся тарифы в приложении и списания кредитов.
# Ключ пишется только в /etc/smetapro-ai.env (права 600), в git и в журнал не попадает. Бэкап env — рядом.
set -euo pipefail
SHOP="${1:?shopId из личного кабинета ЮKassa}"; SECRET="${2:?секретный ключ ЮKassa}"; ENV=/etc/smetapro-ai.env
cp -p "$ENV" "$ENV.bak-$(date +%Y%m%d-%H%M%S)"
set_var() { grep -v "^$1=" "$ENV" > "$ENV.tmp" || true; printf '%s=%s\n' "$1" "$2" >> "$ENV.tmp"; cat "$ENV.tmp" > "$ENV"; rm -f "$ENV.tmp"; }
set_var YOOKASSA_SHOP_ID "$SHOP"
set_var YOOKASSA_SECRET_KEY "$SECRET"
grep -q '^PAY_PAGE_URL=' "$ENV" || set_var PAY_PAGE_URL "https://ai.45-157-118-220.sslip.io/pay"
grep -q '^PAY_RETURN_URL=' "$ENV" || set_var PAY_RETURN_URL "https://ai.45-157-118-220.sslip.io/pay/done"
[ "${3:-}" = "--billing" ] && set_var BILLING_ENABLED 1
chmod 600 "$ENV"
systemctl restart smetapro-ai; sleep 3
curl -fsS http://127.0.0.1:3200/health && echo
# Проверка ключа: запрос к ЮKassa (без платежа).
code=$(curl -s -o /dev/null -w '%{http_code}' -u "$SHOP:$SECRET" https://api.yookassa.ru/v3/me)
[ "$code" = 200 ] && echo "ЮKassa: ключ принят." || echo "ЮKassa ответила $code — проверьте shopId и ключ."
echo "В кабинете ЮKassa → Интеграция → HTTP‑уведомления: https://ai.45-157-118-220.sslip.io/v1/pay/yookassa/webhook"
echo "  события: payment.succeeded, payment.canceled, refund.succeeded"
