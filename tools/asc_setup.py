#!/usr/bin/env python3
"""App Store Connect через API: покупки, подписки, цена приложения и отправка версии на проверку.

  python3 tools/asc_setup.py setup    # создать/дозаполнить покупки и подписки, цену приложения
  python3 tools/asc_setup.py submit   # сборка в версию, покупки к проверке, отправить версию на проверку

Ключ — из переменных ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 (секреты GitHub). Повторный запуск безопасен:
то, что уже есть, не создаётся заново. Итоги — заметками запуска GitHub (::notice / ::warning).
"""
import base64, hashlib, json, os, plistlib, subprocess, sys, time, urllib.error, urllib.request

BUNDLE = os.environ.get("BUNDLE_ID") or "com.sochiart.markaryan"  # переменная репозитория BUNDLE_ID
VERSION = os.environ.get("ASC_VERSION", "1.3")
BUILD = os.environ.get("ASC_BUILD", "121")
SHOT = os.path.join(os.path.dirname(__file__), "..", ".github", "asc", "review.png")
SERVER_BILLING = os.path.join(os.path.dirname(__file__), "..", "server", "src", "billing.js")
# Заметка для проверяющего — только о покупках, которые приложение показывает (скрытые на сервере он не найдёт).
NOTE_PRICES = [  # productId, как назвать в подтверждении цен (крупные — отдельно: о них спрашивала проверка)
    ("smetapro.business.monthly2", "Business — monthly ($44.99 USD per month, 360 AI credits every month for construction companies and contractors)", True),
    ("smetapro.v2.credits.1500", "1500 credits ($189.99 USD, a bulk pack for companies with high usage)", True),
    ("smetapro.pro.monthly2", "Pro monthly $12.99", False),
    ("smetapro.pro.yearly2", "Pro yearly $119.99", False),
    ("smetapro.v2.credits.100", "100 credits $14.99", False),
    ("smetapro.v2.credits.500", "500 credits $69.99", False),
    ("smetapro.v2.pack.smeta", "Project estimate pack $13.99", False),
    ("smetapro.v2.pack.renovation", "Apartment renovation pack $22.99", False),
]


def server_products():
    """Ключи покупок сервера → productId App Store и скрытые по умолчанию — из server/src/billing.js (PRODUCTS, PACKS,
    BILLING_HIDDEN): одна карта на сервер и отправку."""
    import re
    with open(SERVER_BILLING, encoding="utf-8") as f:
        source = f.read()
    ids = dict(re.findall(r"\{ id: '([a-z0-9_]+)'[^\n]*?apple: '([^']+)'", source))
    default = re.search(r"process\.env\.BILLING_HIDDEN \?\? '([^']*)'", source)
    if not ids or not default: raise RuntimeError("не нашёл в server/src/billing.js покупки или BILLING_HIDDEN")
    return ids, default.group(1)


def hidden_products():
    """productId покупок, скрытых на сервере: приложение их не показывает, проверяющий их не найдёт (отказ 2.1) — с версией
    их не отправляем. BILLING_HIDDEN — как на сервере (credits_1500,pack_renovation,…); не задана или пустая (переменная
    репозитория не создана) — по умолчанию из billing.js; «none» — ничего не скрыто."""
    ids, default = server_products()
    raw = (os.environ.get("BILLING_HIDDEN") or "").strip() or default
    keys = [k.strip() for k in raw.split(",") if k.strip() and k.strip().lower() != "none"]
    unknown = [k for k in keys if k not in ids]
    if unknown: note("Скрытые покупки", f"нет таких покупок на сервере: {', '.join(unknown)}", "warning")
    return {ids[k] for k in keys if k in ids}


def review_note(hidden=None):
    hidden = hidden_products() if hidden is None else hidden
    shown = lambda pid: pid not in hidden
    parts = ["Login is not required. Purchases: Profile → Plans and balance (Профиль → Тарифы и баланс)."]
    if shown("smetapro.pro.monthly2") or shown("smetapro.pro.yearly2"):
        parts.append("Pro subscriptions have a 7-day free trial with 20 trial credits; the full monthly credits arrive with the first payment.")
    big = [text for pid, text, large in NOTE_PRICES if large and shown(pid)]
    small = [text for pid, text, large in NOTE_PRICES if not large and shown(pid)]
    if big:
        parts.append("Price confirmation (requested by App Review): all prices are correct and intended, including " + " and ".join(big) + "."
                     + (" Smaller options: " + ", ".join(small) + "." if small else ""))
    elif small:
        parts.append("Prices: " + ", ".join(small) + ".")
    return " ".join(parts)

IAPS = [  # productId, имя (внутреннее), цена USD, RU (название, описание), EN
    ("smetapro.v2.credits.100", "100 credits", "14.99", ("100 кредитов", "Кредиты на функции ИИ"), ("100 credits", "Credits for AI features")),
    ("smetapro.v2.credits.500", "500 credits", "69.99", ("500 кредитов", "Кредиты на функции ИИ"), ("500 credits", "Credits for AI features")),
    ("smetapro.v2.credits.1500", "1500 credits", "189.99", ("1500 кредитов", "Кредиты на функции ИИ"), ("1500 credits", "Credits for AI features")),
    ("smetapro.v2.pack.renovation", "Renovation pack", "22.99", ("Ремонт квартиры", "6 дизайнов, 20 кадров, цены, смета до 260 позиций"),
     ("Apartment renovation", "6 designs, 20 renders, prices, estimate up to 260 items")),
    ("smetapro.v2.pack.smeta", "Estimate pack", "13.99", ("Смета по проекту", "Смета по документам до 420 позиций и цены"),
     ("Project estimate", "Estimate from documents, up to 420 items, and prices")),
]
# Другие языки App Store (приложение вне России показывает описание покупки из App Store). Описание — не длиннее 55 знаков.
_ES_CREDITS = "Créditos para funciones de IA"
IAP_MORE = {
    "smetapro.v2.credits.100": {"es": ("100 créditos", _ES_CREDITS), "zh-Hans": ("100 积分", "用于 AI 功能的积分")},
    "smetapro.v2.credits.500": {"es": ("500 créditos", _ES_CREDITS), "zh-Hans": ("500 积分", "用于 AI 功能的积分")},
    "smetapro.v2.credits.1500": {"es": ("1500 créditos", _ES_CREDITS), "zh-Hans": ("1500 积分", "用于 AI 功能的积分")},
    "smetapro.v2.pack.renovation": {"es": ("Reforma de piso", "Presupuesto hasta 260 partidas, 6 diseños, 20 imágenes"),
                                    "zh-Hans": ("公寓装修", "6 套设计、20 张效果图、价格、最多 260 项的预算")},
    "smetapro.v2.pack.smeta": {"es": ("Presupuesto de proyecto", "Presupuesto de documentos hasta 420 partidas y precios"),
                               "zh-Hans": ("项目预算", "按文件编制预算（最多 420 项）及价格")},
}
SUB_MORE = {
    "smetapro.pro.monthly2": {"es": ("Pro — mensual", "100 créditos cada mes"), "zh-Hans": ("专业版 — 月度", "每月 100 积分")},
    "smetapro.pro.yearly2": {"es": ("Pro — anual", "80 créditos cada mes"), "zh-Hans": ("专业版 — 年度", "每月 80 积分")},
    "smetapro.business.monthly2": {"es": ("Empresa — mensual", "360 créditos cada mes"), "zh-Hans": ("企业版 — 月度", "每月 360 积分")},
}


def wanted(pid, ru, en, more):
    """Тексты покупки по языкам App Store: ru, en-US и (если заданы) es-ES, es-MX, zh-Hans."""
    out = {"ru": ru, "en-US": en}
    extra = more.get(pid, {})
    if "es" in extra: out["es-ES"] = out["es-MX"] = extra["es"]
    if "zh-Hans" in extra: out["zh-Hans"] = extra["zh-Hans"]
    for locale, (title, desc) in out.items():
        assert len(title) <= 35 and len(desc) <= 55, (pid, locale)
    return out
