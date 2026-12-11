"""Эталоны «Поверхностей любой формы» из FreeCAD (только для тестов, не для приложения).

Строит в FreeCAD (модуль Part, ядро OpenCascade) точные поверхности и тела для набора размеров по каждой форме
SurfaceShapeKind и снимает: площадь поверхности (развёртку), площадь в плане, длину дуги/образующей, торцы, объём,
периметр. Плюс раскрой листов арочного навеса (CalculationKind.archRoof) по длине дуги FreeCAD.
Результат — Tests/Fixtures/surfaces-golden.json; Swift‑тест Tests/SurfaceGolden сверяет с ним SurfaceGeometry.

Запуск (FreeCAD 26.3 из conda-forge, та же версия, что в cad-worker/Dockerfile):
    mamba create -p /opt/fc -c conda-forge freecad=26.3 python=3.11
    /opt/fc/bin/python tools/freecad/surfaces_golden.py
CI FreeCAD не нужен: эталон лежит в репозитории, пересобирается этим скриптом по требованию.
"""

# FreeCAD при импорте выполняет свои скрипты в пространстве __main__ и убирает из него часть модулей —
# поэтому стандартные модули импортируются после него.
import FreeCAD as App  # noqa: N813, E402
import Part  # noqa: E402
from FreeCAD import Vector as V  # noqa: E402

import datetime  # noqa: E402
import json  # noqa: E402
import math  # noqa: E402
import os  # noqa: E402
import sys  # noqa: E402

OUT = os.path.join(os.path.dirname(__file__), "..", "..", "Tests", "Fixtures", "surfaces-golden.json")


def arc_xz(span, rise):
    """Дуга окружности в плоскости XZ через пяты (0,0,0), (span,0,0) и верх (span/2,0,rise)."""
    return Part.Arc(V(0, 0, 0), V(span / 2, 0, rise), V(span, 0, 0)).toShape()


def end_face(span, rise):
    arc = arc_xz(span, rise)
    chord = Part.LineSegment(V(span, 0, 0), V(0, 0, 0)).toShape()
    return Part.Face(Part.Wire([arc, chord]))


def vault(span, rise, length):
    arc = arc_xz(span, rise)
    surface = arc.extrude(V(0, length, 0))  # грань свода
    end = end_face(span, rise)
    solid = end.extrude(V(0, length, 0))
    return {
        "area": surface.Area,
        "projection": span * length,
        "perimeter": surface.Faces[0].OuterWire.Length,
        "arcLength": arc.Length,
        "endsArea": 2 * end.Area,
        "volume": solid.Volume,
    }


def dome(diameter, rise):
    """Сферический сегмент: дуга от края основания до вершины, вращение вокруг оси Z."""
    a = diameter / 2
    radius = (a * a + rise * rise) / (2 * rise)
    z0 = rise - radius  # центр сферы на оси
    # Средняя точка дуги — на половине угла между краем и вершиной.
    start = math.atan2(0 - z0, a)
    end = math.pi / 2
    mid = (start + end) / 2
    arc = Part.Arc(V(a, 0, 0), V(radius * math.cos(mid), 0, z0 + radius * math.sin(mid)), V(0, 0, rise)).toShape()
    surface = arc.revolve(V(0, 0, 0), V(0, 0, 1), 360)
    profile = Part.Face(Part.Wire([arc, Part.LineSegment(V(0, 0, rise), V(0, 0, 0)).toShape(),
                                   Part.LineSegment(V(0, 0, 0), V(a, 0, 0)).toShape()]))
    solid = profile.revolve(V(0, 0, 0), V(0, 0, 1), 360)
    return {
        "area": surface.Area,
        "projection": math.pi * a * a,
        "perimeter": 2 * math.pi * a,
        "arcLength": arc.Length,
        "volume": solid.Volume,
        "radius": radius,
    }


def cone(diameter, rise):
    r = diameter / 2
    solid = Part.makeCone(r, 0, rise)
    lateral = sum(f.Area for f in solid.Faces if "Cone" in type(f.Surface).__name__)
    return {
        "area": lateral,
        "projection": math.pi * r * r,
        "perimeter": 2 * math.pi * r,
        "arcLength": math.hypot(r, rise),
        "volume": solid.Volume,
    }


