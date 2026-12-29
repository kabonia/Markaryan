#!/usr/bin/env python3
"""Принял ли Apple загруженную сборку: python3 tools/asc-verdict.py <номер сборки> [сколько минут ждать].

«Загружено» ещё не значит «есть в TestFlight»: после загрузки Apple проверяет сборку и может молча её отбросить, а причину
прислать только письмом. Здесь та же причина берётся из App Store Connect. Выход 0 — сборка принята, 1 — отброшена,
2 — ответа не дождались. Ключ — из ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8; на экран он не попадает.
"""
import base64
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

API = "https://api.appstoreconnect.apple.com/v1/"


def part(data):
    if not isinstance(data, bytes):
        data = json.dumps(data, separators=(",", ":")).encode()
    return base64.urlsafe_b64encode(data).rstrip(b"=")


def private_key():
    key = os.environ["ASC_KEY_P8"].replace("\r", "")
    if "BEGIN" not in key:
        key = base64.b64decode("".join(key.split())).decode()
    if "\\n" in key and key.count("\n") < 2:
        key = key.replace("\\n", "\n")
    return key.strip() + "\n"


def token():
    now = int(time.time())
    head = part({"alg": "ES256", "kid": os.environ["ASC_KEY_ID"].strip(), "typ": "JWT"})
    body = part({"iss": os.environ["ASC_ISSUER_ID"].strip(), "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"})
    with tempfile.NamedTemporaryFile("w", suffix=".p8") as file:
        file.write(private_key())
        file.flush()
        der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", file.name], input=head + b"." + body, capture_output=True, check=True).stdout
    # Подпись openssl — два числа в DER, Apple ждёт их подряд по 32 байта.
    at, numbers = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F), []
    for _ in range(2):
        size = der[at + 1]
        numbers.append(der[at + 2:at + 2 + size].lstrip(b"\0").rjust(32, b"\0"))
        at += 2 + size
    return (head + b"." + body + b"." + part(b"".join(numbers))).decode()


def get(path):
    request = urllib.request.Request(API + path.replace("[", "%5B").replace("]", "%5D"), headers={"Authorization": "Bearer " + token()})
    with urllib.request.urlopen(request, timeout=30) as answer:
        return json.load(answer)["data"]


def main():
    number, wait = sys.argv[1], float(sys.argv[2]) if len(sys.argv) > 2 else 40
    until, app = time.time() + wait * 60, None
    while time.time() < until:
        try:
            app = app or get("apps?filter[bundleId]=" + os.environ["BUNDLE_ID"])[0]["id"]
            uploads = [u["attributes"] for u in get(f"apps/{app}/buildUploads?limit=50&sort=-uploadedDate") if u["attributes"].get("cfBundleVersion") == number]
        except Exception as error:  # обрыв связи, пустой ответ, ошибка сервера — спросим ещё раз
            print("App Store Connect пока не отвечает:", error)
            uploads = []
        state = uploads[0].get("state") or {} if uploads else {}
        if state.get("state") == "FAILED":
            for problem in state.get("errors") or [{}]:
                print(f"::error title=Apple не принял сборку {number}::{problem.get('code', '')} {problem.get('description', 'причина не указана')}")
            return 1
        if state.get("state") == "COMPLETE":
            print(f"::notice title=Сборка {number}::Apple принял, скоро будет в TestFlight")
            return 0
        time.sleep(30)
    print(f"::warning title=Сборка {number}::Apple ещё проверяет — ответа нет {wait:.0f} мин")
    return 2


if __name__ == "__main__":
    sys.exit(main())