SUBS = [  # productId, период, цена USD, RU, EN
    ("smetapro.pro.monthly2", "ONE_MONTH", "12.99", ("Про — месяц", "100 кредитов каждый месяц"), ("Pro — monthly", "100 credits every month")),
    ("smetapro.pro.yearly2", "ONE_YEAR", "119.99", ("Про — год", "80 кредитов каждый месяц"), ("Pro — yearly", "80 credits every month")),
    ("smetapro.business.monthly2", "ONE_MONTH", "44.99", ("Бизнес — месяц", "360 кредитов каждый месяц"), ("Business — monthly", "360 credits every month")),
]
GROUP = ("СметаПро Про", "SmetaPro Pro")
# Бесплатная неделя (вводное предложение) у подписок Про: один раз на Apple ID в группе. Сервер даёт на пробу 20 кредитов,
# полный пакет — с первой оплатой.
TRIAL = ("ONE_WEEK", ("smetapro.pro.monthly2", "smetapro.pro.yearly2"))
EULA = "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/"
EULA_LINE = {"ru": "Условия использования (EULA): ", "en-US": "Terms of Use (EULA): ", "es-ES": "Términos de uso (EULA): ",
             "es-MX": "Términos de uso (EULA): ", "zh-Hans": "使用条款 (EULA)："}
EDITABLE = ("PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY")


def note(title, text, level="notice"):
    print(f"::{level} title={title}::{text}"[:3000], flush=True)


# ---------- токен и запросы ----------

def b64(b): return base64.urlsafe_b64encode(b).rstrip(b"=")


def token():
    key = os.environ["ASC_KEY_P8"].replace("\r", "")
    if "BEGIN" not in key:
        try: key = base64.b64decode("".join(key.split())).decode()
        except Exception: pass
    if "\\n" in key and key.count("\n") < 2: key = key.replace("\\n", "\n")
    path = "/tmp/asc-setup.p8"
    open(path, "w").write(key.strip() + "\n")
    now = int(time.time())
    head = b64(json.dumps({"alg": "ES256", "kid": os.environ["ASC_KEY_ID"].strip(), "typ": "JWT"}, separators=(",", ":")).encode())
    body = b64(json.dumps({"iss": os.environ["ASC_ISSUER_ID"].strip(), "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"}, separators=(",", ":")).encode())
    msg = head + b"." + body
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", path], input=msg, capture_output=True).stdout
    os.remove(path)
    i = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    def number(i):
        n = der[i + 1]
        return der[i + 2:i + 2 + n].lstrip(b"\0").rjust(32, b"\0"), i + 2 + n
    r, i = number(i); s, _ = number(i)
    return (msg + b"." + b64(r + s)).decode()


TOKEN = {"value": None, "at": 0}


