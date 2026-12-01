#!/usr/bin/env python3
"""Скриншоты App Store из снимков экрана: подпись сверху, экран снизу, фирменный фон.
iPhone 6,9″ — 1320 × 2868; iPad 13″ — 2064 × 2752 (нужны, раз приложение работает и на iPad).

  python3 tools/appstore_frames.py plan [ipad]            # строки «язык lang locale номер маршрут» для съёмки
                                                          # (у кадра может быть свой маршрут для iPad: "ipadRoute")
  python3 tools/appstore_frames.py compose RAW OUT        # RAW/<язык>/<номер>.png → OUT/<магазин>/<номер>_<маршрут>.png
  python3 tools/appstore_frames.py compose RAW OUT ipad   # то же для iPad → OUT/<магазин>/ipad_<номер>_<маршрут>.png
"""
import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CONFIG = json.loads((ROOT / "fastlane" / "screenshots.json").read_text(encoding="utf8"))
# Холст, ширина экрана на нём, скругление углов экрана, приставка имени файла.
DEVICES = {
    "iphone": {"size": (1320, 2868), "screen": 1040, "radius": 78, "prefix": "", "font": 104},
    "ipad": {"size": (2064, 2752), "screen": 1640, "radius": 44, "prefix": "ipad_", "font": 124},
}


def plan(device="iphone"):
    for key, lang in CONFIG["languages"].items():
        for i, shot in enumerate(CONFIG["shots"], 1):
            route = shot.get("ipadRoute", shot["route"]) if device == "ipad" else shot["route"]
            print(key, lang["lang"], lang["locale"], f"{i:02d}", route)


def font(store, size):
    from PIL import ImageFont
    candidates = []
    if store.startswith("zh"):
        for path in ["/System/Library/Fonts/PingFang.ttc", "/System/Library/Fonts/Hiragino Sans GB.ttc", "/System/Library/Fonts/STHeiti Medium.ttc"]:
            for index in range(0, 12):
                candidates.append((path, index))
    candidates += [("/System/Library/Fonts/Supplemental/Georgia Bold.ttf", 0), ("/System/Library/Fonts/Supplemental/Arial Bold.ttf", 0),
                   ("/Library/Fonts/Arial Bold.ttf", 0), ("DejaVuSerif-Bold.ttf", 0)]
    best = None
    for path, index in candidates:
        try:
            f = ImageFont.truetype(path, size, index=index)
        except Exception:
            continue
        name = " ".join(f.getname())
        if store.startswith("zh") and "SC" in name and ("Semibold" in name or "Medium" in name):
            return f
        best = best or f
    return best or ImageFont.load_default()


def compose(raw, out, device="iphone"):
    from PIL import Image, ImageDraw, ImageFilter
    spec = DEVICES[device]
    W, H = spec["size"]
    raw, out = Path(raw), Path(out)
    for key, lang in CONFIG["languages"].items():
        for i, shot in enumerate(CONFIG["shots"], 1):
            src = raw / key / f"{i:02d}.png"
            if not src.exists():
                print("нет снимка", src)
                continue
            screen = Image.open(src).convert("RGB")
            for store in lang["stores"]:
                caption = shot["caption"].get(store) or shot["caption"]["en-US"]
                # В шрифтах подписей нет неразрывного дефиса — обычный дефис вместо «квадратика».
                caption = caption.replace("\u2011", "-").replace("\u2010", "-")
                canvas = Image.new("RGB", (W, H))
                # Фон: тёмно‑зелёный градиент и мягкое золотое свечение сверху — как главная приложения.
                top, bottom = (11, 38, 31), (27, 72, 58)
                grad = Image.new("RGB", (1, H))
                for y in range(H):
                    t = y / (H - 1)
                    grad.putpixel((0, y), tuple(int(top[c] + (bottom[c] - top[c]) * t) for c in range(3)))
                canvas.paste(grad.resize((W, H)))
                glow = Image.new("L", (W, H), 0)
                ImageDraw.Draw(glow).ellipse((-300, -700, W + 300, int(H * 0.31)), fill=42)
                glow = glow.filter(ImageFilter.GaussianBlur(160))
                canvas = Image.composite(Image.new("RGB", (W, H), (217, 174, 92)), canvas, glow)
                draw = ImageDraw.Draw(canvas)
                # Подпись: до двух строк, крупно, по центру; размер подбирается под ширину.
                lines = caption.split("\n")
                size = spec["font"]
                while size > 56:
                    f = font(store, size)
                    if all(draw.textlength(line, font=f) <= W - 140 for line in lines):
                        break
                    size -= 4
                f = font(store, size)
                y = 190
                for n, line in enumerate(lines):
                    width = draw.textlength(line, font=f)
                    draw.text(((W - width) / 2, y), line, font=f, fill=(251, 231, 176) if n == 0 else (255, 255, 255))
                    y += int(size * 1.22)
                # Экран: скруглённые углы, рамка и тень.
                sw = spec["screen"]
                radius = spec["radius"]
                sh = int(screen.height * sw / screen.width)
                screen = screen.resize((sw, sh), Image.LANCZOS)
                x0, y0 = (W - sw) // 2, max(y + 50, 560)
                if y0 + sh > H - 40:
                    sh = H - 40 - y0
                    screen = screen.crop((0, 0, sw, sh))
                mask = Image.new("L", (sw, sh), 0)
                ImageDraw.Draw(mask).rounded_rectangle((0, 0, sw - 1, sh - 1), radius=radius, fill=255)
                shadow = Image.new("L", (W, H), 0)
                ImageDraw.Draw(shadow).rounded_rectangle((x0 - 6, y0 + 20, x0 + sw + 6, y0 + sh + 30), radius=radius + 8, fill=160)
                shadow = shadow.filter(ImageFilter.GaussianBlur(40))
                canvas = Image.composite(Image.new("RGB", (W, H), (0, 0, 0)), canvas, shadow)
                draw = ImageDraw.Draw(canvas)
                draw.rounded_rectangle((x0 - 10, y0 - 10, x0 + sw + 10, y0 + sh + 10), radius=radius + 10, fill=(20, 24, 22), outline=(217, 174, 92), width=3)
                canvas.paste(screen, (x0, y0), mask)
                target = out / store
                target.mkdir(parents=True, exist_ok=True)
                canvas.save(target / f"{spec['prefix']}{i:02d}_{shot['route'].replace(':', '-')}.png", optimize=True)
            print("готово", key, i, shot["route"])


if __name__ == "__main__":
    if sys.argv[1:2] == ["plan"]:
        plan(*sys.argv[2:3])
    elif sys.argv[1:2] == ["compose"] and len(sys.argv) in (4, 5) and sys.argv[4:5] in ([], ["ipad"]):
        compose(sys.argv[2], sys.argv[3], *sys.argv[4:5])
    else:
        print(__doc__)
        sys.exit(1)
