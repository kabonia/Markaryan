#!/usr/bin/env python3
"""Улучшить до 4K: JOB/frames/NNNN.jpg → JOB/out/NNNN.jpg.

Real‑ESRGAN ×4 (BSD‑3) со сверхвыборкой до нужного размера: длинная сторона — plan.json {"width": 3840}.
Чёткие края и фактуры без «пластика»; ориентация фото из EXIF учитывается.
"""
import json, os, sys, time
from PIL import Image, ImageOps
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ai_common import enhance

JOB = sys.argv[1]


def status(stage, progress, **extra):
    tmp = os.path.join(JOB, "status.json.tmp")
    with open(tmp, "w") as f:
        json.dump({"stage": stage, "progress": round(progress, 3), **extra}, f)
    os.replace(tmp, os.path.join(JOB, "status.json"))


def main():
    started = time.time()
    path = os.path.join(JOB, "plan.json")
    plan = json.load(open(path)) if os.path.exists(path) else {}
    target = int(plan.get("width", 3840))
    names = sorted(f for f in os.listdir(os.path.join(JOB, "frames")) if f.lower().endswith((".jpg", ".jpeg", ".png")))
    if not names:
        raise RuntimeError("нет кадров")
    os.makedirs(os.path.join(JOB, "out"), exist_ok=True)
    for i, name in enumerate(names):
        status("enhance", i / len(names))
        img = ImageOps.exif_transpose(Image.open(os.path.join(JOB, "frames", name))).convert("RGB")
        long_side = max(img.size)
        goal = max(target, min(long_side, 4096))            # уже большое — не уменьшаем (до 4096)
        out_w = round(goal * img.width / long_side)
        src = img if long_side <= 2400 else img.resize((round(img.width * 2400 / long_side), round(img.height * 2400 / long_side)), Image.LANCZOS)
        enhance(src, out_w, keep=0.28, sharpen=0.18).save(os.path.join(JOB, "out", f"{i:04d}.jpg"), quality=93, subsampling=0)
    status("done", 1, seconds=round(time.time() - started, 1))


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        status("failed", 0, error=str(e)[:300])
        raise
