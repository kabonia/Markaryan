#!/usr/bin/env python3
"""Все имена роликов, картинок и значков из кода есть на самом деле.

Опечатка в имени не ломает сборку: на экране просто остаётся пустая плитка. Здесь проверяется:
  • ролики функций `shelf-…` — и сам ролик в DemoRenders, и его кадр в ShelfClips; остальные ролики — в DemoRenders;
  • картинки каталога: `Image("…")`, `UIImage(named:)`, `glass-…`, `i3d_…`, `onb-…`, и что файл картинки на месте;
  • SF Symbols: символ есть в iOS 17 (tools/media/sf-symbols-ios17.txt) — новее на старом iPhone не нарисуется.
Запуск: python3 tools/media_check.py [корень]. Код 1 — есть пропажи.
"""
import json
import re
import struct
import sys
from pathlib import Path

ROOT = Path(sys.argv[1] if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent)
APP = ROOT / "Markaryan"
SYMBOLS = set((ROOT / "tools/media/sf-symbols-ios17.txt").read_text().split())
HEADS = {name.split(".")[0] for name in SYMBOLS}

problems: list[str] = []
images: set[str] = set()
for contents in APP.glob("Assets.xcassets/**/*.imageset/Contents.json"):
    name = contents.parent.name.removesuffix(".imageset")
    images.add(name)
    files = [item["filename"] for item in json.loads(contents.read_text())["images"] if item.get("filename")]
    if not files or any(not (contents.parent / file).exists() for file in files):
        problems.append(f"{contents.relative_to(ROOT)}: у картинки нет файла")
# Первый кадр приложения: размеры картинки — как в LaunchMark (Core/FoldingRuler.swift), иначе она сдвинется от системной.
mark = dict(re.findall(r"static let (\w+) = ([0-9.]+)$", (APP / "Core/FoldingRuler.swift").read_text().split("enum LaunchMark")[1], re.M))
for path in APP.glob("Assets.xcassets/LaunchMark.imageset/*.png"):
    scale = int(path.stem[-2]) * (300 / 212 if "-ipad" in path.stem else 1)
    size = struct.unpack(">II", path.read_bytes()[16:24])
    if any(abs(real - float(mark[key]) * scale) > scale for real, key in zip(size, ("width", "height"))):
        problems.append(f"{path.relative_to(ROOT)}: {size[0]}×{size[1]} — не по размерам LaunchMark")
clips = {path.stem for path in APP.glob("DemoRenders/*.mp4")}
renders = {path.stem for path in APP.glob("DemoRenders/*.*")}

# Место, где стоит имя ролика функции (без «shelf-»).
CLIP = [re.compile(pattern) for pattern in (
    r'\bclip: *(?:[^",()]*\? *)?"([^"]+)"', r'\.place\(\.[^"\n]*?"([^"]+)"', r'MaketGlassFunction\(id: *"[^"]*", *icon: *"([^"]+)"',
    r'MaketShelfClip(?:Face|Icon|Tile)\(name: *"([^"]+)"', r'MaketShelfClip\.exists\("([^"]+)"')]
IMAGE = [re.compile(r'\bImage\("([^"\\]+)"'), re.compile(r'\bUIImage\(named: *"([^"\\]+)"'),
         re.compile(r'"((?:glass-|onb-)[a-z0-9]+|i3d_[a-z0-9_]+)"')]
MOVIE = re.compile(r'"((?:clip|tile|shelf)-[a-z0-9]+)"')
SYMBOL = [re.compile(r'\b(?:systemImage|systemName|systemImageName|symbol): *(?:[^"\n]{0,60}\? *)?"([^"\\]+)"(?: *: *"([^"\\]+)")?'),
          re.compile(r'\bicon: *(?:[^"\n]{0,60}\? *)?"([^"\\]+)"(?: *: *"([^"\\]+)")?')]