def api(method, url, body=None, ok_missing=False):
    if time.time() - TOKEN["at"] > 900:
        TOKEN["value"], TOKEN["at"] = token(), time.time()
    if not url.startswith("http"):
        url = "https://api.appstoreconnect.apple.com/" + url
    url = url.replace("[", "%5B").replace("]", "%5D")
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(url, data=data, method=method,
                                 headers={"Authorization": "Bearer " + TOKEN["value"], "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            raw = r.read()
            return json.loads(raw) if raw else {}
    except urllib.error.HTTPError as e:
        text = e.read().decode(errors="replace")
        if ok_missing and e.code == 404: return None
        try:
            errs = json.loads(text).get("errors") or []
            text = "; ".join(f"{x.get('code')}: {x.get('title')} {x.get('detail', '')}" for x in errs)
        except Exception: pass
        raise RuntimeError(f"{method} {url.split('appstoreconnect.apple.com/')[-1].split('?')[0]} → {e.code}: {text}")


def get_all(url):
    out, nxt = [], url
    while nxt:
        page = api("GET", nxt)
        out += page.get("data") or []
        nxt = (page.get("links") or {}).get("next")
    return out


def rel(kind, id_): return {"data": {"type": kind, "id": id_}}


def attempt(title, fn):
    try:
        return fn()
    except Exception as e:
        note(title, str(e), "warning")
        return None


# ---------- общие части ----------

def territories():
    return [t["id"] for t in get_all("v1/territories?limit=200")]


def upload_screenshot(create_url, rel_name, rel_type, owner_id, existing):
    """Скриншот для проверки: зарезервировать, залить частями, подтвердить."""
    if existing: return "есть"
    blob = open(SHOT, "rb").read()
    res = api("POST", create_url, {"data": {"type": create_url.split("/")[-1], "attributes": {"fileName": "review.png", "fileSize": len(blob)},
                                            "relationships": {rel_name: rel(rel_type, owner_id)}}})
    sid = res["data"]["id"]
    for op in res["data"]["attributes"].get("uploadOperations") or []:
        part = blob[op["offset"]:op["offset"] + op["length"]]
        req = urllib.request.Request(op["url"], data=part, method=op["method"],
                                     headers={h["name"]: h["value"] for h in op.get("requestHeaders") or []})
        urllib.request.urlopen(req, timeout=120).read()
    api("PATCH", f"{create_url}/{sid}", {"data": {"type": create_url.split("/")[-1], "id": sid,
                                                  "attributes": {"uploaded": True, "sourceFileChecksum": hashlib.md5(blob).hexdigest()}}})
    return "загружен"


# ---------- покупки ----------

def setup_iaps(app, all_territories):
    existing = {p["attributes"]["productId"]: p for p in get_all(f"v1/apps/{app}/inAppPurchasesV2?limit=200")}
    for pid, name, usd, ru, en in IAPS:
        def one():
            if pid in existing:
                iid = existing[pid]["id"]
            else:
                iid = api("POST", "v2/inAppPurchases", {"data": {"type": "inAppPurchases", "attributes": {
                    "name": name, "productId": pid, "inAppPurchaseType": "CONSUMABLE", "reviewNote": review_note()},
                    "relationships": {"app": rel("apps", app)}}})["data"]["id"]
            iap_texts(pid, iid, ru, en)
            schedule = api("GET", f"v2/inAppPurchases/{iid}/iapPriceSchedule", ok_missing=True)
            if not (schedule and schedule.get("data")):
                points = get_all(f"v2/inAppPurchases/{iid}/pricePoints?filter[territory]=USA&limit=200")
                point = next(p for p in points if abs(float(p["attributes"]["customerPrice"]) - float(usd)) < 0.001)
                api("POST", "v1/inAppPurchasePriceSchedules", {"data": {"type": "inAppPurchasePriceSchedules", "relationships": {
                    "inAppPurchase": rel("inAppPurchases", iid), "baseTerritory": rel("territories", "USA"),
                    "manualPrices": {"data": [{"type": "inAppPurchasePrices", "id": "${p1}"}]}}},
                    "included": [{"type": "inAppPurchasePrices", "id": "${p1}", "attributes": {"startDate": None},
                                  "relationships": {"inAppPurchasePricePoint": rel("inAppPurchasePricePoints", point["id"])}}]})
            avail = api("GET", f"v2/inAppPurchases/{iid}/inAppPurchaseAvailability", ok_missing=True)
            if not (avail and avail.get("data")):
                api("POST", "v1/inAppPurchaseAvailabilities", {"data": {"type": "inAppPurchaseAvailabilities",
                    "attributes": {"availableInNewTerritories": True}, "relationships": {
                        "inAppPurchase": rel("inAppPurchases", iid),
                        "availableTerritories": {"data": [{"type": "territories", "id": t} for t in all_territories]}}}})
            shot = api("GET", f"v2/inAppPurchases/{iid}/appStoreReviewScreenshot", ok_missing=True)
            upload_screenshot("v1/inAppPurchaseAppStoreReviewScreenshots", "inAppPurchaseV2", "inAppPurchases", iid, shot and shot.get("data"))
            state = api("GET", f"v2/inAppPurchases/{iid}")["data"]["attributes"].get("state")
            note(f"Покупка {pid}", f"${usd} — {state}")
        attempt(f"Покупка {pid}", one)


def iap_texts(pid, iid, ru, en):
    """Названия и описания покупки: недостающие языки создаются, устаревшие тексты исправляются (PATCH)."""
    locs = {l["attributes"]["locale"]: l for l in get_all(f"v2/inAppPurchases/{iid}/inAppPurchaseLocalizations?limit=50")}
    changed = []
    for locale, (title, desc) in wanted(pid, ru, en, IAP_MORE).items():
        loc = locs.get(locale)
        if not loc:
            attempt(f"Текст {pid} {locale}", lambda locale=locale, title=title, desc=desc: api("POST", "v1/inAppPurchaseLocalizations", {"data": {
                "type": "inAppPurchaseLocalizations", "attributes": {"locale": locale, "name": title, "description": desc},
                "relationships": {"inAppPurchaseV2": rel("inAppPurchases", iid)}}}))
            changed.append(f"+{locale}")
        elif (loc["attributes"].get("name"), loc["attributes"].get("description")) != (title, desc):
            attempt(f"Текст {pid} {locale}", lambda loc=loc, title=title, desc=desc: api("PATCH", f"v1/inAppPurchaseLocalizations/{loc['id']}", {"data": {
                "type": "inAppPurchaseLocalizations", "id": loc["id"], "attributes": {"name": title, "description": desc}}}))
            changed.append(locale)
    note(f"Тексты {pid}", f"обновлены: {changed or 'без изменений'}")


def iaps_texts(app):
    """Только тексты покупок (без цен и доступности) — после смены описаний (режим iaptexts)."""
    existing = {p["attributes"]["productId"]: p["id"] for p in get_all(f"v1/apps/{app}/inAppPurchasesV2?limit=200")}
    for pid, name, usd, ru, en in IAPS:
        if pid in existing: attempt(f"Тексты {pid}", lambda pid=pid, ru=ru, en=en: iap_texts(pid, existing[pid], ru, en))


# ---------- подписки ----------

def setup_subs(app, all_territories):
    groups = api("GET", f"v1/apps/{app}/subscriptionGroups?limit=10&include=subscriptions")
    group_ids = [g["id"] for g in groups.get("data") or []]
    subs = {s["attributes"]["productId"]: s["id"] for s in groups.get("included") or [] if s["type"] == "subscriptions"}
    if not group_ids:
        note("Подписки", "нет группы подписок", "warning"); return
    for gid in group_ids:
        def group_loc():
            locs = {l["attributes"]["locale"] for l in get_all(f"v1/subscriptionGroups/{gid}/subscriptionGroupLocalizations?limit=50")}
            for locale, title in (("ru", GROUP[0]), ("en-US", GROUP[1])):
                if locale not in locs:
                    api("POST", "v1/subscriptionGroupLocalizations", {"data": {"type": "subscriptionGroupLocalizations",
                        "attributes": {"locale": locale, "name": title}, "relationships": {"subscriptionGroup": rel("subscriptionGroups", gid)}}})
        attempt("Группа подписок", group_loc)
        g = api("GET", f"v1/subscriptionGroups/{gid}")["data"]["attributes"]
        gl = [l["attributes"].get("locale") + ":" + str(l["attributes"].get("state")) + ":" + str(l["attributes"].get("name")) for l in get_all(f"v1/subscriptionGroups/{gid}/subscriptionGroupLocalizations?limit=50")]
        note("Группа подписок", f"{g.get('referenceName')}: {gl}")
    for pid, period, usd, ru, en in SUBS:
        sid = subs.get(pid)
        if not sid:
            note(f"Подписка {pid}", "нет в App Store Connect", "warning"); continue
        def one():
            attempt(f"Заметка {pid}", lambda: api("PATCH", f"v1/subscriptions/{sid}", {"data": {"type": "subscriptions", "id": sid,
                                                                                         "attributes": {"reviewNote": review_note()}}}))
            locs = {l["attributes"]["locale"] for l in get_all(f"v1/subscriptions/{sid}/subscriptionLocalizations?limit=50")}
            for locale, (title, desc) in (("ru", ru), ("en-US", en)):
                if locale not in locs:
                    api("POST", "v1/subscriptionLocalizations", {"data": {"type": "subscriptionLocalizations",
                        "attributes": {"locale": locale, "name": title, "description": desc},
                        "relationships": {"subscription": rel("subscriptions", sid)}}})
            avail = api("GET", f"v1/subscriptions/{sid}/subscriptionAvailability", ok_missing=True)
            if not (avail and avail.get("data")):
                api("POST", "v1/subscriptionAvailabilities", {"data": {"type": "subscriptionAvailabilities",
                    "attributes": {"availableInNewTerritories": True}, "relationships": {
                        "subscription": rel("subscriptions", sid),
                        "availableTerritories": {"data": [{"type": "territories", "id": t} for t in all_territories]}}}})
            priced = get_all(f"v1/subscriptions/{sid}/prices?limit=200&include=territory")
            if not priced:
                points = get_all(f"v1/subscriptions/{sid}/pricePoints?filter[territory]=USA&limit=200")
                base = next(p for p in points if abs(float(p["attributes"]["customerPrice"]) - float(usd)) < 0.001)
                equal = get_all(f"v1/subscriptionPricePoints/{base['id']}/equalizations?limit=200")
                for p in [base] + equal:
                    try:
                        api("POST", "v1/subscriptionPrices", {"data": {"type": "subscriptionPrices",
                            "attributes": {"startDate": None, "preserveCurrentPrice": False}, "relationships": {
                                "subscription": rel("subscriptions", sid), "subscriptionPricePoint": rel("subscriptionPricePoints", p["id"])}}})
                    except Exception as e:
                        if "USA" in p["id"] or base["id"] == p["id"]: raise
            shot = api("GET", f"v1/subscriptions/{sid}/appStoreReviewScreenshot", ok_missing=True)
            upload_screenshot("v1/subscriptionAppStoreReviewScreenshots", "subscription", "subscriptions", sid, shot and shot.get("data"))
            info = api("GET", f"v1/subscriptions/{sid}")["data"]["attributes"]
            locs = [l["attributes"].get("locale") + ":" + str(l["attributes"].get("state")) for l in get_all(f"v1/subscriptions/{sid}/subscriptionLocalizations?limit=50")]
            prices = len(get_all(f"v1/subscriptions/{sid}/prices?limit=200"))
            shot = api("GET", f"v1/subscriptions/{sid}/appStoreReviewScreenshot", ok_missing=True)
            shot_state = ((shot or {}).get("data") or {}).get("attributes", {}).get("assetDeliveryState")
            note(f"Подписка {pid}", f"${usd} — {info.get('state')}; период {info.get('subscriptionPeriod')}; тексты {locs}; цен {prices}; скриншот {shot_state}")
        attempt(f"Подписка {pid}", one)


# ---------- подписки: тексты, бесплатная неделя, уведомления ----------

def sub_ids(app):
    g = api("GET", f"v1/apps/{app}/subscriptionGroups?limit=10&include=subscriptions")
    return {s["attributes"]["productId"]: s["id"] for s in g.get("included") or [] if s["type"] == "subscriptions"}


def sub_texts(app):
    """Названия и описания подписок по языкам — как в SUBS и SUB_MORE (сколько кредитов в месяц); недостающие языки создаются."""
    subs = sub_ids(app)
    for pid, period, usd, ru, en in SUBS:
        sid = subs.get(pid)
        if not sid: continue
        changed = []
        wants = wanted(pid, ru, en, SUB_MORE)
        locs = get_all(f"v1/subscriptions/{sid}/subscriptionLocalizations?limit=50")
        for locale in set(wants) - {l["attributes"]["locale"] for l in locs}:
            attempt(f"Текст {pid} {locale}", lambda locale=locale, sid=sid: api("POST", "v1/subscriptionLocalizations", {"data": {
                "type": "subscriptionLocalizations", "attributes": {"locale": locale, "name": wants[locale][0], "description": wants[locale][1]},
                "relationships": {"subscription": rel("subscriptions", sid)}}}))
            changed.append(f"+{locale}")
        for loc in locs:
            locale = loc["attributes"]["locale"]
            want = wants.get(locale)
            if want and (loc["attributes"].get("name"), loc["attributes"].get("description")) != want:
                attempt(f"Текст {pid} {locale}", lambda loc=loc, want=want: api("PATCH", f"v1/subscriptionLocalizations/{loc['id']}", {"data": {
                    "type": "subscriptionLocalizations", "id": loc["id"], "attributes": {"name": want[0], "description": want[1]}}}))
                changed.append(locale)
        attempt(f"Заметка {pid}", lambda sid=sid: api("PATCH", f"v1/subscriptions/{sid}", {"data": {"type": "subscriptions", "id": sid, "attributes": {"reviewNote": review_note()}}}))
        note(f"Тексты {pid}", f"обновлены: {changed or 'без изменений'}")


def trial(app, all_territories):
    """Бесплатная неделя у подписок Про во всех странах (вводное предложение FREE_TRIAL)."""
    subs = sub_ids(app)
    for pid in TRIAL[1]:
        sid = subs.get(pid)
        if not sid:
            note(f"Пробная неделя {pid}", "подписки нет", "warning"); continue
        existing = get_all(f"v1/subscriptions/{sid}/introductoryOffers?include=territory&limit=200")
        have = {((o.get("relationships") or {}).get("territory") or {}).get("data", {}).get("id") for o in existing}
        made, errors = 0, []
        for t in all_territories:
            if t in have: continue
            try:
                api("POST", "v1/subscriptionIntroductoryOffers", {"data": {"type": "subscriptionIntroductoryOffers",
                    "attributes": {"duration": TRIAL[0], "offerMode": "FREE_TRIAL", "numberOfPeriods": 1},
                    "relationships": {"subscription": rel("subscriptions", sid), "territory": rel("territories", t)}}})
                made += 1
            except Exception as e:
                errors.append(f"{t}: {str(e)[:200]}")
                if made == 0 and len(errors) >= 3: break  # отклоняется всё — не тратим запросы
        note(f"Пробная неделя {pid}", f"создано {made}, уже было {len(have)}" + (f"; ошибки: {errors[:3]}" if errors else ""),
             "warning" if errors and not made else "notice")


def server_url():
    """Адрес сервера из секрета AI_SERVER_PLIST (в журнал не выводится: журнал запусков публичный)."""
    raw = os.environ.get("AI_SERVER_PLIST", "").strip()
    if not raw: return None
    try:
        data = raw.encode() if raw.startswith("<") else base64.b64decode(raw)
        values = plistlib.loads(data)
    except Exception:
        return None
    for key in ("MARKET_SERVER_URL", "AI_SERVER_URL"):
        url = str(values.get(key) or "").strip().rstrip("/")
        if url.lower().startswith("https://") and "example" not in url: return url
    return None


def notify(app):
    """App Store Server Notifications V2 → сервер: продления, возвраты денег (кредиты покупки забираются), переходы."""
    url = server_url()
    if not url:
        note("Уведомления App Store", "нет адреса сервера (секрет AI_SERVER_PLIST)", "warning"); return
    hook = url + "/v1/pay/apple/notify"
    print(f"::add-mask::{hook}")
    api("PATCH", f"v1/apps/{app}", {"data": {"type": "apps", "id": app, "attributes": {
        "subscriptionStatusUrl": hook, "subscriptionStatusUrlVersion": "V2",
        "subscriptionStatusUrlForSandbox": hook, "subscriptionStatusUrlVersionForSandbox": "V2"}}})
    a = api("GET", f"v1/apps/{app}?fields[apps]=subscriptionStatusUrl,subscriptionStatusUrlVersion,subscriptionStatusUrlForSandbox,subscriptionStatusUrlVersionForSandbox")["data"]["attributes"]
    note("Уведомления App Store", f"боевые: {'да' if a.get('subscriptionStatusUrl') == hook else 'нет'} ({a.get('subscriptionStatusUrlVersion')}), "
         f"песочница: {'да' if a.get('subscriptionStatusUrlForSandbox') == hook else 'нет'}")


def eula(vid):
    """В описании версии — ссылка на условия использования (обязательно для подписок)."""
    for loc in get_all(f"v1/appStoreVersions/{vid}/appStoreVersionLocalizations?limit=50"):
        text = loc["attributes"].get("description") or ""
        if "stdeula" in text: continue
        new = text.rstrip() + "\n\n" + EULA_LINE.get(loc["attributes"]["locale"], "Terms of Use (EULA): ") + EULA
        if len(new) > 4000:
            note("EULA", f"{loc['attributes']['locale']}: описание длиннее 4000 знаков", "warning"); continue
        attempt(f"EULA {loc['attributes']['locale']}", lambda loc=loc, new=new: api("PATCH", f"v1/appStoreVersionLocalizations/{loc['id']}", {"data": {
            "type": "appStoreVersionLocalizations", "id": loc["id"], "attributes": {"description": new}}}))


def resubmit(app):
    """Заменить сборку в проверке на последнюю: снять отправку с проверки, новая сборка, тексты, всё к проверке снова."""
    global BUILD
    versions = get_all(f"v1/apps/{app}/appStoreVersions?filter[platform]=IOS&filter[versionString]={VERSION}")
    if not versions:
        note("Замена сборки", f"нет версии {VERSION}", "error"); return
    vid = versions[0]["id"]
    def state():
        a = api("GET", f"v1/appStoreVersions/{vid}")["data"]["attributes"]
        return a.get("appVersionState") or a.get("appStoreState")
    builds = get_all(f"v1/builds?filter[app]={app}&filter[preReleaseVersion.version]={VERSION}&filter[processingState]=VALID&sort=-uploadedDate&limit=5")
    if not builds:
        note("Замена сборки", "нет готовой сборки", "error"); return
    newest = builds[0]["attributes"]["version"]
    current = ((api("GET", f"v1/appStoreVersions/{vid}/build", ok_missing=True) or {}).get("data") or {}).get("attributes", {}).get("version")
    s = state()
    note("Замена сборки", f"версия {VERSION}: {s}, в ней сборка {current}, новая {newest}")
    if s not in EDITABLE and str(newest) == str(current):
        note("Замена сборки", "новая сборка ещё обрабатывается Apple — проверку не трогаем, запустите позже", "warning"); return
    if s not in EDITABLE:
        for r in get_all(f"v1/reviewSubmissions?filter[app]={app}&filter[platform]=IOS&limit=20"):
            if r["attributes"].get("state") in ("WAITING_FOR_REVIEW", "IN_REVIEW", "UNRESOLVED_ISSUES"):
                api("PATCH", f"v1/reviewSubmissions/{r['id']}", {"data": {"type": "reviewSubmissions", "id": r["id"], "attributes": {"canceled": True}}})
                note("Проверка", f"отправка {r['id'][:8]} снята с проверки")
        for _ in range(60):
            s = state()
            if s in EDITABLE: break
            time.sleep(10)
    if s not in EDITABLE:
        note("Замена сборки", f"версия не стала доступной для изменений: {s}", "error"); return
    BUILD = newest
    eula(vid)
    submit(app)


def submissions(app):
    """Отправки на проверку и их состав (для разбора): [(id, state, [вид:состояние…])]."""
    out = []
    for r in get_all(f"v1/reviewSubmissions?filter[app]={app}&filter[platform]=IOS&limit=20"):
        items = attempt("Состав", lambda r=r: get_all(f"v1/reviewSubmissions/{r['id']}/items?limit=50")) or []
        kinds = []
        for it in items:
            for k, val in (it.get("relationships") or {}).items():
                if isinstance(val, dict) and val.get("data"): kinds.append(f"{k}:{it['attributes'].get('state')}:{it['id'][:6]}")
        out.append((r["id"], r["attributes"].get("state"), kinds))
    return out


def iap_states(app):
    iaps = {p["attributes"]["productId"]: p["attributes"].get("state") for p in get_all(f"v1/apps/{app}/inAppPurchasesV2?limit=200")}
    subs = {s["attributes"]["productId"]: s["attributes"].get("state") for s in (api("GET", f"v1/apps/{app}/subscriptionGroups?limit=10&include=subscriptions").get("included") or []) if s["type"] == "subscriptions"}
    return iaps, subs


def fix_submit(app):
    """Покупки и подписки не прикрепились к отправке: снять версию с проверки, положить версию в черновик отправки,
    прикрепить покупки и подписки (с повторами), отправить, только если они прикрепились."""
    versions = get_all(f"v1/apps/{app}/appStoreVersions?filter[platform]=IOS&filter[versionString]={VERSION}")
    vid = versions[0]["id"]
    def vstate():
        a = api("GET", f"v1/appStoreVersions/{vid}")["data"]["attributes"]
        return a.get("appVersionState") or a.get("appStoreState")
    for sid, st, kinds in submissions(app): note("Отправка до", f"{sid[:8]} {st}: {kinds or 'пусто'}")
    iaps, subs = iap_states(app)
    note("Покупки до", f"{iaps}; подписки {subs}")
    hidden = hidden_products()
    wanted_iaps = [x[0] for x in IAPS if x[0] not in hidden]
    subs = {pid: v for pid, v in subs.items() if pid not in hidden}
    if hidden: note("Скрытые покупки", "не отправляем: " + ", ".join(sorted(hidden)))
    if all(iaps.get(p) in ("WAITING_FOR_REVIEW", "IN_REVIEW", "APPROVED") for p in wanted_iaps) and all(v in ("WAITING_FOR_REVIEW", "IN_REVIEW", "APPROVED") for v in subs.values()):
        note("Отправка", "покупки и подписки уже на проверке — ничего не делаем"); return
    # 1. Снять с проверки отправку с версией.
    if vstate() not in EDITABLE:
        for sid, st, kinds in submissions(app):
            if st in ("WAITING_FOR_REVIEW", "IN_REVIEW", "UNRESOLVED_ISSUES"):
                api("PATCH", f"v1/reviewSubmissions/{sid}", {"data": {"type": "reviewSubmissions", "id": sid, "attributes": {"canceled": True}}})
                note("Проверка", f"отправка {sid[:8]} снята с проверки")
        for _ in range(60):
            if vstate() in EDITABLE and not any(st == "CANCELING" for _, st, _k in submissions(app)): break
            time.sleep(10)
    note("Версия", f"{VERSION}: {vstate()}")
    for sid, st, kinds in submissions(app): note("Отправка после снятия", f"{sid[:8]} {st}: {kinds or 'пусто'}")
    # 2. Черновик с версией: тот, где версия уже лежит, иначе первый черновик (или новый) + версия.
    drafts = [(sid, kinds) for sid, st, kinds in submissions(app) if st == "READY_FOR_REVIEW"]
    with_version = [sid for sid, kinds in drafts if any(k.startswith("appStoreVersion:") for k in kinds)]
    rid = with_version[0] if with_version else (drafts[0][0] if drafts else api("POST", "v1/reviewSubmissions", {"data": {
        "type": "reviewSubmissions", "attributes": {"platform": "IOS"}, "relationships": {"app": rel("apps", app)}}})["data"]["id"])
    attempt("Сведения для проверки", lambda: review_notes(app, vid))
    attempt("Скрытое в отправке", lambda: drop_hidden_items(app, rid))
    if not with_version:
        try:
            api("POST", "v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
                "reviewSubmission": rel("reviewSubmissions", rid), "appStoreVersion": rel("appStoreVersions", vid)}}})
            note("Черновик", f"версия добавлена в {rid[:8]}")
        except Exception as e:
            note("Черновик", f"версия в {rid[:8]}: {e}", "warning")
    time.sleep(20)
    # 3. Покупки и подписки — к этой отправке (Apple прикрепляет первые покупки к версии в черновике), с повторами.
    for attempt_no in range(4):
        iaps, subs = iap_states(app)
        pending = [(pid, "iap") for pid in wanted_iaps if iaps.get(pid) == "READY_TO_SUBMIT"] + [(pid, "sub") for pid, v in subs.items() if v == "READY_TO_SUBMIT" and pid not in hidden]
        if not pending: break
        ids = {p["attributes"]["productId"]: p["id"] for p in get_all(f"v1/apps/{app}/inAppPurchasesV2?limit=200")}
        sids = sub_ids(app)
        errors = []
        for pid, kind in pending:
            try:
                if kind == "iap":
                    api("POST", "v1/inAppPurchaseSubmissions", {"data": {"type": "inAppPurchaseSubmissions", "relationships": {"inAppPurchaseV2": rel("inAppPurchases", ids[pid])}}})
                else:
                    api("POST", "v1/subscriptionSubmissions", {"data": {"type": "subscriptionSubmissions", "relationships": {"subscription": rel("subscriptions", sids[pid])}}})
            except Exception as e:
                errors.append(f"{pid}: {str(e)[:220]}")
        note(f"Покупки к проверке, попытка {attempt_no + 1}", f"ошибки: {errors}" if errors else "все прикреплены", "warning" if errors else "notice")
        if not errors: break
        time.sleep(30)
    iaps, subs = iap_states(app)
    note("Покупки после", f"{iaps}; подписки {subs}")
    for sid, st, kinds in submissions(app): note("Отправка перед отправкой", f"{sid[:8]} {st}: {kinds or 'пусто'}")
    attached = all(iaps.get(p) in ("WAITING_FOR_REVIEW", "IN_REVIEW", "APPROVED") for p in wanted_iaps)
    if not attached:
        note("Отправка", "покупки не прикрепились — версию НЕ отправляем, черновик оставлен (разбор по заметкам выше)", "error"); return
    api("PATCH", f"v1/reviewSubmissions/{rid}", {"data": {"type": "reviewSubmissions", "id": rid, "attributes": {"submitted": True}}})
    note("Отправка", f"версия {VERSION} с покупками и подписками отправлена на проверку; версия: {vstate()}")