def hip_roof(length, width, rise):
    base = [V(0, 0, 0), V(length, 0, 0), V(length, width, 0), V(0, width, 0)]
    apex = V(length / 2, width / 2, rise)
    sides = [Part.Face(Part.makePolygon([base[i], base[(i + 1) % 4], apex, base[i]])) for i in range(4)]
    bottom = Part.Face(Part.makePolygon(base + [base[0]]))
    solid = Part.Solid(Part.Shell(sides + [bottom]))
    return {
        "area": sum(f.Area for f in sides),
        "projection": length * width,
        "perimeter": 2 * (length + width),
        "arcLength": (apex - base[0]).Length,  # боковое ребро
        "volume": abs(solid.Volume),
    }


def wave(span, amplitude, waves, length):
    """Синусоида y = (A/2)·sin(2π·n·x / w): B‑сплайн по 2001 точке (отклонение от синуса — доли микрона)."""
    pts = [V(span * i / 2000, 0, amplitude / 2 * math.sin(2 * math.pi * waves * i / 2000)) for i in range(2001)]
    curve = Part.BSplineCurve()
    curve.interpolate(pts)
    edge = curve.toShape()
    surface = edge.extrude(V(0, length, 0))
    return {
        "area": surface.Area,
        "projection": span * length,
        "perimeter": 2 * edge.Length + 2 * length,
        "arcLength": edge.Length,
    }


def flat(face, extra=None):
    result = {"area": face.Area, "projection": face.Area, "perimeter": face.OuterWire.Length}
    result.update(extra or {})
    return result


def sector(radius, angle):
    t = math.radians(angle)
    if angle >= 360:
        circle = Part.Face(Part.Wire(Part.makeCircle(radius)))
        return flat(circle, {"arcLength": 2 * math.pi * radius, "radius": radius})
    arc = Part.makeCircle(radius, V(0, 0, 0), V(0, 0, 1), 0, angle)
    lines = [Part.LineSegment(V(0, 0, 0), V(radius, 0, 0)).toShape(),
             Part.LineSegment(V(radius * math.cos(t), radius * math.sin(t), 0), V(0, 0, 0)).toShape()]
    face = Part.Face(Part.Wire([lines[0], arc, lines[1]]))
    return flat(face, {"arcLength": arc.Length, "radius": radius})


def segment(span, rise):
    face = end_face(span, rise)
    radius = (span * span / 4 + rise * rise) / (2 * rise)
    return flat(face, {"arcLength": arc_xz(span, rise).Length, "radius": radius})


def polygon(points):
    return flat(Part.Face(Part.makePolygon([V(x, y, 0) for x, y in points] + [V(*points[0], 0)])))


def rectangle(length, width):
    return polygon([(0, 0), (length, 0), (length, width), (0, width)])


def triangle(base, height):
    return polygon([(0, 0), (base, 0), (base / 2, height)])


def trapezoid(bottom, top, height):
    d = (bottom - top) / 2
    return polygon([(0, 0), (bottom, 0), (bottom - d, height), (d, height)])


def circle(diameter):
    r = diameter / 2
    return flat(Part.Face(Part.Wire(Part.makeCircle(r))), {"radius": r})


CASES = [
    ("vault", {"span": 4, "rise": 1, "length": 6}),
    ("vault", {"span": 6, "rise": 0.6, "length": 12}),   # пологий навес над машиной
    ("vault", {"span": 3, "rise": 2.2, "length": 5}),    # подкова: больше полукруга
    ("vault", {"span": 12, "rise": 4, "length": 30}),    # ангар
    ("semicircleVault", {"span": 6, "length": 12}),
    ("semicircleVault", {"span": 3.2, "length": 8}),     # теплица
    ("dome", {"diameter": 4, "rise": 2}),                # полусфера
    ("dome", {"diameter": 6, "rise": 1}),                # пологий купол
    ("dome", {"diameter": 3, "rise": 2.5}),              # выше полусферы
    ("cone", {"diameter": 4, "rise": 1.5}),
    ("cone", {"diameter": 6, "rise": 4}),
    ("hipRoof", {"length": 6, "width": 4, "rise": 1.5}),
    ("hipRoof", {"length": 4, "width": 4, "rise": 2}),
    ("hipRoof", {"length": 10, "width": 8, "rise": 3.2}),
    ("wave", {"span": 6, "amplitude": 0.5, "waves": 2, "length": 4}),
    ("wave", {"span": 8, "amplitude": 1.2, "waves": 1.5, "length": 3}),
    ("rectangle", {"length": 5, "width": 3}),
    ("triangle", {"base": 6, "height": 2}),
    ("trapezoid", {"bottom": 6, "top": 3, "height": 2}),
    ("circle", {"diameter": 3}),
    ("sector", {"radius": 2, "angle": 90}),
    ("sector", {"radius": 3, "angle": 225}),
    ("sector", {"radius": 1.5, "angle": 360}),
    ("segment", {"span": 4, "rise": 1}),
    ("segment", {"span": 2, "rise": 1.6}),
    ("polygon", {"points": [[0, 0], [6, 0], [6, 4], [3, 6], [0, 4]]}),
    ("polygon", {"points": [[0, 0], [6, 0], [6, 2], [3, 2], [3, 4], [0, 4]]}),  # Г‑образный
]

