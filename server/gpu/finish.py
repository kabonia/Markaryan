#!/usr/bin/env python3
"""Примерка отделки на фото комнаты: стены, пол, потолок — с сохранением света и теней; по желанию — убрать мебель.

  finish.py JOB      JOB/frames/0000.jpg (фото комнаты), JOB/plan.json → JOB/out/0000.jpg

plan.json: {"walls": "#E9E4DC" | null, "ceiling": "#F4F2EE" | null, "floor": "oak-light" | … | null,
            "declutter": false, "hfov": 68}
Нейросети на видеокарте: OneFormer (ADE20K, MIT) — стены, пол, потолок, мебель; LaMa (Apache‑2.0) — пустая комната;
Depth Anything V2 Small (Apache‑2.0) — плоскость пола для перспективы ламината и плитки. Текстуры — ambientCG (CC0).
"""
import json, math, os, sys, time
import numpy as np
import cv2
import torch
import torch.nn.functional as F
from PIL import Image, ImageOps

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from ai_common import dev, disparity

JOB = sys.argv[1]
TEXTURES = "/home/ubuntu/models/textures"
# Пол: файл текстуры (CC0) и сколько метров она покрывает.
FLOORS = {
    "oak-light": ("WoodFloor051", 2.0), "oak": ("WoodFloor007", 2.2), "walnut": ("WoodFloor064", 2.0),
    "aged": ("WoodFloor041", 2.4), "loft": ("WoodFloor043", 2.6), "marble": ("Marble012", 2.4),
    "microcement": ("Concrete034", 3.0), "concrete": ("Concrete019", 3.0), "tile-white": ("Tiles107", 1.8),
    "tile-checker": ("Tiles074", 1.8), "tile-azulejo": ("Tiles101", 1.2),
}
WALL, FLOOR, CEILING = 0, 3, 5
# Что остаётся в пустой комнате: стены, пол, потолок, окна, двери, шторы, лестница, колонны, радиаторы, свет.
STRUCTURE = {0, 1, 3, 5, 6, 8, 14, 18, 42, 53, 59, 82, 85, 121, 134, 146}


def status(stage, progress, **extra):
    tmp = os.path.join(JOB, "status.json.tmp")
    with open(tmp, "w") as f:
        json.dump({"stage": stage, "progress": round(progress, 3), **extra}, f)
    os.replace(tmp, os.path.join(JOB, "status.json"))


def to_linear(a):
    a = a.astype(np.float32) / 255
    return np.where(a <= 0.04045, a / 12.92, ((a + 0.055) / 1.055) ** 2.4)


def to_srgb(a):
    a = np.clip(a, 0, 1)
    return (np.where(a <= 0.0031308, a * 12.92, 1.055 * a ** (1 / 2.4) - 0.055) * 255 + 0.5).astype(np.uint8)


def hex_color(text):
    try:
        text = str(text).lstrip("#")
        return to_linear(np.array([[[int(text[i:i + 2], 16) for i in (0, 2, 4)]]], np.uint8))[0, 0]
    except Exception:
        return None


def luminance(a):
    return a[..., 0] * 0.2126 + a[..., 1] * 0.7152 + a[..., 2] * 0.0722


# MARK: Нейросети

_seg = None


def segment(img):
    """Классы ADE20K для каждого пикселя (OneFormer Swin‑L)."""
    global _seg
    from transformers import AutoProcessor, OneFormerForUniversalSegmentation
    if _seg is None:
        name = "shi-labs/oneformer_ade20k_swin_large"
        _seg = (AutoProcessor.from_pretrained(name), OneFormerForUniversalSegmentation.from_pretrained(name).to(dev).eval().half())
    proc, model = _seg
    W, H = img.size
    k = 1536 / max(W, H)
    small = img.resize((round(W * k), round(H * k)), Image.LANCZOS) if k < 1 else img
    inputs = proc(images=small, task_inputs=["semantic"], return_tensors="pt").to(dev)
    inputs["pixel_values"] = inputs["pixel_values"].half()
    with torch.no_grad():
        out = model(**inputs)
    seg = proc.post_process_semantic_segmentation(out, target_sizes=[(H, W)])[0]
    return seg.cpu().numpy().astype(np.int32)


