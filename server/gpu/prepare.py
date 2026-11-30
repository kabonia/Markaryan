#!/usr/bin/env python3
"""Подготовка кадров фото‑3D скана — что нужно для модели, а что нет.

  prepare.py JOB      JOB/images/*.jpg →
    • смазанные кадры → JOB/rejected/ (в сборке не участвуют, не больше четверти съёмки);
    • маски JOB/masks/<кадр>.png для COLMAP: небо, люди, машины, животные — чёрным, их точки не используются
      (иначе «призраки» и плывущие края). Если машина или велосипед — сам снимаемый предмет (занимает центр
      кадров), его не трогаем.
"""
import json, os, shutil, sys
import numpy as np
import cv2
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

JOB = sys.argv[1]
IMG = os.path.join(JOB, "images")
SKY = 2
# ADE20K: человек, машина, автобус, грузовик, фургон, велосипед, мопед, животное, лодка, самолёт.
MOVING = [12, 20, 80, 83, 102, 127, 116, 126, 76, 90]


def sharpness(path):
    g = cv2.imread(path, cv2.IMREAD_GRAYSCALE)
    if g is None:
        return 0.0
    g = cv2.resize(g, (800, max(1, round(800 * g.shape[0] / g.shape[1]))), interpolation=cv2.INTER_AREA)
    return float(cv2.Laplacian(g, cv2.CV_32F).var())


def main():
    names = sorted(f for f in os.listdir(IMG) if f.lower().endswith((".jpg", ".jpeg", ".png")))
    if not names:
        return
    scores = {n: sharpness(os.path.join(IMG, n)) for n in names}
    med = float(np.median(list(scores.values())))
    blurry = sorted((n for n in names if scores[n] < 0.35 * med), key=lambda n: scores[n])[: len(names) // 4]
    if blurry:
        os.makedirs(os.path.join(JOB, "rejected"), exist_ok=True)
        for n in blurry:
            shutil.move(os.path.join(IMG, n), os.path.join(JOB, "rejected", n))
    kept = [n for n in names if n not in blurry]

    from ai_common import segment_ade
    segs = {}
    coverage, centre = {c: [] for c in MOVING}, {c: [] for c in MOVING}
    for n in kept:
        # COLMAP читает пиксели как есть (без поворота по EXIF) — маска должна совпадать.
        img = Image.open(os.path.join(IMG, n)).convert("RGB")
        seg = segment_ade(img)
        segs[n] = (seg, img.size)
        h, w = seg.shape
        mid = seg[int(h * 0.3):int(h * 0.7), int(w * 0.3):int(w * 0.7)]
        for c in MOVING:
            coverage[c].append(float((seg == c).mean()))
            centre[c].append(float((mid == c).mean()))
    # Класс в центре большинства кадров — это и есть предмет съёмки (машина, лодка…): его не вырезаем.
    subject = {c for c in MOVING if centre[c] and (np.mean(centre[c]) > 0.25 or np.mean(coverage[c]) > 0.15)}
    drop = [SKY] + [c for c in MOVING if c not in subject]
    os.makedirs(os.path.join(JOB, "masks"), exist_ok=True)
    masked = 0
    for n, (seg, (W, H)) in segs.items():
        bad = np.isin(seg, drop).astype(np.uint8)
        if bad.any():
            masked += 1
            bad = cv2.dilate(bad, np.ones((9, 9), np.uint8))
        keep = cv2.resize((1 - bad) * 255, (W, H), interpolation=cv2.INTER_NEAREST).astype(np.uint8)
        cv2.imwrite(os.path.join(JOB, "masks", n + ".png"), keep)
    with open(os.path.join(JOB, "prepare.json"), "w") as f:
        json.dump({"images": len(names), "blurry": len(blurry), "masked": masked, "subject": sorted(subject)}, f)
    print(f"кадров {len(names)}, смазанных убрано {len(blurry)}, с масками {masked}, предмет: {sorted(subject)}", flush=True)


if __name__ == "__main__":
    main()
