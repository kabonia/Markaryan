"""Что вокруг дома: рельеф земли (сетка высот) и предметы — машины, люди, деревья, кусты, заборы, постройки.

Рельеф — нижний слой точек LiDAR в клетках 0,5 × 0,5 м (выше — предметы), дыры заполняются от соседей.
Предметы — всё, что выше земли на 25 см и вне дома, разбивается на кластеры (DBSCAN) и узнаётся по размерам
и форме: машина 3–6 × 1,4–2,4 × 1,1–2,2 м, человек узкий 1,2–2,1 м, дерево — тонкий ствол и широкая крона…
Люди в кадре — помеха: приложение по умолчанию их прячет; остальное можно оставить, убрать или передвинуть.
"""
from __future__ import annotations

import math

import numpy as np
import open3d as o3d

KINDS_RU = {"car": "машина", "person": "человек", "tree": "дерево", "bush": "куст", "fence": "забор",
            "structure": "постройка", "object": "предмет"}


def _inside(points_xz: np.ndarray, poly: np.ndarray) -> np.ndarray:
    """Точки внутри многоугольника (луч вправо, векторно)."""
    x, z = points_xz[:, 0], points_xz[:, 1]
    inside = np.zeros(len(points_xz), bool)
    n = len(poly)
    for i in range(n):
        x0, z0 = poly[i]
        x1, z1 = poly[(i + 1) % n]
        cond = (z0 > z) != (z1 > z)
        with np.errstate(divide="ignore", invalid="ignore"):
            xs = x0 + (z - z0) * (x1 - x0) / (z1 - z0)
        inside ^= cond & (x < xs)
    return inside


def _expand(poly: np.ndarray, d: float) -> np.ndarray:
    """Контур дома, раздвинутый на d (от центра — для свесов и отступа)."""
    c = poly.mean(axis=0)
    out = []
    for p in poly:
        v = p - c
        n = np.linalg.norm(v)
        out.append(p + v / max(n, 1e-6) * d * 1.42)
    return np.array(out)


