"""Обработка одного скана: python -m house.run scan.zip out/

Шаги этапа 1b (без нейросетей): глубина LiDAR + позы ARKit → TSDF-сетка → плоскости → house.json + house.glb.
Крыша по фото — если задан OPENROUTER_API_KEY. Сегментация и splatting — следующие шаги (SPEC §1.5).
"""
from __future__ import annotations

import json
import math
import os
import re
import sys
import time
from pathlib import Path

import numpy as np
import open3d as o3d

from . import bundle as bundle_io
from . import roof_ai
from .fuse import fuse
from .model import build_house, extract_planes


def stage(text: str, share: float) -> None:
    """Ход работы для сервера: строка «STAGE доля текст» в stderr."""
    print(f"STAGE {share:.2f} {text}", file=sys.stderr, flush=True)


def footprint_latlon(corners, location) -> list | None:
    """Углы дома (мир ARKit gravityAndHeading: x — восток, −z — север) → широта/долгота от точки старта скана."""
    if not location:
        return None
    lat0, lon0 = location["lat"], location["lon"]
    m_lat = 111_132.954 - 559.822 * math.cos(2 * math.radians(lat0)) + 1.175 * math.cos(4 * math.radians(lat0))
    m_lon = 111_412.84 * math.cos(math.radians(lat0)) - 93.5 * math.cos(3 * math.radians(lat0))
    return [[round(lat0 + (-z) / m_lat, 8), round(lon0 + x / m_lon, 8)] for x, z in corners]


def apply_photo_eave(house: dict, eave: dict | None) -> None:
    """Скаты лидар не видел (дом выше ~5 м) — карниз по верху снятой стены занижен. Берём карниз по фото:
    точки ИИ на линии карниза → лучи до плоскостей стен LiDAR."""
    if not eave:
        return
    lidar = (house.get("eaveHeight") or {}).get("value") or 0.0
    if house.get("planes", {}).get("roof", 0) == 0 and eave["height"] > lidar + 0.3:
        house["eaveHeight"] = {"value": eave["height"], "source": "photo", "sigma": max(0.03, eave.get("spread") or 0.05),
                               "note": f"карниз отмечен ИИ на {eave['frames']} фото, высота — лучами до стен LiDAR (лидар до верха не достаёт)"}
        if eave["height"] > 5.5:
            house.setdefault("warnings", []).append({"code": "tall", "text": "Дом выше досягаемости лидара (~5 м): верх измерен по фото лучами до стен, "
                                                     "точность ±5–10 см. Для точности до 2–3 см — режим «Высокий дом» (фото издалека, обработка на GPU)."})