TABLE = re.compile(r"\b(?:var|func) +\w*(?:[sS]ymbol|[iI]con|systemImage)\w*\b.*: *String\??|\bfunc +\w*(?:[sS]ymbol|[iI]con)\w*\(.*-> *String")
LITERAL = re.compile(r'"([a-z0-9]+(?:\.[a-z0-9]+)*)"')
# Имя настройки или записи на диске — тоже слово с точками («return.place»), но не значок.
KEY = re.compile(r'\b(?:(?:let|var) +key *(?:: *String *)?=|forKey:|AppStorage\() *"([^"\\]+)"')
# Слова с точками, которые похожи на символ, но им не являются: статьи цен, имена файлов, адреса подсказок.
PLAIN = re.compile(r"\.(?:json|jpg|png|pdf|glb|obj|fbx|usdz|mp4|md|txt)$|^(?:door|window|x|e|i|a)\.|^[0-9.]+$|^keyboard\.dismiss$|^app\.network$|^level\.[a-zA-Z]+$")


def names(patterns, line):
    for pattern in patterns:
        for match in pattern.finditer(line):
            yield from (group for group in match.groups() if group)


seen = {"роликов": set(), "картинок": set(), "значков": set()}
for path in sorted([*APP.rglob("*.swift"), *(ROOT / "LiveActivity").rglob("*.swift")]):
    where, table, indent = path.relative_to(ROOT), False, ""
    for number, raw in enumerate(path.read_text().split("\n"), 1):
        line = raw if "://" in raw else raw.split("//")[0]
        for name in names(CLIP, line):
            # Большой снимок рядом с роликами («carousel-item.jpg») стоит на месте ролика.
            if name.startswith("carousel-") and (APP / "DemoRenders" / (name + ".jpg")).exists():
                continue
            full = name if name in clips or re.match(r"(?:clip|tile|shelf|demo)-", name) else "shelf-" + name
            seen["роликов"].add(full)
            if full not in clips:
                problems.append(f"{where}:{number}: нет ролика «{full}»")
            elif full.startswith("shelf-") and full not in images:
                problems.append(f"{where}:{number}: у ролика «{full}» нет кадра в ShelfClips")
        for name in MOVIE.findall(line):
            if name in clips or name in images or name.startswith("tile-"):  # «tile-metro» — узор плитки, не ролик
                continue
            problems.append(f"{where}:{number}: нет ролика «{name}»")
        for name in names(IMAGE, line):
            seen["картинок"].add(name)
            # У старых значков `glass-…` картинка или ролик той же функции.
            if name not in images and name not in renders:
                problems.append(f"{where}:{number}: нет картинки «{name}»")
        if TABLE.search(line):
            table, indent = True, raw[: len(raw) - len(raw.lstrip())]
        found = set(names(SYMBOL[:1], line))
        found |= {name for name in names(SYMBOL[1:], line) if name in SYMBOLS or "." in name}
        found |= {name for name in LITERAL.findall(line) if "." in name and name.split(".")[0] in HEADS and not PLAIN.search(name)}
        if table:
            found |= {name for name in re.findall(r'(?:return|\?|:) *"([a-z0-9.]{4,})"(?= *(?:$|:|\)))', line) if not PLAIN.search(name)}
            if raw == indent + "}":
                table = False
        found -= set(KEY.findall(line))
        for name in found:
            if not re.fullmatch(r"[a-z0-9]+(?:\.[a-z0-9]+)*", name) or name in SYMBOLS:
                if name in SYMBOLS:
                    seen["значков"].add(name)
                continue
            if "shelf-" + name in clips or "glass-" + name in images:
                continue  # имя ролика в поле icon
            problems.append(f"{where}:{number}: в iOS 17 нет символа «{name}»")

for line in sorted(set(problems)):
    print(line)
print(f"Медиа: {'есть пропажи — ' + str(len(set(problems))) if problems else 'всё на месте'}; "
      + ", ".join(f"{key} {len(value)}" for key, value in seen.items()))
sys.exit(1 if problems else 0)