def _terrain(pts: np.ndarray, ground_y: float, house_mask: np.ndarray, center: np.ndarray, reach: float, cell: float):
    near = (np.abs(pts[:, [0, 2]] - center) < reach).all(axis=1)
    cand = pts[near & ~house_mask & (pts[:, 1] < ground_y + 3.0)]
    x0, z0 = center[0] - reach, center[1] - reach
    cols = rows = int(math.ceil(2 * reach / cell))
    heights = np.full((rows, cols), np.nan)
    if len(cand) < 50:
        return heights, (x0, z0, cols, rows)
    ix = np.clip(((cand[:, 0] - x0) / cell).astype(int), 0, cols - 1)
    iz = np.clip(((cand[:, 2] - z0) / cell).astype(int), 0, rows - 1)
    key = iz * cols + ix
    order = np.lexsort((cand[:, 1], key))
    key, ys = key[order], cand[order, 1]
    starts = np.flatnonzero(np.r_[True, key[1:] != key[:-1]])
    counts = np.diff(np.r_[starts, len(key)])
    for s, c, k in zip(starts, counts, key[starts]):
        if c >= 4:
            heights[k // cols, k % cols] = ys[s + int(c * 0.1)] - ground_y   # 10-й перцентиль — земля, не трава и не шум
    # Земля под машиной или сараем не видна — нижний слой там их крыша. Морфологический фильтр, как в обработке
    # лидарной съёмки: в окнах 1,5 / 4,5 / 7,5 м землёй считается нижняя поверхность с допуском на склон до 20 %;
    # всё, что заметно выше, — предмет, и землю под ним заполняем от краёв.
    ground = heights.copy()
    for w in (3, 9, 15):
        half = w // 2
        padded = np.pad(ground, half, constant_values=np.nan)
        windows = np.lib.stride_tricks.sliding_window_view(padded, (w, w)).reshape(rows, cols, -1)
        with np.errstate(all="ignore"):
            low = np.nanmin(windows, axis=2)
        above = ~np.isnan(ground) & ~np.isnan(low) & (ground - low > 0.25 + 0.2 * half * cell)
        ground[above] = np.nan
    heights = ground
    # Дыры (под предметами и где земля не снята) — по соседям, до ~4 м от снятой земли.
    for _ in range(8):
        padded = np.pad(heights, 1, constant_values=np.nan)
        windows = np.lib.stride_tricks.sliding_window_view(padded, (3, 3)).reshape(rows, cols, -1)
        with np.errstate(all="ignore"):
            mean = np.nanmean(windows, axis=2)
        fill = np.isnan(heights) & ~np.isnan(mean)
        heights[fill] = mean[fill]
    return heights, (x0, z0, cols, rows)


def surroundings(cloud: o3d.geometry.PointCloud, house: dict, cell: float = 0.5, reach: float = 14.0) -> dict:
    pts = np.asarray(cloud.points)
    ground_y = float(house.get("groundY", 0.0))
    fp = house["footprint"]
    poly = np.array((fp.get("polygon") or {}).get("corners") or fp["corners"], float)
    roof = house.get("roof", {})
    overhang = max((roof.get("overhangEave") or {}).get("value") or 0.0, (roof.get("overhangGable") or {}).get("value") or 0.0)
    center = poly.mean(axis=0)
    house_mask = _inside(pts[:, [0, 2]], _expand(poly, overhang + 0.35))
    heights, grid = _terrain(pts, ground_y, house_mask, center, reach, cell)
    x0, z0, cols, rows = grid

    def terrain_at(xz: np.ndarray) -> np.ndarray:
        ix = np.clip(((xz[:, 0] - x0) / cell).astype(int), 0, cols - 1)
        iz = np.clip(((xz[:, 1] - z0) / cell).astype(int), 0, rows - 1)
        h = heights[iz, ix]
        return np.where(np.isnan(h), 0.0, h)

    # Статистика рельефа.
    cx, cz = np.meshgrid(x0 + (np.arange(cols) + 0.5) * cell, z0 + (np.arange(rows) + 0.5) * cell)
    valid = ~np.isnan(heights)
    stats = {"cells": int(valid.sum())}
    if valid.sum() >= 12:
        hv = heights[valid]
        a, b, c = np.linalg.lstsq(np.c_[cx[valid], cz[valid], np.ones(valid.sum())], hv, rcond=None)[0]
        fall = math.degrees(math.atan2(-a, b)) % 360            # куда стекает вода: (−a, −b) в x/z; север = −z
        pad = _inside(np.c_[cx.ravel(), cz.ravel()], _expand(poly, 3.0)).reshape(rows, cols) & valid
        pad &= ~_inside(np.c_[cx.ravel(), cz.ravel()], poly).reshape(rows, cols)
        # Уклон к дому: вода с участка течёт к стенам (вектор стока смотрит на центр дома).
        toward = []
        for i in range(len(poly)):
            mid = (poly[i] + poly[(i + 1) % len(poly)]) / 2
            out = mid - center
            out /= max(np.linalg.norm(out), 1e-6)
            near_ring = (np.abs(cx - mid[0]) < 2.5) & (np.abs(cz - mid[1]) < 2.5) & valid
            if near_ring.sum() >= 4:
                far = (cx - mid[0]) * out[0] + (cz - mid[1]) * out[1]
                if np.ptp(far[near_ring]) > 0.5:
                    k = np.polyfit(far[near_ring], heights[near_ring], 1)[0]
                    toward.append(k)
        stats.update({
            "min": round(float(np.percentile(hv, 2)), 2), "max": round(float(np.percentile(hv, 98)), 2),
            "range": round(float(np.percentile(hv, 98) - np.percentile(hv, 2)), 2),
            "slopePct": round(float(math.hypot(a, b) * 100), 1), "fallAzimuthDeg": round(fall, 0),
            "cutM3": round(float(np.clip(heights[pad], 0, None).sum() * cell * cell), 1),
            "fillM3": round(float(np.clip(-heights[pad], 0, None).sum() * cell * cell), 1),
            "padArea": round(float(pad.sum() * cell * cell), 1),
            # Земля повышается от дома наружу (k > 0) → вода течёт к стенам.
            "towardHouse": bool(toward and max(toward) > 0.02),
        })

    # Предметы: выше земли на 25 см, вне дома, в зоне обхода.
    near = (np.abs(pts[:, [0, 2]] - center) < reach).all(axis=1)
    above = pts[near & ~house_mask]
    hag = above[:, 1] - ground_y - terrain_at(above[:, [0, 2]])
    keep = (hag > 0.25) & (hag < 18)
    obj, obj_h = above[keep], hag[keep]
    objects: list[dict] = []
    if len(obj) >= 40:
        pc = o3d.geometry.PointCloud(o3d.utility.Vector3dVector(obj))
        labels = np.array(pc.cluster_dbscan(eps=0.3, min_points=12, print_progress=False))
        for label in sorted(set(labels.tolist()) - {-1}):
            m = labels == label
            if m.sum() < 40:
                continue
            p, h = obj[m], obj_h[m]
            xz = p[:, [0, 2]]
            c = xz.mean(axis=0)
            cov = np.cov((xz - c).T)
            w, v = np.linalg.eigh(cov)
            axis = v[:, 1]
            along, across = (xz - c) @ axis, (xz - c) @ v[:, 0]
            length = float(np.percentile(along, 98) - np.percentile(along, 2))
            width = float(np.percentile(across, 98) - np.percentile(across, 2))
            top = float(np.percentile(h, 98))
            low_spread = high_spread = 0.0
            low, high = h < min(1.0, top * 0.35), h > top * 0.6
            if low.sum() > 5:
                low_spread = float(np.ptp(xz[low] @ axis) + np.ptp(xz[low] @ v[:, 0])) / 2
            if high.sum() > 5:
                high_spread = float(np.ptp(xz[high] @ axis) + np.ptp(xz[high] @ v[:, 0])) / 2
            kind = classify(length, width, top, low_spread, high_spread)
            yaw = math.degrees(math.atan2(axis[1], axis[0]))
            objects.append({
                "id": len(objects), "kind": kind, "ru": KINDS_RU[kind],
                "center": [round(float(c[0]), 3), round(float(c[1]), 3)],
                "base": round(float(terrain_at(c[None])[0]), 3),
                "size": [round(length, 2), round(width, 2), round(top, 2)],
                "yawDeg": round(yaw, 1), "points": int(m.sum()),
                "crown": round(high_spread / 2, 2) if kind == "tree" else None,
                "suggest": "remove" if kind == "person" else "keep",
            })
    heights_out = [None if np.isnan(x) else round(float(x), 2) for x in heights.ravel()]
    return {
        "terrain": {"origin": [round(float(x0), 3), round(float(z0), 3)], "cell": cell, "cols": cols, "rows": rows,
                    "heights": heights_out, "stats": stats},
        "objects": objects,
    }


def classify(length: float, width: float, height: float, low_spread: float, high_spread: float) -> str:
    """Тип предмета по габаритам (м) и форме: ширина низа и верха (ствол и крона у дерева)."""
    l, w = max(length, width), min(length, width)
    if height >= 2.4 and high_spread > 1.0 and low_spread < 0.7 * high_spread and l < 12:
        return "tree"
    if 1.2 <= height <= 2.15 and l <= 0.95 and w <= 0.75:
        return "person"
    if 3.0 <= l <= 6.2 and 1.0 <= w <= 2.5 and 1.0 <= height <= 2.3:   # дальний бок у стены часто не виден
        return "car"
    if l >= 2.5 and w <= 0.6 and 0.5 <= height <= 2.8:
        return "fence"
    if l >= 1.8 and w >= 1.6 and height >= 1.9:
        return "structure"
    if 0.3 <= height <= 2.4 and l <= 3.2 and l / max(w, 0.1) < 2.2:
        return "bush"
    return "object"