def process(scan: Path, out: Path) -> dict:
    started = time.time()
    out.mkdir(parents=True, exist_ok=True)
    stage("Читаем скан", 0.02)
    bundle = bundle_io.load(scan)
    if not bundle.lidar:
        raise SystemExit("скан без LiDAR: нужен путь монокулярной глубины (SPEC §1.5 шаг 2)")
    stage("Собираем 3D-сетку по лидару", 0.1)
    mesh, cloud, used = fuse(bundle)
    stage("Находим стены, землю и скаты", 0.5)
    planes = extract_planes(cloud)
    house = build_house(planes, cloud)
    # Рельеф и предметы вокруг (машины, люди, деревья…) — не мешают макету, если не получилось.
    try:
        stage("Рельеф и предметы вокруг дома", 0.62)
        from .surroundings import surroundings
        house["surroundings"] = surroundings(cloud, house)
    except Exception as error:  # noqa: BLE001
        house["surroundingsError"] = str(error)[:300]
    # Крыша по фото (тип, покрытие, детали; конёк — лучами до фронтонов LiDAR). Нужен ключ OpenRouter, ≈ $0.03.
    if os.environ.get("OPENROUTER_API_KEY") and (house.get("gableWalls") or house.get("walls")) and os.environ.get("HOUSE_NO_AI") != "1" \
            and bundle.manifest.get("device") != "synthetic":
        try:
            stage("Крыша по фото", 0.7)
            corners = np.array(house["footprint"]["corners"])
            center = np.array([corners[:, 0].mean(), 0.0, corners[:, 1].mean()])
            gables = [(np.array(g["normal"]), g["d"], np.array(g["center"]), g["halfWidth"]) for g in house["gableWalls"]]
            walls = [(np.array(w["normal"]), w["d"], np.array(w["center"]), w["halfWidth"]) for w in house.get("walls", [])]
            photo = roof_ai.analyze(bundle, center, gables, house["groundY"], walls=walls)
            house["openings"] = photo.pop("openings", [])
            house["openingsSummary"] = {
                "windows": sum(1 for o in house["openings"] if o["kind"] in ("window", "balcony_door")),
                "doors": sum(1 for o in house["openings"] if o["kind"] in ("door", "garage_door")),
                "area": round(sum(o["area"] for o in house["openings"]), 2),
            }
            house["roof"]["byPhoto"] = photo
            ends = [e["height"] for e in photo["ridgeEnds"] if e["frames"] >= 2]
            ridge = house["roof"].get("ridgeHeight", {})
            if ends and ridge.get("source") != "measured":
                house["roof"]["ridgeHeight"] = {"value": round(float(np.median(ends)), 3), "source": "photo",
                                                "note": "конёк отмечен ИИ на фото, высота — лучами из поз ARKit до фронтона LiDAR"}
            if photo.get("roofType"):
                house["roof"]["typeByPhoto"] = photo["roofType"]
            apply_photo_eave(house, photo.get("eave"))
        except Exception as error:  # ИИ недоступен — геометрия LiDAR остаётся
            house["roof"]["byPhotoError"] = str(error)[:300]
    # Контрольный размер (рулетка): сравнение с измеренной стороной футпринта.
    control = [c for c in bundle.manifest.get("control", []) if c.get("kind") == "wall_length"]
    if control:
        measured = [house["footprint"]["gableWidth"]["value"], house["footprint"]["length"]["value"]]
        target = control[0]["meters"]
        nearest = min(measured, key=lambda m: abs(m - target))
        house["control"] = {"tape": target, "model": nearest, "deltaCm": round((nearest - target) * 100, 1)}
    # Недоступная сторона: длина из техпаспорта/замера изнутри — сверка с достроенной по соседним стенам.
    side = [c for c in bundle.manifest.get("control", []) if c.get("kind") == "blocked_side_length"]
    if side:
        sides = [house["footprint"]["gableWidth"], house["footprint"]["length"]]
        inferred = [s_ for s_ in sides if s_.get("source") == "extrapolated"] or sides
        target = side[0]["meters"]
        nearest = min((s_["value"] for s_ in inferred), key=lambda m: abs(m - target))
        house["blockedSide"] = {"tape": target, "model": nearest, "deltaCm": round((nearest - target) * 100, 1)}
    house["quality"] = {
        "framesWithDepth": used, "frames": len(bundle.frames), "rejectedBlurry": bundle.manifest.get("rejectedBlurry", 0),
        "coverage": bundle.manifest.get("coverage"), "seconds": round(time.time() - started, 1),
    }
    world = bundle.manifest.get("world", {})
    house["geo"] = {"location": world.get("location"), "alignment": world.get("alignment")}
    if world.get("alignment") == "gravityAndHeading":
        # Предварительно: точность = GPS (5–15 м) и компас (5–10°); точно — после привязки по углам участка.
        poly = house["footprint"].get("polygon")
        house["geo"]["footprintLatLon"] = footprint_latlon(poly["corners"] if poly else house["footprint"]["corners"], world.get("location"))
    if bundle.manifest.get("parcel"):
        house["parcel"] = {"cadNumber": bundle.manifest["parcel"].get("cadNumber")}
    stage("Сохраняем модель", 0.9)
    light = mesh.simplify_quadric_decimation(120_000)
    light.compute_vertex_normals()
    o3d.io.write_triangle_mesh(str(out / "house.glb"), light)
    # OBJ — его открывает iPhone (ModelIO/SceneKit) без сторонних библиотек.
    o3d.io.write_triangle_mesh(str(out / "house.obj"), light, write_vertex_colors=False, write_triangle_uvs=False)
    (out / "house.json").write_text(json.dumps(house, ensure_ascii=False, indent=1))
    return house


if __name__ == "__main__":
    target = Path(sys.argv[2] if len(sys.argv) > 2 else "out")
    try:
        result = process(Path(sys.argv[1]), target)
    except (ValueError, SystemExit) as error:
        # Понятная причина для приложения; технические тексты Python человеку не показываем.
        text = str(error)
        if not re.search(r"[А-Яа-я]", text):
            print(f"[worker] {type(error).__name__}: {text}", file=sys.stderr, flush=True)
            text = "мало данных для сборки макета — снимайте медленнее и со всех сторон"
        print(f"FAIL {text}", file=sys.stderr, flush=True)
        sys.exit(2)
    except Exception as error:  # noqa: BLE001 — любая другая ошибка: в журнал подробно, человеку — понятно
        print(f"[worker] {type(error).__name__}: {error}", file=sys.stderr, flush=True)
        print("FAIL внутренняя ошибка обработки — мы уже знаем о ней, попробуйте ещё раз позже", file=sys.stderr, flush=True)
        sys.exit(3)
    stage("Готово", 1.0)
    print(json.dumps(result, ensure_ascii=False, indent=1))
