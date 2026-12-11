#!/usr/bin/env python3
"""Доля брака движка рендера по проверке геометрии приложения (Core/RenderVerifier.swift, строгие пределы).

  python3 -I tools/render-verify/verify.py before/ after/ [--exterior]

before/ — исходные кадры (имя.jpg|png), after/ — ответы ИИ с тем же именем в начале (имя*.jpg|png, несколько попыток —
несколько файлов). Печатает строку на каждый кадр и итог: прошло строго / мягко / брак, средний recall.
Нужны swiftc (Xcode или Swift для Linux) и Pillow. Проверка геометрии не видит брака текстур (пятна, «сетка»
на полу) — его оценивает человек по листу сравнения.
"""
import json, os, subprocess, sys, tempfile
from pathlib import Path
from PIL import Image

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
IMAGE = {'.jpg', '.jpeg', '.png', '.webp'}


def build(out: Path) -> Path:
    binary = out / 'render-verify'
    subprocess.run(['swiftc', '-swift-version', '5', '-O', str(ROOT / 'Markaryan/Core/RenderVerifier.swift'),
                    str(HERE / 'main.swift'), '-o', str(binary)], check=True)
    return binary


def rgba(path: Path, out: Path):
    im = Image.open(path).convert('RGBA')
    raw = out / (path.name + '.rgba')
    raw.write_bytes(im.tobytes())
    return raw, im.size


def main() -> None:
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    if len(args) != 2:
        sys.exit(__doc__)
    before_dir, after_dir = Path(args[0]), Path(args[1])
    exterior = '--exterior' in sys.argv
    with tempfile.TemporaryDirectory() as tmp:
        tmp = Path(tmp)
        binary = build(tmp)
        rows = []
        for before in sorted(p for p in before_dir.iterdir() if p.suffix.lower() in IMAGE):
            for after in sorted(p for p in after_dir.iterdir() if p.suffix.lower() in IMAGE and p.stem.startswith(before.stem)):
                b, (bw, bh) = rgba(before, tmp)
                a, (aw, ah) = rgba(after, tmp)
                cmd = [str(binary), str(b), str(bw), str(bh), str(a), str(aw), str(ah)] + (['exterior'] if exterior else [])
                score = json.loads(subprocess.check_output(cmd))
                verdict = 'strict' if score['strict'] else 'soft' if score['soft'] else 'FAIL'
                rows.append(verdict)
                print(f"{after.name:32} recall {score['recall']:.3f}  dx {score['dx']:+.0f} dy {score['dy']:+.0f} "
                      f"scale {score['scale']:.3f}  glare {score['glare']:.4f}  {verdict}")
        if rows:
            n = len(rows)
            print(f"итого {n}: строго {rows.count('strict')}, мягко {rows.count('soft')}, брак {rows.count('FAIL')} "
                  f"({rows.count('FAIL') / n:.0%})")


if __name__ == '__main__':
    main()
