#!/usr/bin/env python3
"""Проверка метаданных App Store (fastlane/metadata): лимиты Apple и правила ключевых слов.

  python3 tools/aso_check.py            # таблица и ошибки; код выхода 1, если есть ошибки

Лимиты: название и подзаголовок ≤ 30, рекламный текст ≤ 170, описание ≤ 4000, «Что нового» ≤ 4000,
ключевые слова ≤ 100 (через запятую, без пробелов вокруг, без повторов). Слова из названия и подзаголовка
App Store уже ищет — в ключевых словах они лишние (место тратится зря): предупреждение.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent / "fastlane" / "metadata"
LIMITS = {"name": 30, "subtitle": 30, "promotional_text": 170, "description": 4000, "release_notes": 4000, "keywords": 100}
REQUIRED = ["name", "subtitle", "keywords", "description"]


def words(text: str) -> set:
    return {w for w in re.split(r"[^\w]+", text.lower()) if len(w) > 1}


def main() -> int:
    errors, warnings = [], []
    locales = sorted(p for p in ROOT.iterdir() if p.is_dir()) if ROOT.exists() else []
    if not locales:
        print("Нет fastlane/metadata/<язык>")
        return 1
    print(f"{'язык':8} {'назв.':>5} {'подзаг.':>7} {'ключи':>5} {'промо':>5} {'опис.':>5} {'новое':>5}")
    for loc in locales:
        f = {k: (loc / f"{k}.txt").read_text(encoding="utf8").strip() if (loc / f"{k}.txt").exists() else None for k in LIMITS}
        for k in REQUIRED:
            if not f[k]:
                errors.append(f"{loc.name}: нет {k}.txt")
        for k, limit in LIMITS.items():
            if f[k] is not None and len(f[k]) > limit:
                errors.append(f"{loc.name}: {k} — {len(f[k])} символов, лимит {limit}")
        kw = f["keywords"] or ""
        if re.search(r"\s,|,\s", kw):
            errors.append(f"{loc.name}: пробелы вокруг запятых в ключевых словах — это лишние символы")
        items = [k for k in kw.split(",") if k]
        if len(items) != len(set(i.lower() for i in items)):
            errors.append(f"{loc.name}: повтор в ключевых словах")
        taken = words((f["name"] or "") + " " + (f["subtitle"] or ""))
        dup = [i for i in items if i.lower() in taken]
        if dup:
            warnings.append(f"{loc.name}: уже в названии/подзаголовке, в ключах лишние: {', '.join(dup)}")
        if len(kw) < 90:
            warnings.append(f"{loc.name}: в ключевых словах свободно {100 - len(kw)} символов — можно добавить слова")
        row = [len(f[k] or "") for k in ("name", "subtitle", "keywords", "promotional_text", "description", "release_notes")]
        print(f"{loc.name:8} " + " ".join(f"{v:>{w}}" for v, w in zip(row, (5, 7, 5, 5, 5, 5))))
    for w in warnings:
        print("⚠️ ", w)
    for e in errors:
        print("❌", e)
    print("Ошибок нет." if not errors else f"Ошибок: {len(errors)}")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
