"""Дом на склоне 3 % (повышение на восток), рядом машина, человек и дерево → рельеф и предметы вокруг.

Камера — три яруса: стены, крыша и земля у стен (так рекомендуем снимать, чтобы попал рельеф).
"""
from __future__ import annotations

import math

import numpy as np
import open3d as o3d

from house import bundle as bundle_io
from house.run import process
from house.surroundings import classify
from tests.test_synthetic_house import F, IMG_H, IMG_W, LENGTH, WIDTH, look_pose, render_depth, walk, house_mesh

SLOPE = 0.03


def scene_mesh() -> o3d.geometry.TriangleMesh:
    house = house_mesh()
    # Земля из house_mesh (вершины 10–13, треугольники 14–15) — заменяем склоном.
    v = np.asarray(house.vertices).copy()
    t = np.asarray(house.triangles)
    keep = [i for i in range(len(t)) if not set(t[i]) & {10, 11, 12, 13}]
    mesh = o3d.geometry.TriangleMesh(o3d.utility.Vector3dVector(v), o3d.utility.Vector3iVector(t[keep]))
    xs = np.arange(-30, 31, 1.0)
    gx, gz = np.meshgrid(xs, xs)
    gy = SLOPE * gx
    gv = np.c_[gx.ravel(), gy.ravel(), gz.ravel()]
    n = len(xs)
    tris = []
    for i in range(n - 1):
        for j in range(n - 1):
            a, b, c, d = i * n + j, i * n + j + 1, (i + 1) * n + j + 1, (i + 1) * n + j
            tris += [(a, c, b), (a, d, c)]
    ground = o3d.geometry.TriangleMesh(o3d.utility.Vector3dVector(gv), o3d.utility.Vector3iVector(np.array(tris)))
    car = o3d.geometry.TriangleMesh.create_box(4.5, 1.25, 1.8).translate((-2.25, 0.0, 4.75))
    person = o3d.geometry.TriangleMesh.create_box(0.45, 1.75, 0.35).translate((-3.2, -0.096, -6.0))
    trunk = o3d.geometry.TriangleMesh.create_box(0.25, 2.0, 0.25).translate((6.9, 0.2, -6.1))
    crown = o3d.geometry.TriangleMesh.create_sphere(1.2).translate((7.0, 3.0, -6.0))
    return mesh + ground + car + person + trunk + crown


def make_scan(tmp_path):
    rng = np.random.default_rng(11)
    scene = o3d.t.geometry.RaycastingScene()
    scene.add_triangles(o3d.t.geometry.TriangleMesh.from_legacy(scene_mesh()))
    frames, files = [], {}
    jpeg = bundle_io.tiny_jpeg()
    i = 0
    for position, wall in walk(3.2, 0.6):
        for aim, tier in ((2.0, "wall"), (4.6, "roof"), (-1.2, "wall")):
            i += 1
            pose = look_pose(position, wall + [0, aim, 0])
            depth, conf = render_depth(scene, pose, rng)
            name = f"{i:06d}"
            files[f"frames/{name}.jpg"] = jpeg
            files[f"depth/{name}.f16"] = depth.tobytes()
            files[f"conf/{name}.u8"] = conf.tobytes()
            frames.append({"i": i, "t": i * 0.4, "image": f"frames/{name}.jpg", "depth": f"depth/{name}.f16", "conf": f"conf/{name}.u8",
                           "pose": pose.T.reshape(-1).tolist(), "K": [F, F, IMG_W / 2, IMG_H / 2], "tracking": "normal",
                           "exposure": 0.008, "tier": tier, "sharpness": 100.0})
    manifest = {
        "format": "smetapro-house-scan", "version": 1, "kind": "house", "createdAt": "2026-11-28T00:00:00Z",
        "device": "synthetic", "lidar": True, "ios": "26", "image": {"width": IMG_W, "height": IMG_H},
        "depth": {"width": 256, "height": 192, "format": "f16", "units": "m"},
        "world": {"alignment": "gravityAndHeading", "up": [0, 1, 0], "units": "m", "location": {"lat": 55.75, "lon": 37.6, "accuracy": 5}},
        "coverage": {"sectors": 36, "walls": 1.0, "roof": 1.0}, "control": [], "frames": frames,
    }
    return bundle_io.write(tmp_path, manifest, files)


def near(objects, x, z, kind=None, tol=1.2):
    found = [o for o in objects if math.hypot(o["center"][0] - x, o["center"][1] - z) < tol and (kind is None or o["kind"] == kind)]
    return found[0] if found else None


def test_terrain_and_objects(tmp_path):
    house = process(make_scan(tmp_path), tmp_path / "out")
    s = house["surroundings"]
    stats = s["terrain"]["stats"]
    objects = s["objects"]
    print("рельеф", stats)
    print("предметы", [(o["kind"], o["center"], o["size"]) for o in objects])
    assert abs(stats["slopePct"] - SLOPE * 100) < 1.0, stats
    assert abs(((stats["fallAzimuthDeg"] - 270) + 180) % 360 - 180) < 25, stats  # вода стекает на запад
    assert stats["range"] > 0.2
    car = near(objects, 0.0, 5.65, "car", tol=1.5)
    assert car is not None, objects
    assert abs(max(car["size"][:2]) - 4.5) < 0.7, car
    person = near(objects, -2.98, -5.83, "person")
    assert person is not None and person["suggest"] == "remove", objects
    tree = near(objects, 7.0, -6.0, "tree", tol=1.5)
    assert tree is not None, objects


def test_classify_by_size():
    assert classify(4.6, 1.8, 1.5, 1.6, 1.6) == "car"
    assert classify(0.5, 0.4, 1.8, 0.4, 0.4) == "person"
    assert classify(2.6, 2.4, 6.0, 0.3, 2.4) == "tree"
    assert classify(12.0, 0.15, 1.8, 0.1, 0.1) == "fence"
    assert classify(4.0, 3.0, 2.6, 3.0, 3.0) == "structure"
    assert classify(1.2, 1.0, 1.0, 1.0, 1.0) == "bush"