# ---------- отправка по версиям покупок (API 4.x: у покупок, подписок и группы — свои версии) ----------

PENDING = ("PREPARE_FOR_SUBMISSION", "READY_FOR_REVIEW")


def pending_version(list_url, create_url, create_type, rel_name, rel_type, owner_id):
    """Версия, которую можно отправить: последняя, если ещё не отправлялась, иначе новая. (id или None, пояснение)."""
    versions = sorted(get_all(list_url), key=lambda v: v["attributes"].get("version") or 0, reverse=True)
    latest = versions[0] if versions else None
    state = latest and latest["attributes"].get("state")
    if latest and state in PENDING:
        return latest["id"], f"v{latest['attributes'].get('version')} {state}"
    if state in ("WAITING_FOR_REVIEW", "IN_REVIEW", "APPROVED", "ACCEPTED"):
        return None, f"v{latest['attributes'].get('version')} {state}"
    try:
        created = api("POST", create_url, {"data": {"type": create_type, "relationships": {rel_name: rel(rel_type, owner_id)}}})["data"]
    except Exception as e:
        # «There is already an inflight version with id '…'» — она и есть ожидающая версия.
        import re
        found = re.search(r"inflight version with id '([0-9a-f-]+)'", str(e))
        if found: return found.group(1), "версия в работе " + found.group(1)[:8]
        raise
    return created["id"], f"новая v{created['attributes'].get('version')} {created['attributes'].get('state')} (была {state})"


