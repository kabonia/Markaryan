#!/usr/bin/env python3
"""Отзывы TestFlight — в папку для разбора: скриншоты с комментарием и падения с журналом (App Store Connect API).

Ключи — из окружения (ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8), как у tools/asc_setup.py. Почта и имя тестировщика не
сохраняются; в журнал запуска (он публичный) — только числа и коды ответов, без текстов отзывов.

    python3 tools/testflight_feedback.py <папка>      # FEEDBACK_LIMIT — сколько последних отзывов каждого вида (60)

В папке: feedback.json (список отзывов: когда, сборка, устройство, iOS, комментарий, файлы), crashes/*.crash (журналы
падений), screens/*.jpg|png (скриншоты отзывов).
"""
import base64
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.request

OUT = sys.argv[1] if len(sys.argv) > 1 else "feedback"
LIMIT = int(os.environ.get("FEEDBACK_LIMIT") or 60)
BUNDLE = os.environ.get("BUNDLE_ID") or "com.sochiart.markaryan"
# Что из отзыва сохраняем: без почты, имени и других сведений о человеке.
KEEP = ("createdDate", "comment", "deviceModel", "osVersion", "deviceFamily", "devicePlatform", "appPlatform", "locale",
        "timeZone", "architecture", "connectionType", "appUptimeInMilliseconds", "batteryPercentage", "diskBytesAvailable",
        "diskBytesTotal", "screenWidthInPoints", "screenHeightInPoints", "pairedAppleWatch")


def b64(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=")


def make_token():
    key = os.environ["ASC_KEY_P8"].replace("\r", "")
    if "BEGIN" not in key:
        try:
            key = base64.b64decode("".join(key.split())).decode()
        except Exception:
            pass
    if "\\n" in key and key.count("\n") < 2:
        key = key.replace("\\n", "\n")
    path = os.path.join(os.environ.get("RUNNER_TEMP", "/tmp"), "feedback-key.p8")
    with open(path, "w") as f:
        f.write(key.strip() + "\n")
    now = int(time.time())
    head = b64(json.dumps({"alg": "ES256", "kid": os.environ["ASC_KEY_ID"].strip(), "typ": "JWT"}, separators=(",", ":")).encode())
    body = b64(json.dumps({"iss": os.environ["ASC_ISSUER_ID"].strip(), "iat": now, "exp": now + 1100, "aud": "appstoreconnect-v1"},
                          separators=(",", ":")).encode())
    msg = head + b"." + body
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", path], input=msg, capture_output=True).stdout
    os.remove(path)
    i = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)

    def number(i):
        n = der[i + 1]
        return der[i + 2:i + 2 + n].lstrip(b"\0").rjust(32, b"\0"), i + 2 + n

    r, i = number(i)
    s, _ = number(i)
    return (msg + b"." + b64(r + s)).decode()


TOKEN = make_token()


def api(path):
    """GET к App Store Connect: (код, JSON). Ошибка — заметка с кодом и текстом Apple (в нём нет данных тестировщиков)."""
    url = path if path.startswith("http") else "https://api.appstoreconnect.apple.com/" + path
    url = url.replace("[", "%5B").replace("]", "%5D")
    req = urllib.request.Request(url, headers={"Authorization": "Bearer " + TOKEN})
    try:
        with urllib.request.urlopen(req, timeout=60) as answer:
            return answer.status, json.load(answer)
    except urllib.error.HTTPError as e:
        text = e.read()[:4000].decode("utf-8", "replace")
        try:
            details = [x.get("detail") or x.get("title") for x in json.loads(text).get("errors", [])]
        except Exception:
            details = []
        print(f"::warning::{path.split('?')[0].replace('https://api.appstoreconnect.apple.com/', '')} — HTTP {e.code} {details}")
        return e.code, {}
    except Exception as e:
        print(f"::warning::{path.split('?')[0]} — {type(e).__name__}")
        return 0, {}


def pages(path):
    """Все страницы списка (до LIMIT записей) и включённые объекты."""
    data, included, url = [], [], path
    while url and len(data) < LIMIT:
        code, answer = api(url)
        if code != 200:
            break
        data += answer.get("data") or []
        included += answer.get("included") or []
        url = (answer.get("links") or {}).get("next")
    return data[:LIMIT], included


def download(url, target):
    try:
        with urllib.request.urlopen(urllib.request.Request(url), timeout=60) as answer:
            raw = answer.read()
        with open(target, "wb") as f:
            f.write(raw)
        return True
    except Exception as e:
        print(f"::warning::скриншот не скачался — {type(e).__name__}")
        return False


def main():
    os.makedirs(os.path.join(OUT, "crashes"), exist_ok=True)
    os.makedirs(os.path.join(OUT, "screens"), exist_ok=True)
    _, apps = api(f"v1/apps?filter[bundleId]={BUNDLE}")
    apps = apps.get("data") or []
    if not apps:
        print("::error::приложение не найдено")
        sys.exit(1)
    app = apps[0]["id"]
    items = []
    for kind, path in (("crash", f"v1/apps/{app}/betaFeedbackCrashSubmissions?limit=50&sort=-createdDate&include=build"),
                       ("screenshot", f"v1/apps/{app}/betaFeedbackScreenshotSubmissions?limit=50&sort=-createdDate&include=build")):
        data, included = pages(path)
        builds = {x["id"]: (x.get("attributes") or {}).get("version") for x in included if x.get("type") == "builds"}
        for x in data:
            a = x.get("attributes") or {}
            build_id = (((x.get("relationships") or {}).get("build") or {}).get("data") or {}).get("id")
            item = {"kind": kind, "id": x["id"][:8], "build": builds.get(build_id), **{k: a[k] for k in KEEP if k in a}, "files": []}
            stamp = (a.get("createdDate") or "")[:19].replace(":", "-")
            if kind == "crash":
                code, log = api(f"v1/betaFeedbackCrashSubmissions/{x['id']}/crashLog")
                text = ((log.get("data") or {}).get("attributes") or {}).get("logText") if code == 200 else None
                if text:
                    name = f"crashes/{stamp}_{item['build']}_{item['id']}.crash"
                    with open(os.path.join(OUT, name), "w") as f:
                        f.write(text)
                    item["files"].append(name)
            for n, shot in enumerate(a.get("screenshots") or []):
                url = shot.get("url") if isinstance(shot, dict) else None
                if not url:
                    continue
                ext = "png" if ".png" in url.split("?")[0].lower() else "jpg"
                name = f"screens/{stamp}_{item['id']}_{n + 1}.{ext}"
                if download(url, os.path.join(OUT, name)):
                    item["files"].append(name)
            items.append(item)
        print(f"::notice title=TestFlight::{kind}: {len(data)}")
    with open(os.path.join(OUT, "feedback.json"), "w") as f:
        json.dump(items, f, ensure_ascii=False, indent=1)


if __name__ == "__main__":
    main()