_lama = None


def inpaint(rgb, mask):
    """LaMa: дорисовать то, что под маской (rgb uint8 H×W×3, mask bool)."""
    global _lama
    if _lama is None:
        _lama = torch.jit.load("/home/ubuntu/models/big-lama.pt", map_location="cuda").eval()
    H, W = mask.shape
    k = min(1.0, 1280 / max(W, H))                     # LaMa лучше всего до ~1300 px
    w, h = round(W * k / 8) * 8, round(H * k / 8) * 8
    x = torch.from_numpy(cv2.resize(rgb, (w, h), interpolation=cv2.INTER_AREA)).to(dev).permute(2, 0, 1)[None].float() / 255
    m = torch.from_numpy(cv2.resize(mask.astype(np.uint8), (w, h), interpolation=cv2.INTER_NEAREST)).to(dev)[None, None].float()
    with torch.no_grad():
        y = _lama(x, m)[0].clamp(0, 1).permute(1, 2, 0).cpu().numpy()
    filled = cv2.resize((y * 255).astype(np.uint8), (W, H), interpolation=cv2.INTER_CUBIC)
    soft = cv2.GaussianBlur(mask.astype(np.float32), (0, 0), 2.5)[..., None]
    return (rgb * (1 - soft) + filled * soft).astype(np.uint8)


def soft_mask(seg, ids, guide, r=6):
    """Маска поверхности: края — точно по краям на фото (сглаживание по картинке), без ореолов."""
    m = np.isin(seg, list(ids)).astype(np.float32)
    if m.sum() < 50:
        return None
    return np.clip(cv2.ximgproc.guidedFilter(guide, m, r, 1e-3), 0, 1)


def feather_mask(seg, ids):
    """Маска пола: ровные края с растушёвкой в 1–2 пикселя (без «волн» от сглаживания по картинке)."""
    m = np.isin(seg, list(ids)).astype(np.float32)
    if m.sum() < 50:
        return None
    m = cv2.morphologyEx(m, cv2.MORPH_OPEN, np.ones((5, 5), np.uint8))
    return np.clip(cv2.GaussianBlur(m, (0, 0), 1.2), 0, 1)


def shading(lin, mask, guide, radius):
    """Свет и тени на поверхности без её прежнего рисунка: яркость / средняя яркость поверхности, сглаженная по краям."""
    L = luminance(lin)
    hard = mask > 0.6
    ref = float(np.median(L[hard])) if hard.any() else float(L.mean())
    s = L / max(ref, 1e-4)
    smooth = cv2.ximgproc.guidedFilter(guide, s.astype(np.float32), radius, 4e-3)
    return np.clip(0.75 * smooth + 0.25 * s, 0, 2.2), ref


def compress(s):
    """Яркие места (у светильников, солнечные пятна) не выжигаются в белое."""
    over = np.maximum(s - 1, 0)
    return np.minimum(s, 1 + over / (1 + over * 0.9))


def keep_lights(lin, mask):
    """Светильники и блики остаются как на фото."""
    L = luminance(lin)
    glow = np.clip((L - 0.72) / 0.2, 0, 1)
    return mask * (1 - glow)