def review_notes(app, vid=None):
    """Заметки для проверяющего — только о показанных покупках: у версии (vid) и у уже созданных покупок (их заметку
    прежний запуск мог написать о тарифах, которые сервер теперь скрывает)."""
    text = review_note()
    if vid:
        current = api("GET", f"v1/appStoreVersions/{vid}/appStoreReviewDetail", ok_missing=True)
        attrs = {"demoAccountRequired": False, "notes": text}
        if current and current.get("data"):
            api("PATCH", f"v1/appStoreReviewDetails/{current['data']['id']}", {"data": {"type": "appStoreReviewDetails", "id": current["data"]["id"], "attributes": attrs}})
        else:
            api("POST", "v1/appStoreReviewDetails", {"data": {"type": "appStoreReviewDetails", "attributes": attrs,
                                                              "relationships": {"appStoreVersion": rel("appStoreVersions", vid)}}})
    for p in get_all(f"v1/apps/{app}/inAppPurchasesV2?limit=200"):
        if (p["attributes"].get("reviewNote") or "") != text:
            attempt(f"Заметка {p['attributes']['productId']}", lambda p=p: api("PATCH", f"v2/inAppPurchases/{p['id']}", {"data": {
                "type": "inAppPurchases", "id": p["id"], "attributes": {"reviewNote": text}}}))