BUILD = {
    "vault": lambda v: vault(v["span"], v["rise"], v["length"]),
    "semicircleVault": lambda v: vault(v["span"], v["span"] / 2, v["length"]),
    "dome": lambda v: dome(v["diameter"], v["rise"]),
    "cone": lambda v: cone(v["diameter"], v["rise"]),
    "hipRoof": lambda v: hip_roof(v["length"], v["width"], v["rise"]),
    "wave": lambda v: wave(v["span"], v["amplitude"], v["waves"], v["length"]),
    "rectangle": lambda v: rectangle(v["length"], v["width"]),
    "triangle": lambda v: triangle(v["base"], v["height"]),
    "trapezoid": lambda v: trapezoid(v["bottom"], v["top"], v["height"]),
    "circle": lambda v: circle(v["diameter"]),
    "sector": lambda v: sector(v["radius"], v["angle"]),
    "segment": lambda v: segment(v["span"], v["rise"]),
    "polygon": lambda v: polygon([tuple(p) for p in v["points"]]),
}


def sheets_along_arc(arc, length, sheet_width, sheet_length):
    """Раскрой как в ArcMath.sheetsAlongArc: полосы поперёк, из листа — целое число полос длиной в дугу."""
    strips = math.ceil(length / sheet_width - 1e-9)
    if arc <= sheet_length + 1e-9:
        per_sheet = max(1, math.floor(sheet_length / arc + 1e-9))
        return strips, math.ceil(strips / per_sheet)
    return strips, strips * math.ceil(arc / sheet_length - 1e-9)


# Арочные навесы: сотовый поликарбонат 2,1 × 6 и 2,1 × 12 (полезная 2,05), профлист С‑20 1,15 × 6 (полезная 1,1).
SHEETS = [
    {"span": 4, "rise": 1, "length": 6, "sheetWidth": 2.05, "sheetLength": 6, "material": "polycarbonate"},
    {"span": 3, "rise": 0.8, "length": 8, "sheetWidth": 2.05, "sheetLength": 6, "material": "polycarbonate"},
    {"span": 6, "rise": 3, "length": 12, "sheetWidth": 2.05, "sheetLength": 6, "material": "polycarbonate"},
    {"span": 6, "rise": 3, "length": 12, "sheetWidth": 2.05, "sheetLength": 12, "material": "polycarbonate"},
    {"span": 5, "rise": 1.2, "length": 9, "sheetWidth": 1.1, "sheetLength": 6, "material": "profiled"},
    {"span": 8, "rise": 2, "length": 15, "sheetWidth": 1.1, "sheetLength": 6, "material": "profiled"},
]


def main():
    cases = []
    for shape, values in CASES:
        measured = BUILD[shape](values)
        cases.append({"shape": shape, "values": values, "freecad": {k: round(v, 9) for k, v in measured.items()}})
    sheets = []
    for s in SHEETS:
        arc = arc_xz(s["span"], s["rise"]).Length
        strips, count = sheets_along_arc(arc, s["length"], s["sheetWidth"], s["sheetLength"])
        sheets.append({**s, "freecad": {"arcLength": round(arc, 9), "area": round(arc * s["length"], 9), "strips": strips, "sheets": count}})
    version = App.Version()
    out = {
        "generator": "tools/freecad/surfaces_golden.py",
        "freecad": ".".join(version[:3]),
        "freecadBuild": version[3].strip() if len(version) > 3 else "",
        "python": sys.version.split()[0],
        "date": datetime.date.today().isoformat(),
        "units": "meters, square meters, cubic meters",
        "cases": cases,
        "sheets": sheets,
    }
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, indent=2)
        f.write("\n")
    print(f"FreeCAD {out['freecad']}: {len(cases)} shapes, {len(sheets)} sheet layouts → {os.path.normpath(OUT)}")


if __name__ == "__main__":
    main()