def albedo_groups(rgb, mask):
    """Стены разного исходного цвета (акцентная терракота и бежевые) — отдельные группы по оттенку:
    после покраски все станут одного цвета, а свет и тени внутри каждой останутся."""
    hard = mask > 0.6
    if hard.sum() < 200:
        return np.zeros(mask.shape, np.int32), 1
    lab = cv2.cvtColor(rgb, cv2.COLOR_RGB2LAB).astype(np.float32)
    ab = lab[..., 1:].reshape(-1, 2)
    pts = ab[hard.ravel()]
    pts = pts[np.random.RandomState(0).choice(len(pts), min(len(pts), 20000), replace=False)]
    _, _, centers = cv2.kmeans(pts, 3, None, (cv2.TERM_CRITERIA_EPS + cv2.TERM_CRITERIA_MAX_ITER, 30, 0.5), 3, cv2.KMEANS_PP_CENTERS)
    merged = []
    for c in centers:                                     # близкие оттенки — одна группа
        if all(np.linalg.norm(c - m) > 9 for m in merged):
            merged.append(c)
    centers = np.array(merged, np.float32)
    d = ((ab[:, None, :] - centers[None]) ** 2).sum(-1)
    return d.argmin(1).reshape(mask.shape).astype(np.int32), len(centers)


def paint(lin, mask, target, guide, rgb):
    """Перекрасить поверхность: новый цвет × свет и тени снимка; лёгкий оттенок света (тёплая лампа) остаётся."""
    mask = keep_lights(lin, mask)
    groups, count = albedo_groups(rgb, mask)
    L = luminance(lin)
    hard = mask > 0.6
    s = np.ones_like(L)
    tint = np.ones_like(lin)
    for g in range(count):
        sel = hard & (groups == g)
        if sel.sum() < 50:
            continue
        ref = float(np.median(L[sel]))
        mean = np.median(lin[sel], axis=0)
        area = groups == g
        s[area] = L[area] / max(ref, 1e-4)
        tint[area] = lin[area] / np.maximum(L[area][:, None], 1e-4) / np.maximum(mean / max(float(luminance(mean[None, None])[0, 0]), 1e-4), 1e-4)
    smooth = cv2.ximgproc.guidedFilter(guide, s.astype(np.float32), 10, 4e-3)
    s = np.clip(0.75 * smooth + 0.25 * s, 0, 2.2)
    ref_all = float(np.median(L[hard])) if hard.any() else 0.25
    s = compress(s) ** float(np.clip(0.6 + 0.4 * ref_all / 0.25, 0.6, 1.0))
    tint = cv2.GaussianBlur(tint.astype(np.float32), (0, 0), 6)
    new = target[None, None, :] * s[..., None] * (1 + 0.2 * (tint - 1))
    return lin * (1 - mask[..., None]) + new * mask[..., None]


# MARK: Пол с перспективой

_metric = None


def metric_depth(img):
    """Глубина в метрах (Depth Anything V2 Metric Indoor Small, Apache‑2.0)."""
    global _metric
    from transformers import AutoImageProcessor, AutoModelForDepthEstimation
    if _metric is None:
        name = "depth-anything/Depth-Anything-V2-Metric-Indoor-Small-hf"
        _metric = (AutoImageProcessor.from_pretrained(name), AutoModelForDepthEstimation.from_pretrained(name).to(dev).eval())
    proc, model = _metric
    inputs = proc(images=img, return_tensors="pt").to(dev)
    with torch.no_grad():
        d = model(**inputs).predicted_depth
    W, H = img.size
    return F.interpolate(d[:, None], size=(H, W), mode="bilinear", align_corners=False)[0, 0].cpu().numpy().astype(np.float64)