def drop_hidden_items(app, rid):
    """Черновик проверки мог собрать прошлый запуск: версии скрытых на сервере покупок и подписок (и группу подписок, если
    ни одна подписка не показана) — убрать из него."""
    hidden = hidden_products()
    if not hidden: return
    versions = set()
    for x in get_all(f"v1/apps/{app}/inAppPurchasesV2?limit=200"):
        if x["attributes"]["productId"] in hidden:
            versions |= {v["id"] for v in get_all(f"v2/inAppPurchases/{x['id']}/versions?limit=50")}
    subs = sub_ids(app)
    for pid, sid in subs.items():
        if pid in hidden: versions |= {v["id"] for v in get_all(f"v1/subscriptions/{sid}/versions?limit=50")}
    shown_subs = any(pid not in hidden for pid in subs)
    for it in get_all(f"v1/reviewSubmissions/{rid}/items?limit=50"):
        for k, val in (it.get("relationships") or {}).items():
            ref = val.get("data") if isinstance(val, dict) else None
            if isinstance(ref, dict) and (ref.get("id") in versions or (k == "subscriptionGroupVersion" and not shown_subs)):
                attempt(f"Убрать из отправки {k}", lambda it=it: api("DELETE", f"v1/reviewSubmissionItems/{it['id']}"))
                note("Отправка", f"скрытое на сервере убрано из {rid[:8]}: {k}")


def add_item(rid, rel_name, rel_type, item_id):
    try:
        api("POST", "v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
            "reviewSubmission": rel("reviewSubmissions", rid), rel_name: rel(rel_type, item_id)}}})
        return None
    except Exception as e:
        return None if "already" in str(e).lower() else str(e)[:300]


def submit_versions(app):
    """Версия приложения + версии покупок, группы подписок и подписок — в один черновик проверки, затем отправка."""
    versions = get_all(f"v1/apps/{app}/appStoreVersions?filter[platform]=IOS&filter[versionString]={VERSION}")
    vid = versions[0]["id"]
    a = api("GET", f"v1/appStoreVersions/{vid}")["data"]["attributes"]
    vstate = a.get("appVersionState") or a.get("appStoreState")
    note("Версия", f"{VERSION}: {vstate}")
    if vstate not in EDITABLE + ("READY_FOR_REVIEW",):
        note("Отправка", f"версия в состоянии {vstate} — не трогаем", "warning"); return
    subs_list = submissions(app)
    drafts = [(sid, kinds) for sid, st, kinds in subs_list if st == "READY_FOR_REVIEW"]
    with_version = [sid for sid, kinds in drafts if any(k.startswith("appStoreVersion:") for k in kinds)]
    if with_version:
        rid = with_version[0]
    else:
        rid = drafts[0][0] if drafts else api("POST", "v1/reviewSubmissions", {"data": {"type": "reviewSubmissions",
            "attributes": {"platform": "IOS"}, "relationships": {"app": rel("apps", app)}}})["data"]["id"]
        err = add_item(rid, "appStoreVersion", "appStoreVersions", vid)
        if err: note("Черновик", f"версия: {err}", "error"); return
    attempt("Сведения для проверки", lambda: review_notes(app, vid))
    attempt("Скрытое в отправке", lambda: drop_hidden_items(app, rid))
    errors, done = [], []
    hidden = hidden_products()
    if hidden: note("Скрытые покупки", "не отправляем: " + ", ".join(sorted(hidden)))
    ids = {x["attributes"]["productId"]: x["id"] for x in get_all(f"v1/apps/{app}/inAppPurchasesV2?limit=200")}
    for pid in [x[0] for x in IAPS if x[0] not in hidden]:
        try:
            ver, info = pending_version(f"v2/inAppPurchases/{ids[pid]}/versions?limit=50", "v1/inAppPurchaseVersions", "inAppPurchaseVersions", "inAppPurchase", "inAppPurchases", ids[pid])
            err = ver and add_item(rid, "inAppPurchaseVersion", "inAppPurchaseVersions", ver)
            (errors if err else done).append(f"{pid}: {info}" + (f" → {err}" if err else ""))
        except Exception as e:
            errors.append(f"{pid}: {str(e)[:300]}")
    subscriptions = {pid: sid for pid, sid in sub_ids(app).items() if pid not in hidden}
    # Группа подписок — только вместе с подписками, которые идут на проверку.
    for g in (api("GET", f"v1/apps/{app}/subscriptionGroups?limit=10").get("data") or []) if subscriptions else []:
        try:
            ver, info = pending_version(f"v1/subscriptionGroups/{g['id']}/versions?limit=50", "v1/subscriptionGroupVersions", "subscriptionGroupVersions", "subscriptionGroup", "subscriptionGroups", g["id"])
            err = ver and add_item(rid, "subscriptionGroupVersion", "subscriptionGroupVersions", ver)
            (errors if err else done).append(f"группа: {info}" + (f" → {err}" if err else ""))
        except Exception as e:
            errors.append(f"группа: {str(e)[:300]}")
    for pid, sid in subscriptions.items():
        try:
            ver, info = pending_version(f"v1/subscriptions/{sid}/versions?limit=50", "v1/subscriptionVersions", "subscriptionVersions", "subscription", "subscriptions", sid)
            err = ver and add_item(rid, "subscriptionVersion", "subscriptionVersions", ver)
            (errors if err else done).append(f"{pid}: {info}" + (f" → {err}" if err else ""))
        except Exception as e:
            errors.append(f"{pid}: {str(e)[:300]}")
    note("В отправку добавлено", "; ".join(done) or "—")
    for sid, st, kinds in submissions(app):
        if sid == rid: note("Состав отправки", f"{sid[:8]} {st}: {kinds}")
    if errors:
        note("Отправка", "не всё добавилось — версию НЕ отправляем: " + " | ".join(errors), "error"); return
    api("PATCH", f"v1/reviewSubmissions/{rid}", {"data": {"type": "reviewSubmissions", "id": rid, "attributes": {"submitted": True}}})
    a = api("GET", f"v1/appStoreVersions/{vid}")["data"]["attributes"]
    iaps, subs = iap_states(app)
    note("Отправка", f"версия {VERSION} отправлена: {a.get('appVersionState') or a.get('appStoreState')}; покупки {iaps}; подписки {subs}")


def resubmit_unresolved(app):
    """Отправка с вопросами проверки (UNRESOLVED_ISSUES) держит версию — новый черновик её не примет (409). Как кнопка
    «Resubmit to App Review»: отправить её снова (ответ на вопрос — в заметках к версии, сборка уже заменена).
    Не вышло — снять её и отправить версию с покупками и подписками новым черновиком."""
    pending = [r for r in get_all(f"v1/reviewSubmissions?filter[app]={app}&filter[platform]=IOS&limit=20")
               if r["attributes"].get("state") == "UNRESOLVED_ISSUES"]
    if not pending:
        note("Повторная отправка", "нет отправок с вопросами проверки — обычная отправка")
        submit_versions(app)
        return
    versions = get_all(f"v1/apps/{app}/appStoreVersions?filter[platform]=IOS&filter[versionString]={VERSION}")
    attempt("Сведения для проверки", lambda: review_notes(app, versions[0]["id"] if versions else None))
    for r in pending:
        attempt("Скрытое в отправке", lambda r=r: drop_hidden_items(app, r["id"]))
        try:
            api("PATCH", f"v1/reviewSubmissions/{r['id']}", {"data": {"type": "reviewSubmissions", "id": r["id"], "attributes": {"submitted": True}}})
            note("Повторная отправка", f"отправка {r['id'][:8]} снова на проверке")
        except Exception as e:
            note("Повторная отправка", f"{r['id'][:8]}: {str(e)[:300]} — снимаем и отправляем новым черновиком", "warning")
            api("PATCH", f"v1/reviewSubmissions/{r['id']}", {"data": {"type": "reviewSubmissions", "id": r["id"], "attributes": {"canceled": True}}})
            time.sleep(30)
            submit_versions(app)


