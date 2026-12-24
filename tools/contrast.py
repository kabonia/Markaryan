#!/usr/bin/env python3
"""Контраст цветов темы: пары «текст — фон» по токенам Markaryan/Core/Brand.swift, день и вечер.

    python3 tools/contrast.py            # таблица; код выхода 1, если какая-то пара ниже порога

Порог — 4,5 для обычного текста и 3 для крупного (от 19 pt жирного), значков и рамок (WCAG 2.1 AA).
Значения берутся из самого файла темы, поэтому скрипт не расходится с приложением.
"""
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = (ROOT / "Markaryan/Core/Brand.swift").read_text(encoding="utf-8")


def parse(value):
    """UIColor из записи в таблице темы → (r, g, b, a) 0…1."""
    value = value.strip()
    if value.startswith("UIColor.white"):
        return (1, 1, 1, 1)
    if value.startswith("UIColor.clear"):
        return (0, 0, 0, 0)
    m = re.match(r"hex\(0x([0-9A-Fa-f]{6})(?:, alpha: ([\d.]+))?\)", value)
    if m:
        n = int(m.group(1), 16)
        return ((n >> 16 & 255) / 255, (n >> 8 & 255) / 255, (n & 255) / 255, float(m.group(2) or 1))
    m = re.match(r"UIColor\(white: ([\d.]+), alpha: ([\d.]+)\)", value)
    if m:
        w = float(m.group(1))
        return (w, w, w, float(m.group(2)))
    raise ValueError("не разобрать цвет: " + value)


def table(name):
    body = re.search(r"private enum " + name + r" \{(.*?)\n    \}", SOURCE, re.S).group(1)
    rows = re.findall(r"static let (\w+) = ([^\n/]+)", body)
    return {key: parse(value) for key, value in rows}


def constant(name):
    m = re.search(r"static let " + name + r" = (?:Color\(uiColor: )?(hex\([^)]*\)|UIColor\.white|Color\.white|Color\.black)", SOURCE)
    if not m:
        raise SystemExit(f"в теме нет цвета {name}")
    value = m.group(1)
    if value == "Color.white":
        return (1, 1, 1, 1)
    if value == "Color.black":
        return (0, 0, 0, 1)
    return parse(value)


def pair(name):
    """Цвет, записанный сразу парой: adaptive(день, вечер)."""
    m = re.search(r"static let " + name + r" = adaptive\((hex\([^)]*\)|UIColor\([^)]*\)), (hex\([^)]*\)|UIColor\([^)]*\))\)", SOURCE)
    if not m:
        raise SystemExit(f"в теме нет пары {name}")
    return parse(m.group(1)), parse(m.group(2))


def over(top, bottom):
    a = top[3]
    return tuple(top[i] * a + bottom[i] * (1 - a) for i in range(3)) + (1,)


def luminance(c):
    f = [v / 12.92 if v <= 0.03928 else ((v + 0.055) / 1.055) ** 2.4 for v in c[:3]]
    return 0.2126 * f[0] + 0.7152 * f[1] + 0.0722 * f[2]


def ratio(text, ground, page):
    ground = over(ground, page)
    text = over(text, ground)
    a, b = luminance(text), luminance(ground)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)


signal = constant("signal")
graphite = constant("graphite")
white = (1, 1, 1, 1)
themes = {"день": table("DayUI"), "вечер": table("EveningUI")}
for name, t in themes.items():
    day = name == "день"
    t["fill"], t["onAccent"] = signal, graphite
    t["onHero"], t["onHeroMuted"] = white, constant("onHeroMuted")
    t["onBar"] = constant("onBar")
    t["tag"], t["onTag"] = (graphite, white) if day else (t["ink"], graphite)
    t["photoTag"], t["onScene"] = graphite, white
    t["onStatus"] = white if day else graphite
    t["sceneAccent"], t["sceneDanger"] = signal, constant("sceneDanger")
    t["darkGlass"], t["heroShade"] = constant("darkGlass"), constant("heroShade")
    t["outline"] = t["ink"] if day else (1, 1, 1, 0.40)
    t["paper"], t["paperInk"], t["paperMuted"] = white, constant("paperInk"), constant("paperMuted")
    t["goldLight"] = constant("goldLight")
    for tint in ("successTint", "dangerTint", "warningTint", "skyTint", "track"):
        t[tint] = pair(tint)[0 if day else 1]

