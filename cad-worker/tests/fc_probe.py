"""Для тестов: замеры модели во FreeCAD. Печатает строку «PROBE {json}».

  fc_probe.py walls plan.json x,y,z …  — объёмы стен (м³), объём их объединения и для каждой точки плана (метры, y вниз,
                                         z вверх) — попадает ли она в тело какой-нибудь стены
  fc_probe.py step model.step           — тела STEP верхнего уровня, всего тел, их объёмы (м³)

FreeCAD при импорте чистит глобальные имена __main__, поэтому он импортируется первым, а остальное — после.
"""
import sys

sys.path.append(sys.prefix + "/lib")
import FreeCAD  # noqa: E402,F401
import json  # noqa: E402
import os  # noqa: E402
import sys  # noqa: E402,F811

import Part  # noqa: E402

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
from cad import run as cadrun  # noqa: E402

command, path, *rest = sys.argv[1:]
if command == "walls":
    doc, site, stats = cadrun.build(json.load(open(path, encoding="utf-8")))
    walls = [o for o in doc.Objects if getattr(o, "IfcType", "") == "Wall"]
    shapes = [o.Shape for o in walls]
    points = [FreeCAD.Vector(x * 1000, -y * 1000, z * 1000) for x, y, z in (map(float, p.split(",")) for p in rest)]
    result = {
        "walls": [{"label": o.Label, "exterior": o.Label.startswith("Наружная"), "volume": o.Shape.Volume / 1e9}
                  for o in walls],
        "union": shapes[0].fuse(shapes[1:]).Volume / 1e9,
        "inside": [any(s.isInside(p, 0.01, True) for s in shapes) for p in points],
    }
elif command == "step":
    shape = Part.read(path)
    top = shape.childShapes() if shape.ShapeType == "Compound" else [shape]
    result = {"top": [{"type": s.ShapeType, "solids": len(s.Solids), "volume": s.Volume / 1e9,
                       "box": [round(c) for c in (s.BoundBox.XMin, s.BoundBox.YMin, s.BoundBox.ZMin,
                                                  s.BoundBox.XMax, s.BoundBox.YMax, s.BoundBox.ZMax)]} for s in top],
              "solids": len(shape.Solids), "volume": shape.Volume / 1e9}
else:
    raise SystemExit(f"неизвестная команда {command}")
print("PROBE " + json.dumps(result, ensure_ascii=False))