def replace_build(app):
    """Заменить сборку в проверке на самую свежую: снять с проверки, новая сборка, тексты, версия + покупки +
    подписки (по их версиям) снова на проверку. Если новая сборка ещё обрабатывается — ничего не трогает."""
    global BUILD
    versions = get_all(f"v1/apps/{app}/appStoreVersions?filter[platform]=IOS&filter[versionString]={VERSION}")
    if not versions:
        note("Замена сборки", f"нет версии {VERSION}", "error"); return
    vid = versions[0]["id"]
    def state():
        a = api("GET", f"v1/appStoreVersions/{vid}")["data"]["attributes"]
        return a.get("appVersionState") or a.get("appStoreState")
    current = ((api("GET", f"v1/appStoreVersions/{vid}/build", ok_missing=True) or {}).get("data") or {}).get("attributes", {}).get("version")
    # Ждём свежую сборку (новее той, что в версии): появилась и Apple её обработал (VALID) — до 45 минут.
    def latest():
        data = api("GET", f"v1/builds?filter[app]={app}&filter[preReleaseVersion.version]={VERSION}&sort=-uploadedDate&limit=1").get("data") or []
        return data[0] if data else None
    deadline = time.time() + 45 * 60
    while True:
        newest = latest()
        fresh = newest is not None and str(newest["attributes"]["version"]) != str(current)
        processing = newest and newest["attributes"].get("processingState")
        if fresh and processing == "VALID": break
        if fresh and processing in ("FAILED", "INVALID"):
            note("Замена сборки", f"сборка {newest['attributes']['version']}: {processing}", "error"); return
        if time.time() > deadline:
            note("Замена сборки", f"за 45 минут новая сборка не готова (последняя: {newest and newest['attributes']['version']} {processing})", "warning"); return
        time.sleep(60)
    s = state()
    note("Замена сборки", f"версия {VERSION}: {s}, в ней сборка {current}, новая {newest['attributes']['version']}")
    if str(newest["attributes"]["version"]) == str(current) and s not in EDITABLE:
        note("Замена сборки", "в проверке уже самая свежая сборка — ничего не делаем"); return
    if s not in EDITABLE:
        for r in get_all(f"v1/reviewSubmissions?filter[app]={app}&filter[platform]=IOS&limit=20"):
            if r["attributes"].get("state") in ("WAITING_FOR_REVIEW", "IN_REVIEW", "UNRESOLVED_ISSUES"):
                api("PATCH", f"v1/reviewSubmissions/{r['id']}", {"data": {"type": "reviewSubmissions", "id": r["id"], "attributes": {"canceled": True}}})
                note("Проверка", f"отправка {r['id'][:8]} снята с проверки")
        for _ in range(60):
            s = state()
            if s in EDITABLE: break
            time.sleep(10)
    if s not in EDITABLE:
        note("Замена сборки", f"версия не стала доступной для изменений: {s}", "error"); return
    BUILD = newest["attributes"]["version"]
    attempt("Сборка", lambda: api("PATCH", f"v1/appStoreVersions/{vid}/relationships/build", {"data": {"type": "builds", "id": newest["id"]}}))
    attempt("Шифрование", lambda: api("PATCH", f"v1/builds/{newest['id']}", {"data": {"type": "builds", "id": newest["id"],
                                                                                    "attributes": {"usesNonExemptEncryption": False}}}))
    attempt("Сведения для проверки", lambda: review_notes(app, vid))
    eula(vid)
    resubmit_unresolved(app)


# ---------- приложение ----------

def setup_app_price(app):
    def one():
        schedule = api("GET", f"v1/apps/{app}/appPriceSchedule", ok_missing=True)
        manual = []
        if schedule and schedule.get("data"):
            manual = attempt("Цена приложения", lambda: get_all(f"v1/appPriceSchedules/{schedule['data']['id']}/manualPrices?limit=10")) or []
        if manual:
            note("Цена приложения", "уже задана"); return
        points = get_all(f"v1/apps/{app}/appPricePoints?filter[territory]=USA&limit=200")
        free = next(p for p in points if float(p["attributes"]["customerPrice"]) == 0)
        api("POST", "v1/appPriceSchedules", {"data": {"type": "appPriceSchedules", "relationships": {
            "app": rel("apps", app), "baseTerritory": rel("territories", "USA"),
            "manualPrices": {"data": [{"type": "appPrices", "id": "${p1}"}]}}},
            "included": [{"type": "appPrices", "id": "${p1}", "attributes": {"startDate": None},
                          "relationships": {"appPricePoint": rel("appPricePoints", free["id"])}}]})
        note("Цена приложения", "бесплатно — задана")
    attempt("Цена приложения", one)


def submit(app):
    versions = get_all(f"v1/apps/{app}/appStoreVersions?filter[platform]=IOS&filter[versionString]={VERSION}")
    if not versions:
        note("Отправка", f"нет версии {VERSION}", "error"); sys.exit(1)
    vid = versions[0]["id"]
    builds = get_all(f"v1/builds?filter[app]={app}&filter[version]={BUILD}&filter[preReleaseVersion.version]={VERSION}")
    if builds:
        attempt("Сборка", lambda: api("PATCH", f"v1/appStoreVersions/{vid}/relationships/build", {"data": {"type": "builds", "id": builds[0]["id"]}}))
        attempt("Шифрование", lambda: api("PATCH", f"v1/builds/{builds[0]['id']}", {"data": {"type": "builds", "id": builds[0]["id"],
                                                                                        "attributes": {"usesNonExemptEncryption": False}}}))
    # Сведения для проверки: без входа, где покупки.
    attempt("Сведения для проверки", lambda: review_notes(app, vid))
    attempt("Выпуск", lambda: api("PATCH", f"v1/appStoreVersions/{vid}", {"data": {"type": "appStoreVersions", "id": vid,
                                                                                   "attributes": {"releaseType": "MANUAL"}}}))
    def review():
        open_subs = [r for r in get_all(f"v1/reviewSubmissions?filter[app]={app}&filter[platform]=IOS")
                     if r["attributes"].get("state") in ("READY_FOR_REVIEW", None)]
        rid = open_subs[0]["id"] if open_subs else api("POST", "v1/reviewSubmissions", {"data": {"type": "reviewSubmissions",
            "attributes": {"platform": "IOS"}, "relationships": {"app": rel("apps", app)}}})["data"]["id"]
        try:
            api("POST", "v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
                "reviewSubmission": rel("reviewSubmissions", rid), "appStoreVersion": rel("appStoreVersions", vid)}}})
        except Exception as e:
            if "already" not in str(e).lower(): note("Версия в проверку", str(e), "warning")
        attempt("Скрытое в отправке", lambda: drop_hidden_items(app, rid))
        # Первые покупки и подписки — к той же отправке, когда версия уже в ней; скрытые на сервере — нет.
        hidden = hidden_products()
        if hidden: note("Скрытые покупки", "не отправляем: " + ", ".join(sorted(hidden)))
        for p in get_all(f"v1/apps/{app}/inAppPurchasesV2?limit=200"):
            if p["attributes"]["productId"] in {x[0] for x in IAPS} - hidden and p["attributes"].get("state") == "READY_TO_SUBMIT":
                attempt(f"К проверке {p['attributes']['productId']}", lambda p=p: api("POST", "v1/inAppPurchaseSubmissions", {"data": {
                    "type": "inAppPurchaseSubmissions", "relationships": {"inAppPurchaseV2": rel("inAppPurchases", p["id"])}}}))
        groups = api("GET", f"v1/apps/{app}/subscriptionGroups?limit=10&include=subscriptions")
        for s in groups.get("included") or []:
            if s["type"] == "subscriptions" and s["attributes"].get("state") == "READY_TO_SUBMIT" and s["attributes"]["productId"] not in hidden:
                attempt(f"К проверке {s['attributes']['productId']}", lambda s=s: api("POST", "v1/subscriptionSubmissions", {"data": {
                    "type": "subscriptionSubmissions", "relationships": {"subscription": rel("subscriptions", s["id"])}}}))
        api("PATCH", f"v1/reviewSubmissions/{rid}", {"data": {"type": "reviewSubmissions", "id": rid, "attributes": {"submitted": True}}})
        note("Отправка", f"версия {VERSION} (сборка {BUILD}) отправлена на проверку")
    attempt("Отправка", review)
    state = api("GET", f"v1/appStoreVersions/{vid}")["data"]["attributes"]
    note("Версия", f"{VERSION} — {state.get('appVersionState') or state.get('appStoreState')}")