GROUNDS = ["background", "panel", "panelRaised"]
PAIRS = []
for text in ["ink", "inkSecondary", "muted", "faint", "accent", "success", "danger", "warning", "sky", "sage"]:
    PAIRS += [(text, ground, 4.5) for ground in GROUNDS]
PAIRS += [("accentDeep", "accentTint", 4.5), ("ink", "accentTint", 4.5), ("muted", "accentTint", 4.5),
          ("accent", "accentTint", 4.5), ("warning", "accentTint", 4.5), ("danger", "accentTint", 4.5),
          ("onAccent", "fill", 4.5),
          ("onHero", "heroPanel", 4.5), ("onHeroMuted", "heroPanel", 4.5), ("fill", "heroPanel", 4.5), ("sceneDanger", "heroPanel", 4.5),
          ("onBar", "bar", 4.5), ("fill", "bar", 4.5), ("onTag", "tag", 4.5), ("onScene", "photoTag", 4.5),
          ("success", "successTint", 4.5), ("danger", "dangerTint", 4.5), ("warning", "warningTint", 4.5), ("sky", "skyTint", 4.5),
          ("inkSecondary", "track", 4.5), ("ink", "track", 4.5),
          ("onStatus", "danger", 4.5), ("onStatus", "success", 4.5), ("onStatus", "sky", 4.5), ("onStatus", "warning", 4.5),
          ("outline", "background", 3), ("outline", "panel", 3),
          ("paperInk", "paper", 4.5), ("paperMuted", "paper", 4.5)]
# Плашки поверх фото и камеры: худший случай — белый кадр под ними.
OVERLAYS = [("onScene", "darkGlass"), ("sceneAccent", "darkGlass"), ("sceneDanger", "darkGlass"), ("goldLight", "darkGlass"),
            ("onScene", "heroShade"), ("sceneAccent", "heroShade")]

bad = 0
print(f"{'текст':14}{'фон':14}{'день':>8}{'вечер':>8}   порог")
for text, ground, limit in PAIRS:
    values = [ratio(t[text], t[ground], t["background"]) for t in themes.values()]
    low = any(v + 0.005 < limit for v in values)
    bad += low
    print(f"{text:14}{ground:14}" + "".join(f"{v:8.2f}" for v in values) + f"   {limit}" + ("   НИЖЕ ПОРОГА" if low else ""))
print("поверх белого кадра")
for text, ground in OVERLAYS:
    value = ratio(themes["день"][text], themes["день"][ground], white)
    low = value + 0.005 < 4.5
    bad += low
    print(f"{text:14}{ground:14}{value:8.2f}" + ("   НИЖЕ ПОРОГА" if low else ""))
# Лист бумаги на тёмном экране: цвета живут в Views/PaperSheet.swift и от темы не зависят.
PAPER = dict(re.findall(r"static let (\w+) = Theme\.rgb\(0x([0-9A-Fa-f]{6})\)", (ROOT / "Markaryan/Views/PaperSheet.swift").read_text(encoding="utf-8")))
print("бумага")
for text, ground in [("ink", "ground"), ("muted", "ground"), ("red", "ground"), ("green", "ground"), ("ink", "redTint"), ("muted", "redTint"), ("red", "redTint"), ("ink", "amberTint"), ("muted", "amberTint")]:
    value = ratio(parse(f"hex(0x{PAPER[text]})"), parse(f"hex(0x{PAPER[ground]})"), white)
    low = value + 0.005 < 4.5
    bad += low
    print(f"{text:14}{ground:14}{value:8.2f}" + ("   НИЖЕ ПОРОГА" if low else ""))
# Чёрная плашка (Theme.bar) чёрная и днём: внутри неё — либо ночные цвета (`onDarkBar`), либо краски, которые от темы не зависят.
SAFE = re.compile(r"onDarkBar\(\)|colorScheme, \.dark|onBar\b|onScene\b|sceneAccent\b")
for path in sorted((ROOT / "Markaryan").rglob("*.swift")):
    lines = path.read_text(encoding="utf-8").split("\n")
    for i, line in enumerate(lines):
        if not re.search(r"\.background\(.*Theme\.bar\b", line): continue
        if SAFE.search("\n".join(lines[max(0, i - 24):i + 4])): continue
        bad += 1
        print(f"{path.relative_to(ROOT)}:{i + 1}: чёрная плашка с цветами темы — добавьте onDarkBar()")
print("Все пары проходят." if bad == 0 else f"Ниже порога: {bad}")
sys.exit(1 if bad else 0)