def floor_uv(img, mask, hfov):
    """Координаты на полу (метры) для каждого пикселя: плоскость пола по метрической глубине (RANSAC),
    дальше — точное пересечение луча камеры с плоскостью (ровная перспектива без шума глубины)."""
    W, H = img.size
    Z = metric_depth(img)
    f = (W / 2) / math.tan(math.radians(hfov) / 2)
    cx, cy = W / 2, H / 2
    gu, gv = np.meshgrid(np.arange(W, dtype=np.float64), np.arange(H, dtype=np.float64))
    hard = (mask > 0.6) & (Z > 0.2)
    if hard.sum() < 500:
        return None
    pts = np.stack([(gu[hard] - cx) / f * Z[hard], (gv[hard] - cy) / f * Z[hard], Z[hard]], 1)
    rs = np.random.RandomState(0)
    pts = pts[rs.choice(len(pts), min(len(pts), 30000), replace=False)]
    tol = 0.025 * float(np.median(pts[:, 2]))
    best, best_count = None, 0
    for _ in range(300):
        a, b, c = pts[rs.choice(len(pts), 3, replace=False)]
        n = np.cross(b - a, c - a)
        norm = np.linalg.norm(n)
        if norm < 1e-9:
            continue
        n /= norm
        count = int((np.abs((pts - a) @ n) < tol).sum())
        if count > best_count:
            best, best_count = (n, a), count
    if best is None:
        return None
    n, a = best
    inl = pts[np.abs((pts - a) @ n) < tol]
    centre = inl.mean(0)
    _, _, vt = np.linalg.svd(inl - centre, full_matrices=False)
    n = vt[2] / np.linalg.norm(vt[2])
    if n[1] > 0:                                          # нормаль — вверх (y изображения смотрит вниз)
        n = -n
    d0 = -float(n @ centre)                               # плоскость: n·P + d0 = 0; |d0| — высота камеры
    height = abs(d0)
    scale = 1.0 if 0.6 < height < 3.0 else 1.45 / max(height, 1e-6)
    ray = np.stack([(gu - cx) / f, (gv - cy) / f, np.ones_like(gu)], -1)
    denom = ray @ n
    t = np.where(np.abs(denom) > 1e-6, -d0 / np.where(np.abs(denom) > 1e-6, denom, 1), -1)
    valid = t > 0
    P = ray * np.where(valid, t, 0)[..., None] * scale
    forward = np.array([0.0, 0.0, 1.0]) - n * n[2]        # «вглубь комнаты» по полу
    forward /= np.linalg.norm(forward)
    side = np.cross(n, forward)
    return (P @ forward).astype(np.float32), (P @ side).astype(np.float32), valid


def lay_floor(lin, mask, img, material, hfov, guide, wall_ref):
    name, span = FLOORS[material]
    geo = floor_uv(img, mask, hfov)
    if geo is None:
        return lin
    along, across, valid = geo
    tex = to_linear(np.asarray(Image.open(os.path.join(TEXTURES, name + ".jpg")).convert("RGB")))
    t = torch.from_numpy(tex).to(dev).permute(2, 0, 1)[None]
    t = F.pad(t, (2, 2, 2, 2), mode="circular")
    levels = [t]
    while min(levels[-1].shape[-2:]) > 16 and len(levels) < 9:
        levels.append(F.avg_pool2d(levels[-1], 2))
    tw = tex.shape[1]
    # Доски вдоль взгляда: длинная сторона текстуры — «вглубь».
    uu, vv = along / span, across / span
    du = np.maximum(np.abs(np.gradient(uu, axis=1)), np.abs(np.gradient(uu, axis=0)))
    dv = np.maximum(np.abs(np.gradient(vv, axis=1)), np.abs(np.gradient(vv, axis=0)))
    lod = np.clip(np.log2(np.maximum(np.maximum(du, dv) * tw, 1e-6)) - 0.5, 0, len(levels) - 1).astype(np.float32)
    gx = torch.from_numpy(((uu % 1.0) * tw + 2) / (tw + 4) * 2 - 1).to(dev)
    gy = torch.from_numpy(((vv % 1.0) * tw + 2) / (tw + 4) * 2 - 1).to(dev)
    grid = torch.stack([gx, gy], -1)[None].float()
    level = torch.from_numpy(lod).to(dev)
    out = torch.zeros((3,) + lod.shape, device=dev)
    for i, lv in enumerate(levels):
        w = (1 - (level - i).abs()).clamp(min=0)
        if float(w.max()) <= 0:
            continue
        out += F.grid_sample(lv, grid, mode="bilinear", padding_mode="border", align_corners=False)[0] * w
    texture = out.permute(1, 2, 0).cpu().numpy()
    mask = keep_lights(lin, mask)
    s, ref = shading(lin, mask, guide, 26)
    # Только крупный свет и тени: рисунок старого пола (доски, швы) не должен проступать.
    hard = (mask > 0.5).astype(np.float32)
    blur = cv2.GaussianBlur(s * hard, (0, 0), 18) / np.maximum(cv2.GaussianBlur(hard, (0, 0), 18), 1e-3)
    s = compress(0.92 * blur + 0.08 * s)
    # Сколько света падает на пол: по прежнему полу и по стенам (их цвет обычно светлый).
    light = math.sqrt(max(ref, 1e-4) / 0.3 * max(wall_ref, 1e-4) / 0.65) if wall_ref else max(ref, 1e-4) / 0.3
    light = float(np.clip(light, 0.25, 3.0))
    new = texture * s[..., None] * light
    m = mask * valid
    return lin * (1 - m[..., None]) + new * m[..., None]