def fix_group(app):
    """Черновик проверки: убрать из него всё, кроме версии (группа подписок в черновике заблокирована),
    дать группе название RU/EN."""
    for r in get_all(f"v1/reviewSubmissions?filter[app]={app}&filter[platform]=IOS"):
        if r["attributes"].get("state") not in ("READY_FOR_REVIEW",): continue
        for item in get_all(f"v1/reviewSubmissions/{r['id']}/items?limit=50"):
            rels = item.get("relationships") or {}
            kinds = [k for k, v in rels.items() if isinstance(v, dict) and v.get("data")]
            if "appStoreVersion" not in kinds:
                attempt("Черновик", lambda item=item: api("DELETE", f"v1/reviewSubmissionItems/{item['id']}"))
                note("Черновик", f"убран элемент {kinds or item['id']}")
    groups = api("GET", f"v1/apps/{app}/subscriptionGroups?limit=10").get("data") or []
    for g in groups:
        locs = {l["attributes"]["locale"] for l in get_all(f"v1/subscriptionGroups/{g['id']}/subscriptionGroupLocalizations?limit=50")}
        for locale, title in (("ru", GROUP[0]), ("en-US", GROUP[1])):
            if locale not in locs:
                attempt(f"Группа {locale}", lambda locale=locale, title=title: api("POST", "v1/subscriptionGroupLocalizations", {"data": {
                    "type": "subscriptionGroupLocalizations", "attributes": {"locale": locale, "name": title, "customAppName": None},
                    "relationships": {"subscriptionGroup": rel("subscriptionGroups", g["id"])}}}))
        locs = [l["attributes"]["locale"] for l in get_all(f"v1/subscriptionGroups/{g['id']}/subscriptionGroupLocalizations?limit=50")]
        note("Группа подписок", f"локализации: {locs}")


def report(app):
    """Всё, что видно по API: версия, сборка, черновики/отправки проверки и их состав, покупки, подписки."""
    v = get_all(f"v1/apps/{app}/appStoreVersions?limit=5")
    for x in v:
        b = (x.get("relationships") or {}).get("build", {}).get("data")
        note("Версия", f"{x['attributes']['versionString']} — {x['attributes'].get('appVersionState') or x['attributes'].get('appStoreState')}")
    subs = attempt("Отправки", lambda: get_all(f"v1/reviewSubmissions?filter[app]={app}&limit=10")) or []
    for r in subs:
        items = attempt("Состав", lambda r=r: get_all(f"v1/reviewSubmissions/{r['id']}/items?limit=50")) or []
        desc = []
        for it in items:
            for k, val in (it.get("relationships") or {}).items():
                if isinstance(val, dict) and val.get("data"): desc.append(f"{k}:{it['attributes'].get('state')}")
        note("Отправка на проверку", f"{r['id'][:8]} {r['attributes'].get('state')} ({r['attributes'].get('submittedDate') or 'черновик'}): {desc or 'пусто'}")
    iaps = get_all(f"v1/apps/{app}/inAppPurchasesV2?limit=50")
    note("Покупки", "; ".join(f"{p['attributes']['productId']} — {p['attributes'].get('state')}" for p in iaps))
    g = api("GET", f"v1/apps/{app}/subscriptionGroups?limit=10&include=subscriptions")
    note("Подписки", "; ".join(f"{s['attributes']['productId']} — {s['attributes'].get('state')}" for s in g.get("included") or [] if s["type"] == "subscriptions"))


def clean_media(app):
    """Удалить ролики и скриншоты версии, которые Apple не обработал (состояние не COMPLETE)."""
    versions = get_all(f"v1/apps/{app}/appStoreVersions?filter[platform]=IOS&filter[versionString]={VERSION}")
    if not versions: return
    removed, kept = [], 0
    for loc in get_all(f"v1/appStoreVersions/{versions[0]['id']}/appStoreVersionLocalizations?limit=50"):
        lang = loc["attributes"]["locale"]
        for kind, items in (("appPreviewSets", "appPreviews"), ("appScreenshotSets", "appScreenshots")):
            for st in get_all(f"v1/appStoreVersionLocalizations/{loc['id']}/{kind}?limit=50"):
                for item in get_all(f"v1/{kind}/{st['id']}/{items}?limit=50"):
                    state = ((item["attributes"].get("assetDeliveryState") or {}).get("state"))
                    if state != "COMPLETE":
                        attempt(f"Удаление {items}", lambda item=item: api("DELETE", f"v1/{items}/{item['id']}"))
                        removed.append(f"{lang} {st['attributes'].get('previewType') or st['attributes'].get('screenshotDisplayType')} {state}")
                    else:
                        kept += 1
    note("Медиа версии", f"удалено {len(removed)}: {'; '.join(removed) or '—'}; исправных осталось {kept}")


def main():
    mode = sys.argv[1:] or ["setup"]
    app = (get_all(f"v1/apps?filter[bundleId]={BUNDLE}") or [{}])[0].get("id")
    if not app:
        note("App Store Connect", "приложение не найдено", "error"); sys.exit(1)
    if "iaptexts" in mode:
        attempt("Тексты покупок", lambda: iaps_texts(app))
    if "subtexts" in mode:
        attempt("Тексты подписок", lambda: sub_texts(app))
    if "trial" in mode:
        attempt("Пробная неделя", lambda: trial(app, territories()))
    if "notify" in mode:
        attempt("Уведомления App Store", lambda: notify(app))
    if "resubmit" in mode:
        resubmit(app)
    if "fixsubmit" in mode:
        fix_submit(app)
    if "submitv" in mode:
        submit_versions(app)
    if "replace" in mode:
        replace_build(app)
    if "unresolved" in mode:
        resubmit_unresolved(app)
    if "setup" in mode:
        terr = territories()
        setup_app_price(app)
        setup_iaps(app, terr)
        attempt("Заметки покупок", lambda: review_notes(app))
        setup_subs(app, terr)
    if "iaps" in mode:
        attempt("Заметки покупок", lambda: review_notes(app))
        hidden = hidden_products()
        if hidden: note("Скрытые покупки", "не отправляем: " + ", ".join(sorted(hidden)))
        for p in get_all(f"v1/apps/{app}/inAppPurchasesV2?limit=200"):
            if p["attributes"].get("state") == "READY_TO_SUBMIT" and p["attributes"]["productId"] not in hidden:
                attempt(f"К проверке {p['attributes']['productId']}", lambda p=p: api("POST", "v1/inAppPurchaseSubmissions", {"data": {
                    "type": "inAppPurchaseSubmissions", "relationships": {"inAppPurchaseV2": rel("inAppPurchases", p["id"])}}}))
        g = api("GET", f"v1/apps/{app}/subscriptionGroups?limit=10&include=subscriptions")
        for x in g.get("included") or []:
            if x["type"] == "subscriptions" and x["attributes"].get("state") == "READY_TO_SUBMIT" and x["attributes"]["productId"] not in hidden:
                attempt(f"К проверке {x['attributes']['productId']}", lambda x=x: api("POST", "v1/subscriptionSubmissions", {"data": {
                    "type": "subscriptionSubmissions", "relationships": {"subscription": rel("subscriptions", x["id"])}}}))
    if "report" in mode:
        report(app)
    if "fixgroup" in mode:
        fix_group(app)
    if "clean" in mode:
        clean_media(app)
    if "submit" in mode:
        submit(app)


if __name__ == "__main__":
    main()