def main():
    started = time.time()
    path = os.path.join(JOB, "plan.json")
    plan = json.load(open(path)) if os.path.exists(path) else {}
    names = sorted(f for f in os.listdir(os.path.join(JOB, "frames")) if f.lower().endswith((".jpg", ".jpeg", ".png")))
    if not names:
        raise RuntimeError("нет кадров")
    img = ImageOps.exif_transpose(Image.open(os.path.join(JOB, "frames", names[0]))).convert("RGB")
    k = 2048 / max(img.size)
    if k < 1:
        img = img.resize((round(img.width * k), round(img.height * k)), Image.LANCZOS)
    status("segment", 0.1)
    seg = segment(img)
    rgb = np.asarray(img).copy()
    if plan.get("declutter"):
        status("declutter", 0.3)
        clutter = ~np.isin(seg, list(STRUCTURE))
        clutter = cv2.dilate(clutter.astype(np.uint8), np.ones((17, 17), np.uint8)) > 0
        rgb = inpaint(rgb, clutter)
        img = Image.fromarray(rgb)
        seg = segment(img)
    status("finish", 0.6)
    guide = rgb.astype(np.float32) / 255
    lin = to_linear(rgb)
    wall_mask = soft_mask(seg, {WALL}, guide)
    wall_ref = None
    if wall_mask is not None:
        hard = wall_mask > 0.6
        wall_ref = float(np.median(luminance(lin)[hard])) if hard.any() else None
    walls, ceiling = hex_color(plan.get("walls")), hex_color(plan.get("ceiling"))
    floor = plan.get("floor") if plan.get("floor") in FLOORS else None
    if floor:
        floor_mask = feather_mask(seg, {FLOOR})
        if floor_mask is not None:
            lin = lay_floor(lin, floor_mask, img, floor, float(plan.get("hfov", 68)), guide, wall_ref)
    if walls is not None and wall_mask is not None:
        lin = paint(lin, wall_mask, walls, guide, rgb)
    if ceiling is not None:
        m = soft_mask(seg, {CEILING}, guide)
        if m is not None:
            lin = paint(lin, m, ceiling, guide, rgb)
    os.makedirs(os.path.join(JOB, "out"), exist_ok=True)
    Image.fromarray(to_srgb(lin)).save(os.path.join(JOB, "out", "0000.jpg"), quality=93, subsampling=0)
    found = {name: bool(np.isin(seg, [cls]).mean() > 0.01) for name, cls in (("walls", WALL), ("floor", FLOOR), ("ceiling", CEILING))}
    status("done", 1, seconds=round(time.time() - started, 1), found=found)


if __name__ == "__main__":
    try:
        main()
    except Exception as e:
        status("failed", 0, error=str(e)[:300])
        raise
